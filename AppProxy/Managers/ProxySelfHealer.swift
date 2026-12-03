import AppKit
import Foundation
import Network
import OSLog

/// 休眠唤醒 / 网络路径变化后，刷新系统代理并尽量恢复透明代理会话
@MainActor
final class ProxySelfHealer {
    private let logger = Logger(subsystem: Constants.subsystem, category: "SelfHeal")
    private let proxyManager: ProxyManager
    private let configStore: ConfigStore
    private let systemProxyMonitor: SystemProxyMonitor
    private let upstreamHealth: UpstreamHealthMonitor

    private var pathMonitor: NWPathMonitor?
    private var wakeObserver: NSObjectProtocol?
    private var healTask: Task<Void, Never>?
    private var lastPathSignature: String?
    private var started = false

    init(
        proxyManager: ProxyManager,
        configStore: ConfigStore,
        systemProxyMonitor: SystemProxyMonitor,
        upstreamHealth: UpstreamHealthMonitor
    ) {
        self.proxyManager = proxyManager
        self.configStore = configStore
        self.systemProxyMonitor = systemProxyMonitor
        self.upstreamHealth = upstreamHealth
    }

    func start() {
        guard !started else { return }
        started = true

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleHeal(reason: "系统唤醒")
            }
        }

        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.handlePathUpdate(path)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.zxzx.appproxy.path", qos: .utility))
        logger.info("已启动休眠/网络自愈监听")
    }

    func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
        healTask?.cancel()
        healTask = nil
        started = false
    }

    private func handlePathUpdate(_ path: NWPath) {
        let signature = Self.pathSignature(path)
        let previous = lastPathSignature
        lastPathSignature = signature
        // 首次回调仅记录，避免启动瞬间误触发
        guard previous != nil, previous != signature else { return }
        guard path.status == .satisfied else { return }
        scheduleHeal(reason: "网络路径变化")
    }

    private static func pathSignature(_ path: NWPath) -> String {
        let interfaces = path.availableInterfaces
            .map { "\($0.name):\($0.type)" }
            .sorted()
            .joined(separator: ",")
        return "\(path.status):\(interfaces)"
    }

    /// 防抖：短时间内多次路径事件只执行一次自愈
    private func scheduleHeal(reason: String) {
        healTask?.cancel()
        healTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.heal(reason: reason)
        }
    }

    private func heal(reason: String) async {
        guard !proxyManager.isQuitting, !proxyManager.isBusy else {
            logger.debug("自愈跳过（忙碌/退出中）reason=\(reason, privacy: .public)")
            return
        }

        logger.info("开始自愈：\(reason, privacy: .public)")
        systemProxyMonitor.refresh()
        let runtime = configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
        await upstreamHealth.check(runtime.activeProxy)

        proxyManager.refreshSessionStatus()

        let shouldRun = configStore.config.preferProxyEnabled
            || proxyManager.status == .enabled

        guard shouldRun else {
            logger.debug("自愈：用户未期望开启代理，仅刷新上游探测")
            return
        }

        if proxyManager.isSessionConnected {
            // 会话仍在：热推配置，让扩展拿到最新系统代理端点
            await proxyManager.pushConfig(runtime, quiet: true)
            logger.info("自愈：会话仍连接，已热更新配置")
        } else {
            logger.info("自愈：会话断开，尝试重新启用透明代理")
            await proxyManager.enableProxy(with: runtime)
        }
    }
}
