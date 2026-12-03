import Foundation
import NetworkExtension
import OSLog

struct ProxyStartGate {
    var extensionInstalled: Bool
    var needsUpdate: Bool
    var waitingForApproval: Bool
    var hasEnabledRule: Bool
    var hasUpstream: Bool

    enum Block {
        case needsExtension
        case needsApproval
        case needsRules
        case needsUpstream
    }

    var block: Block? {
        if waitingForApproval { return .needsApproval }
        if !extensionInstalled || needsUpdate { return .needsExtension }
        if !hasEnabledRule { return .needsRules }
        if !hasUpstream { return .needsUpstream }
        return nil
    }
}

@MainActor
final class ProxyManager: ObservableObject {
    enum Status: Equatable {
        case idle
        case loading
        case disabled
        case enabled
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastMessage: String = L10n.text("proxy.msg.idle")
    @Published private(set) var recentLogs: [ConnectionLog] = []
    @Published private(set) var sessionStatusText: String = L10n.text("extension.status.unknown")
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var busyMessage: String = ""
    @Published private(set) var isQuitting: Bool = false
    /// 开启被前置条件拦住时的引导文案。条件满足或成功开启后清空。
    @Published private(set) var blockMessage: String?
    private var didFinishQuitCleanup = false
    private var busyDepth = 0
    var startGate: (() -> ProxyStartGate)?

    private let logger = Logger(subsystem: Constants.subsystem, category: "ProxyManager")
    private var manager: NETransparentProxyManager?
    /// 由 App 注入，用于记住/恢复用户开关偏好
    weak var configStore: ConfigStore?
    /// 避免启动时重复自动恢复
    private var didAttemptPreferenceRestore = false

    /// 当前隧道是否真正 connected（可 IPC）
    var isSessionConnected: Bool {
        (manager?.connection as? NETunnelProviderSession)?.status == .connected
    }

    private func beginBusy(_ message: String) {
        busyDepth += 1
        isBusy = true
        busyMessage = message
        lastMessage = message
    }

    private func endBusy() {
        busyDepth = max(0, busyDepth - 1)
        if busyDepth == 0 {
            isBusy = false
            busyMessage = ""
        }
    }

    func loadOrCreateManager() async {
        if manager != nil {
            refreshSessionStatus()
            return
        }
        beginBusy(L10n.text("proxy.msg.loading"))
        status = .loading
        defer { endBusy() }

        do {
            let managers = try await Self.loadAllManagers()
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
                    == Constants.extensionBundleID
            }) {
                manager = existing
                refreshSessionStatus()
                if existing.isEnabled, isSessionConnected {
                    status = .enabled
                    lastMessage = L10n.text("proxy.msg.running")
                } else if existing.isEnabled {
                    status = .disabled
                    lastMessage = L10n.text("proxy.msg.prefOnTunnelOff")
                } else {
                    status = .disabled
                    lastMessage = L10n.text("proxy.msg.loadedOff")
                }
                logger.info(
                    "加载透明代理配置 enabled=\(existing.isEnabled) session=\(self.sessionStatusText, privacy: .public)"
                )
            } else {
                let created = NETransparentProxyManager()
                configure(manager: created, configJSON: "{}")
                manager = created
                status = .disabled
                sessionStatusText = L10n.text("proxy.msg.noSession")
                lastMessage = L10n.text("proxy.msg.created")
                logger.info("未找到已有配置，已创建新的 NETransparentProxyManager")
            }
        } catch {
            status = .failed(error.localizedDescription)
            lastMessage = L10n.format("proxy.msg.loadFailed", error.localizedDescription)
            logger.error("加载代理配置失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    func refreshSessionStatus() {
        guard let session = manager?.connection as? NETunnelProviderSession else {
            sessionStatusText = L10n.text("proxy.msg.noSession")
            return
        }
        switch session.status {
        case .invalid: sessionStatusText = "invalid"
        case .disconnected: sessionStatusText = "disconnected"
        case .connecting: sessionStatusText = "connecting"
        case .connected: sessionStatusText = "connected"
        case .reasserting: sessionStatusText = "reasserting"
        case .disconnecting: sessionStatusText = "disconnecting"
        @unknown default: sessionStatusText = "unknown(\(session.status.rawValue))"
        }
    }

    func enableProxy(with runtimeConfig: AppConfig) async {
        if let block = startGate?().block {
            refuse(block)
            return
        }
        blockMessage = nil

        beginBusy(L10n.text("proxy.msg.enabling"))
        status = .loading
        defer { endBusy() }

        if manager == nil {
            await loadOrCreateManager()
            status = .loading
        }
        guard let manager else {
            status = .failed(L10n.text("proxy.msg.managerUnavailable"))
            lastMessage = L10n.text("proxy.msg.managerUnavailable")
            return
        }

        let json = encode(runtimeConfig)
        configure(manager: manager, configJSON: json)
        manager.isEnabled = true

        do {
            try await Self.save(manager)
            try await Self.reload(manager)

            guard let session = manager.connection as? NETunnelProviderSession else {
                status = .failed(L10n.text("proxy.msg.noTunnelSession"))
                lastMessage = L10n.text("proxy.msg.noTunnelSession")
                return
            }

            if session.status == .connected {
                _ = try await send(IPCMessage.updateConfig(runtimeConfig), session: session)
            } else {
                try session.startTunnel(options: nil)
            }

            let connected = await waitUntilConnected(session)
            refreshSessionStatus()
            guard connected else {
                manager.isEnabled = false
                try? await Self.save(manager)
                status = .disabled
                let message = L10n.text("proxy.msg.notConnected")
                lastMessage = message
                blockMessage = message
                logger.error("启动后会话未连接")
                return
            }

            status = .enabled
            blockMessage = nil
            rememberUserPreference(enabled: true)
            let proxyText = runtimeConfig.activeProxy?.displayString ?? L10n.text("proxy.msg.noUpstream")
            lastMessage = L10n.format("proxy.msg.enabled", proxyText, sessionStatusText)
            logger.info("透明代理已启动，proxy=\(proxyText, privacy: .public)")
        } catch {
            refreshSessionStatus()
            status = .failed(error.localizedDescription)
            let message = L10n.format("proxy.msg.enableFailed", error.localizedDescription)
            lastMessage = message
            blockMessage = message
            logger.error("启用代理失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refuse(_ block: ProxyStartGate.Block) {
        let message: String
        switch block {
        case .needsExtension:
            message = L10n.text("flow.extension")
        case .needsApproval:
            message = L10n.text("flow.approval")
        case .needsRules:
            message = L10n.text("flow.rules")
        case .needsUpstream:
            message = L10n.text("flow.upstream")
        }
        status = .disabled
        lastMessage = message
        blockMessage = message
        logger.info("未开启代理：\(message, privacy: .public)")
    }

    private func waitUntilConnected(_ session: NETunnelProviderSession) async -> Bool {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if session.status == .connected { return true }
            if session.status == .invalid { return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return session.status == .connected
    }

    /// 停止透明代理并关闭配置开关（用户手动关闭会记住偏好为关）
    func disableProxy(clearUserPreference: Bool = true) async {
        beginBusy(L10n.text("proxy.msg.disabling"))
        status = .loading
        defer { endBusy() }

        guard let manager else {
            lastMessage = L10n.text("proxy.msg.nothingToDisable")
            status = .disabled
            return
        }

        manager.connection.stopVPNTunnel()
        manager.isEnabled = false

        do {
            try await Self.save(manager)
            refreshSessionStatus()
            status = .disabled
            if clearUserPreference {
                rememberUserPreference(enabled: false)
            }
            blockMessage = nil
            lastMessage = L10n.text("proxy.msg.disabled")
            logger.info("透明代理已停用 clearPreference=\(clearUserPreference)")
        } catch {
            status = .failed(error.localizedDescription)
            lastMessage = L10n.format("proxy.msg.disableFailed", error.localizedDescription)
            logger.error("停用代理失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 启动时按关闭前记住的偏好自动恢复代理
    func restorePreferredProxyIfNeeded(runtimeConfig: AppConfig) async {
        guard !didAttemptPreferenceRestore else { return }
        didAttemptPreferenceRestore = true

        let shouldResume = configStore?.config.preferProxyEnabled == true
        guard shouldResume else {
            logger.info("启动时无代理恢复偏好，保持关闭")
            return
        }

        // 已在跑则只需同步状态
        if isSessionConnected {
            status = .enabled
            lastMessage = L10n.text("proxy.msg.restored")
            logger.info("启动时隧道已连接，标记为已恢复")
            return
        }

        lastMessage = L10n.text("proxy.msg.restoring")
        logger.info("启动时按 preferProxyEnabled=true 自动启用代理")
        await enableProxy(with: runtimeConfig)
    }

    /// App 退出时的代理处理（异步，不阻塞主线程；可按设置保持运行）
    func prepareForQuit() async {
        if didFinishQuitCleanup { return }
        isQuitting = true
        beginBusy(L10n.text("proxy.msg.quitting"))
        defer {
            endBusy()
            didFinishQuitCleanup = true
        }

        if manager == nil {
            busyMessage = L10n.text("proxy.msg.preparingQuit")
            lastMessage = busyMessage
            do {
                let managers = try await Self.loadAllManagers()
                manager = managers.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
                        == Constants.extensionBundleID
                })
            } catch {
                logger.error("退出前加载配置失败: \(error.localizedDescription, privacy: .public)")
            }
        }

        let keepAfterQuit = configStore?.config.keepProxyAfterQuit ?? false
        let wasRunning = status == .enabled || isSessionConnected || (manager?.isEnabled == true)

        // 无论是否保持运行，退出前若在跑都记为“期望开启”，方便下次启动对齐 UI / 自愈
        if wasRunning {
            rememberUserPreference(enabled: true)
        }

        // 退出后保持代理：不关隧道，系统扩展继续工作，主进程可退出
        if keepAfterQuit {
            logger.info("App 退出，按设置保持透明代理运行（preferProxyEnabled=\(wasRunning)）")
            lastMessage = L10n.text("proxy.msg.keepOnQuit")
            return
        }

        guard let manager else {
            logger.info("退出时无代理配置可停用")
            return
        }

        busyMessage = L10n.text("proxy.msg.stoppingOnQuit")
        lastMessage = busyMessage
        logger.info(
            "App 退出，正在停用透明代理（保留偏好 preferProxyEnabled=\(self.configStore?.config.preferProxyEnabled == true)）"
        )
        manager.connection.stopVPNTunnel()
        manager.isEnabled = false
        status = .disabled

        do {
            try await Self.save(manager)
            logger.info("退出时已保存透明代理停用状态")
            lastMessage = L10n.text("proxy.msg.stoppedOnQuit")
        } catch {
            logger.error("退出时保存停用状态失败: \(error.localizedDescription, privacy: .public)")
            lastMessage = L10n.text("proxy.msg.quitSaveFailed")
        }
        refreshSessionStatus()
    }

    private func rememberUserPreference(enabled: Bool) {
        guard let configStore else { return }
        if configStore.config.preferProxyEnabled == enabled { return }
        configStore.modify { $0.preferProxyEnabled = enabled }
    }

    /// 运行期热更新：持久化 providerConfiguration + IPC 推送
    /// - Parameter quiet: 自愈场景下为 true，不抢占 UI busy 态、不覆盖成功提示以外的 lastMessage 噪音
    func pushConfig(_ runtimeConfig: AppConfig, quiet: Bool = false) async {
        guard let manager else {
            logger.warning("pushConfig 时 manager 为空，忽略")
            return
        }

        if !quiet {
            beginBusy(L10n.text("proxy.msg.syncing"))
        }
        defer {
            if !quiet { endBusy() }
        }

        let json = encode(runtimeConfig)
        // 保留当前 enabled 状态
        let wasEnabled = manager.isEnabled
        configure(manager: manager, configJSON: json)
        manager.isEnabled = wasEnabled

        do {
            try await Self.save(manager)
            try await Self.reload(manager)

            if let session = manager.connection as? NETunnelProviderSession,
               session.status == .connected {
                _ = try await send(IPCMessage.updateConfig(runtimeConfig), session: session)
                lastMessage = L10n.format(
                    "proxy.msg.pushed",
                    runtimeConfig.activeProxy?.displayString ?? L10n.text("proxy.msg.noUpstreamShort")
                )
                logger.info("配置已通过 IPC 推送")
            } else {
                lastMessage = L10n.text("proxy.msg.savedOffline")
            }
        } catch {
            lastMessage = L10n.format("proxy.msg.syncFailed", error.localizedDescription)
            logger.error("同步配置失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 从扩展拉取环形日志
    func fetchLogs() async {
        guard let session = manager?.connection as? NETunnelProviderSession,
              session.status == .connected else {
            recentLogs = []
            return
        }

        do {
            let response = try await send(IPCMessage.fetchLogs(), session: session)
            if response.action == .logs {
                recentLogs = response.logs ?? []
            }
        } catch {
            logger.error("拉取日志失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 清空扩展侧环形日志并刷新本地缓存
    func clearLogs() async {
        recentLogs = []
        guard let session = manager?.connection as? NETunnelProviderSession,
              session.status == .connected else {
            return
        }
        do {
            _ = try await send(IPCMessage.clearLogs(), session: session)
        } catch {
            logger.error("清空日志失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Protocol config

    private func configure(manager: NETransparentProxyManager, configJSON: String) {
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Constants.extensionBundleID
        proto.serverAddress = "AppProxy"
        proto.providerConfiguration = [
            Constants.providerConfigJSONKey: configJSON
        ]
        manager.protocolConfiguration = proto
        manager.localizedDescription = Constants.proxyLocalizedDescription
    }

    private func encode(_ config: AppConfig) -> String {
        config.encodeJSONString()
    }

    private func send(_ message: IPCMessage, session: NETunnelProviderSession) async throws -> IPCMessage {
        let data = try message.encode()
        let responseData: Data? = try await withCheckedThrowingContinuation { continuation in
            do {
                try session.sendProviderMessage(data) { response in
                    continuation.resume(returning: response)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
        guard let responseData else {
            return IPCMessage.ok()
        }
        return try IPCMessage.decode(from: responseData)
    }

    // MARK: - 回调 API 的 async 封装

    private static func loadAllManagers() async throws -> [NETransparentProxyManager] {
        try await withCheckedThrowingContinuation { continuation in
            NETransparentProxyManager.loadAllFromPreferences { managers, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: managers ?? [])
                }
            }
        }
    }

    private static func save(_ manager: NETransparentProxyManager) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.saveToPreferences { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private static func reload(_ manager: NETransparentProxyManager) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.loadFromPreferences { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
