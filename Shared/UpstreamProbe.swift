import Foundation
import Network

/// 上游代理可达性探测（TCP 短连）。主 App / 扩展共用，超时快速失败。
enum UpstreamProbe {
    enum ProbeResult: Equatable {
        case reachable
        case unreachable(String)
        case skipped // 无有效端点

        var isOK: Bool {
            if case .reachable = self { return true }
            return false
        }

        var statusText: String {
            switch self {
            case .reachable:
                return L10n.text("upstream.status.ok")
            case .unreachable(let reason):
                return L10n.format("upstream.status.bad", reason)
            case .skipped:
                return L10n.text("upstream.status.none")
            }
        }
    }

    /// 兼容旧命名
    typealias Result = ProbeResult

    private static let timeoutError = NSError(
        domain: NSURLErrorDomain,
        code: NSURLErrorTimedOut,
        userInfo: [NSLocalizedDescriptionKey: "连接上游代理超时"]
    )

    /// 对 host:port 做 TCP 短连探测（不要求完成协议握手）
    static func probe(
        _ endpoint: ProxyEndpoint?,
        timeout: TimeInterval = Constants.upstreamConnectTimeout
    ) async -> ProbeResult {
        guard let endpoint, endpoint.isValid,
              let port = NWEndpoint.Port(rawValue: UInt16(endpoint.port)) else {
            return .skipped
        }

        let connection = NWConnection(
            host: NWEndpoint.Host(endpoint.host),
            port: port,
            using: .tcp
        )

        do {
            try await connect(connection, timeout: timeout)
            connection.cancel()
            return .reachable
        } catch {
            connection.cancel()
            let message = friendlyMessage(for: error, endpoint: endpoint)
            return .unreachable(message)
        }
    }

    private static func friendlyMessage(for error: Error, endpoint: ProxyEndpoint) -> String {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == 61 {
            return L10n.format("upstream.refused.port", endpoint.port)
        }
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorTimedOut {
            return L10n.format("upstream.timeout.host", endpoint.host, endpoint.port)
        }
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("timed out")
            || text.localizedCaseInsensitiveContains("超时") {
            return L10n.format("upstream.timeout.maybe", endpoint.displayString)
        }
        if text.localizedCaseInsensitiveContains("refused")
            || text.localizedCaseInsensitiveContains("拒绝") {
            return L10n.text("upstream.refused")
        }
        return text
    }

    /// 带超时的 NWConnection 建连
    static func connect(
        _ connection: NWConnection,
        timeout: TimeInterval = Constants.upstreamConnectTimeout
    ) async throws {
        try await withThrowingTaskGroup(of: Swift.Result<Void, Error>.self) { group in
            group.addTask {
                // 取消或超时时主动中断底层连接，避免 continuation 永久挂起
                await withTaskCancellationHandler {
                    do {
                        try await waitUntilReady(connection)
                        return .success(())
                    } catch {
                        return .failure(error)
                    }
                } onCancel: {
                    connection.cancel()
                }
            }

            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return .failure(timeoutError)
            }

            guard let first = try await group.next() else {
                connection.cancel()
                throw timeoutError
            }
            group.cancelAll()
            switch first {
            case .success:
                return
            case .failure(let error):
                connection.cancel()
                let ns = error as NSError
                if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ECANCELED) {
                    throw timeoutError
                }
                throw error
            }
        }
    }

    private static func waitUntilReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            final class ResumeBox: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                let continuation: CheckedContinuation<Void, Error>

                init(_ continuation: CheckedContinuation<Void, Error>) {
                    self.continuation = continuation
                }

                func resume(returning: Void = ()) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: returning)
                }

                func resume(throwing error: Error) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: error)
                }
            }

            let box = ResumeBox(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    box.resume()
                case .failed(let error):
                    connection.stateUpdateHandler = nil
                    box.resume(throwing: error)
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    box.resume(throwing: NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(ECANCELED),
                        userInfo: [NSLocalizedDescriptionKey: "连接已取消"]
                    ))
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }
}
