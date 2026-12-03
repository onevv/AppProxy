import Foundation
import OSLog

/// 周期性探测上游代理可达性，供菜单栏 / 概览展示清晰状态
@MainActor
final class UpstreamHealthMonitor: ObservableObject {
    @Published private(set) var result: UpstreamProbe.Result = .skipped
    @Published private(set) var lastCheckedAt: Date?

    private let logger = Logger(subsystem: Constants.subsystem, category: "UpstreamHealth")
    private var probeTask: Task<Void, Never>?
    private var latestEndpoint: ProxyEndpoint?

    var statusText: String { result.statusText }

    var shortLabel: String {
        switch result {
        case .reachable: return L10n.text("upstream.reachable")
        case .unreachable: return L10n.text("upstream.unreachable")
        case .skipped: return L10n.text("upstream.skipped")
        }
    }

    var isUnreachable: Bool {
        if case .unreachable = result { return true }
        return false
    }

    func start(endpointProvider: @escaping @MainActor () -> ProxyEndpoint?) {
        stop()
        probeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let endpoint = endpointProvider()
                await self.check(endpoint)
                try? await Task.sleep(nanoseconds: UInt64(Constants.upstreamProbeInterval * 1_000_000_000))
            }
        }
    }

    func stop() {
        probeTask?.cancel()
        probeTask = nil
    }

    /// 立即探测一次（系统代理变更 / 唤醒后调用）
    func check(_ endpoint: ProxyEndpoint?) async {
        latestEndpoint = endpoint
        let probed = await UpstreamProbe.probe(endpoint)
        // 若探测期间端点已变，丢弃过期结果
        guard latestEndpoint == endpoint else { return }
        result = probed
        lastCheckedAt = Date()
        if case .unreachable(let reason) = probed {
            logger.warning("上游探测失败: \(reason, privacy: .public)")
        } else if case .reachable = probed {
            logger.debug("上游探测成功 \(endpoint?.displayString ?? "", privacy: .public)")
        }
    }
}
