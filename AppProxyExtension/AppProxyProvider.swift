import Foundation
import NetworkExtension
import OSLog

/// 透明代理核心：规则匹配、上游转发、IPC 热更新与环形日志
final class AppProxyProvider: NETransparentProxyProvider {
    private let logger = Logger(subsystem: Constants.subsystem, category: "AppProxyProvider")
    private let matcher = ProcessMatcher()
    private let forwarder = FlowForwarder()
    private let logBuffer = ConnectionLogBuffer()

    private let configLock = NSLock()
    private var _config: AppConfig = .default

    private var config: AppConfig {
        get {
            configLock.lock()
            defer { configLock.unlock() }
            return _config
        }
        set {
            configLock.lock()
            _config = newValue
            configLock.unlock()
            matcher.clearCache()
        }
    }

    // MARK: - Lifecycle

    override func startProxy(options: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        logger.info("startProxy 被调用")

        if let proto = protocolConfiguration as? NETunnelProviderProtocol,
           let configJSON = proto.providerConfiguration?[Constants.providerConfigJSONKey] as? String,
           let loaded = AppConfig.decode(fromJSON: configJSON) {
            config = loaded
            logger.info(
                "已加载初始配置：规则=\(loaded.enabledRules.count), proxy=\(loaded.activeProxy?.displayString ?? "无", privacy: .public)"
            )
        } else {
            logger.info("未收到有效 providerConfiguration，使用默认配置（全部放行）")
            config = .default
        }

        applyTunnelSettings(completionHandler: completionHandler)
    }

    override func stopProxy(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logger.info("stopProxy reason=\(String(describing: reason), privacy: .public)")
        completionHandler()
    }

    // MARK: - Flow handling

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        guard let tcpFlow = flow as? NEAppProxyTCPFlow else {
            return false
        }

        let cfg = config
        // 总开关关闭或无可用上游代理时一律放行，避免目标 App 断网
        guard cfg.masterEnabled else {
            return false
        }
        guard let proxy = cfg.activeProxy, proxy.isValid else {
            // 无上游代理时放行；低频记录便于排查「规则开了但不转发」
            logger.debug("无 activeProxy，放行流量")
            return false
        }

        let match = matcher.match(flow: flow, rules: cfg.rules)
        guard match.matched else {
            return false
        }
        logger.info(
            "命中规则 \(match.ruleName ?? "?", privacy: .public) process=\(match.processName, privacy: .public) path=\(match.executablePath ?? "nil", privacy: .public)"
        )

        let (host, port) = Self.peekDestination(tcpFlow)

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.forwarder.forward(tcpFlow: tcpFlow, via: proxy)
                self.logBuffer.append(
                    ConnectionLog(
                        processName: match.processName,
                        bundleIdentifier: match.bundleIdentifier,
                        destinationHost: host,
                        destinationPort: port,
                        status: .proxied,
                        detail: match.ruleName.map { "规则：\($0) via \(proxy.displayString)" }
                    )
                )
            } catch {
                self.logger.error("转发失败: \(error.localizedDescription, privacy: .public)")
                self.logBuffer.append(
                    ConnectionLog(
                        processName: match.processName,
                        bundleIdentifier: match.bundleIdentifier,
                        destinationHost: host,
                        destinationPort: port,
                        status: .failed,
                        detail: error.localizedDescription
                    )
                )
                let nsError = error as NSError
                tcpFlow.closeReadWithError(nsError)
                tcpFlow.closeWriteWithError(nsError)
            }
        }

        return true
    }

    override func handleNewUDPFlow(
        _ flow: NEAppProxyUDPFlow,
        initialRemoteEndpoint remoteEndpoint: NWEndpoint
    ) -> Bool {
        let cfg = config
        guard cfg.masterEnabled, cfg.blockQUIC else {
            return false
        }

        // 仅拦截 UDP 443（QUIC）
        guard let hostEndpoint = remoteEndpoint as? NWHostEndpoint,
              hostEndpoint.port == "443" else {
            return false
        }

        let match = matcher.match(flow: flow, rules: cfg.rules)
        guard match.matched else {
            return false
        }

        let host = hostEndpoint.hostname
        flow.open(withLocalEndpoint: nil) { [weak self] error in
            if let error {
                self?.logger.error("打开 UDP flow 失败: \(error.localizedDescription, privacy: .public)")
            }
            // 主动关闭以迫使客户端降级到 TCP/HTTPS
            flow.closeReadWithError(nil)
            flow.closeWriteWithError(nil)
            self?.logBuffer.append(
                ConnectionLog(
                    processName: match.processName,
                    bundleIdentifier: match.bundleIdentifier,
                    destinationHost: host,
                    destinationPort: 443,
                    status: .blockedQUIC,
                    detail: "已拦截 QUIC/UDP 443"
                )
            )
        }
        return true
    }

    // MARK: - IPC

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        do {
            let message = try IPCMessage.decode(from: messageData)
            switch message.action {
            case .updateConfig:
                guard let newConfig = message.config else {
                    completionHandler?(try? IPCMessage.error("缺少 config").encode())
                    return
                }
                config = newConfig
                logger.info(
                    "IPC 热更新配置：规则=\(newConfig.enabledRules.count), proxy=\(newConfig.activeProxy?.displayString ?? "无", privacy: .public)"
                )
                // 网络规则可能随 blockQUIC 变化，重新应用
                applyTunnelSettings { [weak self] error in
                    if let error {
                        self?.logger.error("热更新网络规则失败: \(error.localizedDescription, privacy: .public)")
                        completionHandler?(try? IPCMessage.error(error.localizedDescription).encode())
                    } else {
                        completionHandler?(try? IPCMessage.ok("config updated").encode())
                    }
                }

            case .fetchLogs:
                let logs = logBuffer.snapshot()
                completionHandler?(try? IPCMessage.logs(logs).encode())

            case .clearLogs:
                logBuffer.clear()
                completionHandler?(try? IPCMessage.ok("cleared").encode())

            case .ok, .logs, .error:
                completionHandler?(try? IPCMessage.error("扩展不接受该 action").encode())
            }
        } catch {
            logger.error("IPC 解码失败: \(error.localizedDescription, privacy: .public)")
            completionHandler?(try? IPCMessage.error(error.localizedDescription).encode())
        }
    }

    // MARK: - Tunnel settings

    private func applyTunnelSettings(completionHandler: @escaping (Error?) -> Void) {
        let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

        let includeTCP = NENetworkRule(
            remoteNetwork: nil,
            remotePrefix: 0,
            localNetwork: nil,
            localPrefix: 0,
            protocol: .TCP,
            direction: .outbound
        )

        var included: [NENetworkRule] = [includeTCP]

        // 可选：纳入出站 UDP，由 handleNewUDPFlow 仅对命中 App 的 443/QUIC 关闭
        if config.blockQUIC {
            let includeUDP = NENetworkRule(
                remoteNetwork: nil,
                remotePrefix: 0,
                localNetwork: nil,
                localPrefix: 0,
                protocol: .UDP,
                direction: .outbound
            )
            included.append(includeUDP)
        }

        settings.includedNetworkRules = included
        settings.excludedNetworkRules = Self.makeExcludedRules()

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                self?.logger.error("设置网络规则失败: \(error.localizedDescription, privacy: .public)")
                completionHandler(error)
                return
            }
            self?.logger.info("透明代理网络规则已应用 blockQUIC=\(self?.config.blockQUIC ?? false)")
            completionHandler(nil)
        }
    }

    /// 内核层排除回环与局域网，避免连接上游代理或内网服务时被二次拦截
    private static func makeExcludedRules() -> [NENetworkRule] {
        let cidrs: [(String, Int)] = [
            ("127.0.0.0", 8),
            ("10.0.0.0", 8),
            ("172.16.0.0", 12),
            ("192.168.0.0", 16),
            ("169.254.0.0", 16),
            ("::1", 128),
            ("fc00::", 7),
            ("fe80::", 10)
        ]

        return cidrs.map { host, prefix in
            NENetworkRule(
                destinationNetwork: NWHostEndpoint(hostname: host, port: "0"),
                prefix: prefix,
                protocol: .any
            )
        }
    }

    private static func peekDestination(_ tcpFlow: NEAppProxyTCPFlow) -> (String, Int) {
        if let hostname = tcpFlow.remoteHostname, !hostname.isEmpty {
            let port = (tcpFlow.remoteEndpoint as? NWHostEndpoint).flatMap { Int($0.port) } ?? 0
            return (hostname, port)
        }
        if let endpoint = tcpFlow.remoteEndpoint as? NWHostEndpoint {
            return (endpoint.hostname, Int(endpoint.port) ?? 0)
        }
        return ("unknown", 0)
    }
}
