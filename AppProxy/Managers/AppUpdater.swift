import AppKit
import Combine
import Security
import Sparkle

/// 版本更新。发布包走 Sparkle：检查 appcast、下载 zip、校验 EdDSA、替换应用、删除安装包并重启。
/// 本地 Development 签名的构建只检查，不静默覆盖 /Applications 里的包。
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()

    enum Phase: Equatable {
        case idle
        case checking
        case downloading(version: String)
        case installing(version: String)
        case upToDate
        case failed(message: String)
    }

    @Published private(set) var phase: Phase = .idle

    private var controller: SPUStandardUpdaterController?
    private var userInitiated = false
    private let silentInstallAllowed = AppUpdater.isDeveloperIDSigned()

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing:
            return true
        case .idle, .upToDate, .failed:
            return false
        }
    }

    func start() {
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        controller.updater.automaticallyChecksForUpdates = true
        controller.updater.automaticallyDownloadsUpdates = silentInstallAllowed
        self.controller = controller
    }

    func checkNow() {
        start()
        userInitiated = true
        setPhase(.checking)
        guard let controller else { return }
        if silentInstallAllowed {
            controller.updater.checkForUpdatesInBackground()
        } else {
            controller.checkForUpdates(nil)
        }
    }

    private func setPhase(_ phase: Phase) {
        if Thread.isMainThread {
            self.phase = phase
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.phase = phase
            }
        }
    }

    /// Developer ID 签名才能在 /Applications 里静默替换。Development 签名的本地包只做检查。
    private static func isDeveloperIDSigned() -> Bool {
        var code: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code)
        guard status == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        let requirementText = "certificate leaf[field.1.2.840.113635.100.6.1.13]" as CFString
        guard SecRequirementCreateWithString(requirementText, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private func isNoUpdate(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == SUSparkleErrorDomain, nsError.code == Int(SUError.noUpdateError.rawValue) {
            return true
        }
        return false
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        setPhase(.downloading(version: version.isEmpty ? item.versionString : version))
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        setPhase(.upToDate)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        if isNoUpdate(error) || !userInitiated {
            setPhase(isNoUpdate(error) ? .upToDate : .idle)
            return
        }
        setPhase(.failed(message: error.localizedDescription))
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        guard silentInstallAllowed else { return false }
        let version = item.displayVersionString
        setPhase(.installing(version: version.isEmpty ? item.versionString : version))
        DispatchQueue.main.async {
            immediateInstallHandler()
        }
        return true
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        setPhase(.installing(version: version.isEmpty ? item.versionString : version))
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        true
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        let initiated = userInitiated
        userInitiated = false
        if case .installing = phase { return }
        if let error {
            if isNoUpdate(error) {
                setPhase(.upToDate)
            } else if initiated {
                setPhase(.failed(message: error.localizedDescription))
            } else {
                setPhase(.idle)
            }
            return
        }
        if initiated, case .checking = phase {
            setPhase(.upToDate)
        }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        if isNoUpdate(error) {
            setPhase(.upToDate)
            return
        }
        if userInitiated {
            setPhase(.failed(message: error.localizedDescription))
        } else if case .checking = phase {
            setPhase(.idle)
        }
    }
}
