import Foundation
import Network
import NetworkExtension
import OSLog

/// TCP 流双向转发调度：连接上游代理、完成握手、双工拷贝并优雅关闭
final class FlowForwarder {
    private let logger = Logger(subsystem: Constants.subsystem, category: "FlowForwarder")

    enum ForwardError: Error, LocalizedError {
        case missingDestination
        case proxyUnreachable(String)
        case openFlowFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingDestination:
                return "无法解析目标地址"
            case .proxyUnreachable(let msg):
                return "无法连接上游代理：\(msg)"
            case .openFlowFailed(let msg):
                return "打开流量失败：\(msg)"
            }
        }
    }

    /// 接管并转发一条 TCP 流；失败时抛错供上层记日志
    func forward(tcpFlow: NEAppProxyTCPFlow, via proxy: ProxyEndpoint) async throws {
        let (host, port) = try destination(of: tcpFlow)
        logger.info("开始转发 \(host, privacy: .public):\(port) via \(proxy.displayString, privacy: .public)")

        let connection = NWConnection(
            host: NWEndpoint.Host(proxy.host),
            port: NWEndpoint.Port(rawValue: UInt16(clamping: proxy.port)) ?? 80,
            using: .tcp
        )

        do {
            try await UpstreamProbe.connect(connection, timeout: Constants.upstreamConnectTimeout)
        } catch {
            connection.cancel()
            throw ForwardError.proxyUnreachable(Self.proxyFailMessage(error, proxy: proxy))
        }
        defer { connection.cancel() }

        let remotePort = UInt16(clamping: port)
        let leftover: Data
        do {
            leftover = try await AsyncTimeout.withTimeout(seconds: Constants.upstreamHandshakeTimeout) {
                // 超时取消时立即关闭底层连接，打断挂起的 receive/send
                try await withTaskCancellationHandler {
                    switch proxy.protocolType {
                    case .socks5:
                        try await SOCKS5Client.handshake(connection: connection, host: host, port: remotePort)
                        return Data()
                    case .httpConnect:
                        return try await HTTPConnectClient.handshake(connection: connection, host: host, port: remotePort)
                    }
                } onCancel: {
                    connection.cancel()
                }
            }
        } catch {
            connection.cancel()
            throw ForwardError.proxyUnreachable(Self.proxyFailMessage(error, proxy: proxy))
        }

        try await open(tcpFlow)

        if !leftover.isEmpty {
            let wrote = await writeToFlow(tcpFlow, data: leftover)
            if !wrote {
                closeBoth(tcpFlow: tcpFlow, connection: connection, error: nil)
                return
            }
        }

        // 双工拷贝：任一方向结束即打断另一侧 IO，避免 receive/read 悬挂占住 FD
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await self?.copyFlowToProxy(tcpFlow: tcpFlow, connection: connection)
            }
            group.addTask { [weak self] in
                await self?.copyProxyToFlow(tcpFlow: tcpFlow, connection: connection)
            }
            _ = await group.next()
            // 先关底层 IO，让另一侧 continuation 立即返回，再 cancel 任务组
            closeBoth(tcpFlow: tcpFlow, connection: connection, error: nil)
            group.cancelAll()
            await group.waitForAll()
        }

        logger.debug("转发结束 \(host, privacy: .public):\(port)")
    }

    /// 把底层错误翻译成用户可读的上游提示
    private static func proxyFailMessage(_ error: Error, proxy: ProxyEndpoint) -> String {
        if let timeout = error as? AsyncTimeout.TimeoutError {
            return "\(timeout.localizedDescription)（请确认上游代理 \(proxy.displayString) 可用）"
        }
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("timed out")
            || text.localizedCaseInsensitiveContains("超时") {
            return "连接超时（\(proxy.displayString) 无响应，可能未启动）"
        }
        if text.localizedCaseInsensitiveContains("refused")
            || text.localizedCaseInsensitiveContains("拒绝")
            || (error as NSError).code == 61 {
            return "连接被拒绝（请确认代理服务已启动，端口 \(proxy.port)）"
        }
        return text
    }

    // MARK: - Destination

    /// 优先 remoteHostname（保留域名供远端 DNS），否则退回 NWHostEndpoint
    private func destination(of tcpFlow: NEAppProxyTCPFlow) throws -> (String, Int) {
        if let hostname = tcpFlow.remoteHostname, !hostname.isEmpty {
            let port: Int
            if let endpoint = tcpFlow.remoteEndpoint as? NWHostEndpoint,
               let parsed = Int(endpoint.port) {
                port = parsed
            } else {
                port = 443
            }
            return (hostname, port)
        }

        if let endpoint = tcpFlow.remoteEndpoint as? NWHostEndpoint {
            let port = Int(endpoint.port) ?? 0
            guard !endpoint.hostname.isEmpty, port > 0 else {
                throw ForwardError.missingDestination
            }
            return (endpoint.hostname, port)
        }

        throw ForwardError.missingDestination
    }

    // MARK: - Flow open

    private func open(_ tcpFlow: NEAppProxyTCPFlow) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            tcpFlow.open(withLocalEndpoint: nil) { error in
                if let error {
                    continuation.resume(throwing: ForwardError.openFlowFailed(error.localizedDescription))
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    // MARK: - Duplex copy

    private func copyFlowToProxy(tcpFlow: NEAppProxyTCPFlow, connection: NWConnection) async {
        while !Task.isCancelled {
            let data: Data? = await withCheckedContinuation { continuation in
                tcpFlow.readData { data, error in
                    if error != nil {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: data)
                }
            }

            guard let data else { break }
            if data.isEmpty { break } // EOF

            let sendOK: Bool = await withCheckedContinuation { continuation in
                connection.send(content: data, completion: .contentProcessed { error in
                    continuation.resume(returning: error == nil)
                })
            }
            if !sendOK { break }
        }
        // 半关闭写方向
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
    }

    private func copyProxyToFlow(tcpFlow: NEAppProxyTCPFlow, connection: NWConnection) async {
        while !Task.isCancelled {
            let data: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { content, _, isComplete, error in
                    if error != nil {
                        continuation.resume(returning: nil)
                        return
                    }
                    if let content, !content.isEmpty {
                        continuation.resume(returning: content)
                        return
                    }
                    if isComplete {
                        continuation.resume(returning: Data())
                        return
                    }
                    continuation.resume(returning: nil)
                }
            }

            guard let data else { break }
            if data.isEmpty {
                break
            }

            let writeOK = await writeToFlow(tcpFlow, data: data)
            if !writeOK { break }
        }
    }

    private func writeToFlow(_ tcpFlow: NEAppProxyTCPFlow, data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            tcpFlow.write(data) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    private func closeBoth(tcpFlow: NEAppProxyTCPFlow, connection: NWConnection, error: Error?) {
        let nsError = error as NSError?
        tcpFlow.closeReadWithError(nsError)
        tcpFlow.closeWriteWithError(nsError)
        connection.cancel()
    }
}
