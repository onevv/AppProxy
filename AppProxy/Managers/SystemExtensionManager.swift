import Foundation
import OSLog
import SystemExtensions

/// 系统扩展版本快照（App 内嵌 vs 系统当前激活）
struct ExtensionVersionSnapshot: Equatable {
    var embeddedMarketing: String
    var embeddedBuild: String
    /// 当前 activated 的版本；若无激活项则为 nil
    var installedMarketing: String?
    var installedBuild: String?
    var isInstalled: Bool
    /// 仍留在系统中、等待重启清理的旧版本数量
    var pendingUninstallCount: Int
    var activeStateDescription: String

    var embeddedDisplay: String {
        "\(embeddedMarketing) (\(embeddedBuild))"
    }

    var installedDisplay: String {
        guard isInstalled,
              let marketing = installedMarketing,
              let build = installedBuild else {
            return L10n.text("extension.inactive")
        }
        return "\(marketing) (\(build))"
    }

    /// 未激活，或激活版本与 App 内嵌不一致
    var needsUpdate: Bool {
        guard isInstalled,
              let installedMarketing,
              let installedBuild else {
            return true
        }
        return installedMarketing != embeddedMarketing || installedBuild != embeddedBuild
    }

    var statusSummary: String {
        if !isInstalled { return L10n.text("extension.summary.install") }
        if needsUpdate { return L10n.text("extension.summary.update") }
        if pendingUninstallCount > 0 { return L10n.text("extension.summary.stale") }
        return L10n.text("extension.summary.current")
    }
}

/// 封装 OSSystemExtensionManager：安装 / 升级 / 卸载 + 版本检测
@MainActor
final class SystemExtensionManager: NSObject, ObservableObject {
    enum Status: Equatable {
        case unknown
        case installing
        case uninstalling
        case waitingForUserApproval
        case installed
        case notInstalled
        case failed(String)
    }

    enum RequestKind {
        case activate
        case deactivate
    }

    @Published private(set) var status: Status = .unknown
    @Published private(set) var lastMessage: String = L10n.text("sysex.checking")
    @Published private(set) var versionInfo: ExtensionVersionSnapshot

    private let logger = Logger(subsystem: Constants.subsystem, category: "SystemExtensionManager")
    private var currentRequest: OSSystemExtensionRequest?
    private var requestKind: RequestKind = .activate

    override init() {
        versionInfo = Self.readVersionSnapshot()
        super.init()
        refreshVersionInfo()
    }

    /// 重新读取 App 内嵌与系统当前激活扩展版本
    func refreshVersionInfo() {
        versionInfo = Self.readVersionSnapshot()
        reconcileStatusWithVersion()
        logger.info(
            "扩展版本 内嵌=\(self.versionInfo.embeddedDisplay, privacy: .public) 激活=\(self.versionInfo.installedDisplay, privacy: .public) pending=\(self.versionInfo.pendingUninstallCount) needsUpdate=\(self.versionInfo.needsUpdate)"
        )
    }

    func installOrUpdate() {
        submit(kind: .activate)
    }

    func uninstall() {
        submit(kind: .deactivate)
    }

    // MARK: - Private

    private func submit(kind: RequestKind) {
        guard currentRequest == nil else {
            lastMessage = L10n.text("sysex.busy")
            return
        }

        requestKind = kind
        switch kind {
        case .activate:
            status = .installing
            lastMessage = versionInfo.isInstalled
                ? L10n.text("sysex.submitting.update")
                : L10n.text("sysex.submitting.install")
        case .deactivate:
            status = .uninstalling
            lastMessage = L10n.text("sysex.submitting.uninstall")
        }

        logger.info("提交扩展请求 kind=\(String(describing: kind), privacy: .public)")

        let request: OSSystemExtensionRequest
        switch kind {
        case .activate:
            request = OSSystemExtensionRequest.activationRequest(
                forExtensionWithIdentifier: Constants.extensionBundleID,
                queue: .main
            )
        case .deactivate:
            request = OSSystemExtensionRequest.deactivationRequest(
                forExtensionWithIdentifier: Constants.extensionBundleID,
                queue: .main
            )
        }
        request.delegate = self
        currentRequest = request
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private func reconcileStatusWithVersion() {
        switch status {
        case .installing, .uninstalling, .waitingForUserApproval:
            return
        default:
            break
        }

        if versionInfo.isInstalled {
            status = .installed
            if versionInfo.needsUpdate {
                lastMessage = L10n.format(
                    "sysex.needsUpgrade",
                    versionInfo.installedDisplay,
                    versionInfo.embeddedDisplay
                )
            } else if versionInfo.pendingUninstallCount > 0 {
                lastMessage = L10n.format(
                    "sysex.ready.pending",
                    versionInfo.installedDisplay,
                    versionInfo.pendingUninstallCount
                )
            } else {
                lastMessage = L10n.format("sysex.ready", versionInfo.installedDisplay)
            }
        } else {
            status = .notInstalled
            lastMessage = L10n.text("sysex.notInstalled")
        }
    }

    // MARK: - Version reading

    private static func readVersionSnapshot() -> ExtensionVersionSnapshot {
        let embedded = readEmbeddedExtensionVersion()
        let runtime = readRuntimeExtensionState()
        return ExtensionVersionSnapshot(
            embeddedMarketing: embedded.marketing,
            embeddedBuild: embedded.build,
            installedMarketing: runtime.active?.marketing,
            installedBuild: runtime.active?.build,
            isInstalled: runtime.active != nil,
            pendingUninstallCount: runtime.pendingUninstallCount,
            activeStateDescription: runtime.activeStateDescription
        )
    }

    private static func readEmbeddedExtensionVersion() -> (marketing: String, build: String) {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions")
            .appendingPathComponent("\(Constants.extensionBundleID).systemextension")
            .appendingPathComponent("Contents/Info.plist")
        if let dict = NSDictionary(contentsOf: url) as? [String: Any] {
            let marketing = dict["CFBundleShortVersionString"] as? String ?? "?"
            let build = dict["CFBundleVersion"] as? String ?? "?"
            return (marketing, build)
        }
        let marketing = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return (marketing, build)
    }

    private struct RuntimeExtensionState {
        var active: (marketing: String, build: String)?
        var pendingUninstallCount: Int
        var activeStateDescription: String
    }

    /// 以 systemextensionsctl 为准读取“当前激活”版本，避免误把待卸载残留当成当前版本
    private static func readRuntimeExtensionState() -> RuntimeExtensionState {
        if let parsed = parseSystemExtensionsCtl() {
            return parsed
        }
        // 回退：在磁盘副本中取版本号最高者（仍可能含残留，仅作兜底）
        let all = readAllBundleVersionsOnDisk()
        let best = all.max { lhs, rhs in
            versionSortKey(lhs) < versionSortKey(rhs)
        }
        return RuntimeExtensionState(
            active: best,
            pendingUninstallCount: max(0, all.count - (best == nil ? 0 : 1)),
            activeStateDescription: best == nil
                ? L10n.text("extension.state.missing")
                : L10n.text("extension.state.fallback")
        )
    }

    private static func parseSystemExtensionsCtl() -> RuntimeExtensionState? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/systemextensionsctl")
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return nil
        }

        var active: (marketing: String, build: String)?
        var pending = 0
        var activeState = L10n.text("extension.inactive")

        // 例：
        // *	*	TEAMIDXXXX	com.zxzx.appproxy.extension (0.3.1/4)	AppProxyExtension	[activated enabled]
        // 		TEAMIDXXXX	com.zxzx.appproxy.extension (0.1.0/1)	AppProxyExtension	[terminated waiting to uninstall on reboot]
        let lines = output.split(whereSeparator: \.isNewline)
        for line in lines {
            let text = String(line)
            guard text.contains(Constants.extensionBundleID) else { continue }
            guard let version = parseVersion(fromCtlLine: text) else { continue }

            if text.contains("waiting to uninstall") || text.contains("terminated waiting") {
                pending += 1
                continue
            }

            if text.contains("[activated") {
                // 优先 activated enabled
                if active == nil || text.contains("activated enabled") {
                    active = version
                    activeState = text.contains("activated enabled")
                        ? L10n.text("extension.state.enabled")
                        : L10n.text("extension.state.activated")
                }
            }
        }

        // 若 ctl 能列出我们的扩展但没有 activated，也返回明确状态
        return RuntimeExtensionState(
            active: active,
            pendingUninstallCount: pending,
            activeStateDescription: active == nil ? L10n.text("extension.inactive") : activeState
        )
    }

    private static func parseVersion(fromCtlLine line: String) -> (marketing: String, build: String)? {
        // 匹配 (0.3.1/4)
        guard let regex = try? NSRegularExpression(pattern: #"\(([0-9]+(?:\.[0-9]+)*)/([0-9]+)\)"#) else {
            return nil
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges >= 3,
              let marketingRange = Range(match.range(at: 1), in: line),
              let buildRange = Range(match.range(at: 2), in: line) else {
            return nil
        }
        return (String(line[marketingRange]), String(line[buildRange]))
    }

    private static func readAllBundleVersionsOnDisk() -> [(marketing: String, build: String)] {
        let root = URL(fileURLWithPath: "/Library/SystemExtensions", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let targetName = "\(Constants.extensionBundleID).systemextension"
        var result: [(marketing: String, build: String)] = []
        while let item = enumerator.nextObject() as? URL {
            guard item.lastPathComponent == targetName else { continue }
            let plist = item.appendingPathComponent("Contents/Info.plist")
            guard let dict = NSDictionary(contentsOf: plist) as? [String: Any] else { continue }
            let marketing = dict["CFBundleShortVersionString"] as? String ?? "?"
            let build = dict["CFBundleVersion"] as? String ?? "?"
            result.append((marketing, build))
        }
        return result
    }

    private static func versionSortKey(_ version: (marketing: String, build: String)) -> (Int, Int, Int, Int) {
        let parts = version.marketing.split(separator: ".").compactMap { Int($0) }
        let major = parts.count > 0 ? parts[0] : 0
        let minor = parts.count > 1 ? parts[1] : 0
        let patch = parts.count > 2 ? parts[2] : 0
        let build = Int(version.build) ?? 0
        return (major, minor, patch, build)
    }
}

extension SystemExtensionManager: OSSystemExtensionRequestDelegate {
    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        Logger(subsystem: Constants.subsystem, category: "SystemExtensionManager")
            .info("检测到已有扩展，执行替换升级")
        return .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor in
            self.status = .waitingForUserApproval
            self.lastMessage = L10n.text("sysex.needsApproval")
            self.logger.warning("系统扩展等待用户批准")
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        Task { @MainActor in
            let kind = self.requestKind
            self.currentRequest = nil

            // 给 sysextd 一点时间刷新状态后再读
            try? await Task.sleep(nanoseconds: 500_000_000)
            self.refreshVersionInfo()

            switch result {
            case .completed:
                if kind == .deactivate {
                    if self.versionInfo.isInstalled {
                        self.status = .installed
                        self.lastMessage = L10n.text("sysex.uninstall.stillActive")
                    } else {
                        self.status = .notInstalled
                        self.lastMessage = L10n.text("sysex.uninstalled")
                    }
                } else if self.versionInfo.needsUpdate {
                    self.status = .installed
                    self.lastMessage = L10n.format("sysex.install.stale", self.versionInfo.installedDisplay)
                } else {
                    self.status = .installed
                    var message = L10n.format("sysex.installed.ready", self.versionInfo.installedDisplay)
                    if self.versionInfo.pendingUninstallCount > 0 {
                        message += L10n.format("sysex.installed.pendingSuffix", self.versionInfo.pendingUninstallCount)
                    }
                    self.lastMessage = message
                }
            case .willCompleteAfterReboot:
                self.status = kind == .deactivate ? .notInstalled : .installed
                self.lastMessage = L10n.text("sysex.reboot")
            @unknown default:
                self.lastMessage = L10n.text("sysex.unknownResult")
            }
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFailWithError error: Error
    ) {
        Task { @MainActor in
            self.currentRequest = nil
            // 只刷新版本快照，避免 reconcileStatusWithVersion 覆盖失败态与错误提示
            self.versionInfo = Self.readVersionSnapshot()
            let message = error.localizedDescription
            self.status = .failed(message)
            self.lastMessage = self.requestKind == .deactivate
                ? L10n.format("sysex.uninstallFailed", message)
                : L10n.format("sysex.installFailed", message)
            self.logger.error("扩展请求失败: \(message, privacy: .public)")
        }
    }
}
