import AppKit
import SwiftUI

/// 系统扩展管理：版本对比、安装/升级、卸载、权限引导
struct ExtensionManageView: View {
    @ObservedObject var systemExtensionManager: SystemExtensionManager
    @ObservedObject var proxyManager: ProxyManager
    @ObservedObject private var language = LanguageStore.shared
    @State private var confirmUninstall = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(
                    title: language.text("extension.title"),
                    subtitle: language.text("extension.subtitle")
                )

                versionCard
                actionCard
                guideCard

                if case .waitingForUserApproval = systemExtensionManager.status {
                    waitingCard
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            systemExtensionManager.refreshVersionInfo()
        }
        .alert(language.text("extension.uninstall.title"), isPresented: $confirmUninstall) {
            Button(language.text("extension.uninstall.confirm"), role: .destructive) {
                Task {
                    if proxyManager.isSessionConnected || proxyManager.status == .enabled {
                        await proxyManager.disableProxy()
                    }
                    systemExtensionManager.uninstall()
                }
            }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("extension.uninstall.message"))
        }
    }

    private var versionCard: some View {
        SettingsCard(
            title: language.text("extension.version.title"),
            subtitle: language.text("extension.version.subtitle")
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(systemExtensionManager.versionInfo.statusSummary)
                        .font(.title3.weight(.semibold))
                    Spacer()
                    StatusChip(
                        text: systemExtensionManager.versionInfo.statusSummary,
                        kind: systemExtensionManager.versionInfo.isInstalled
                            ? (systemExtensionManager.versionInfo.needsUpdate ? .warning : .success)
                            : .danger
                    )
                }

                gridRow(language.text("extension.field.embedded"), systemExtensionManager.versionInfo.embeddedDisplay)
                gridRow(language.text("extension.field.active"), systemExtensionManager.versionInfo.installedDisplay)
                gridRow(language.text("extension.field.state"), systemExtensionManager.versionInfo.activeStateDescription)
                gridRow(language.text("extension.field.status"), statusText)
                if systemExtensionManager.versionInfo.pendingUninstallCount > 0 {
                    gridRow(
                        language.text("extension.field.pending"),
                        language.format("extension.pendingCount", systemExtensionManager.versionInfo.pendingUninstallCount)
                    )
                }
                Text(systemExtensionManager.lastMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var actionCard: some View {
        SettingsCard(title: language.text("extension.actions"), subtitle: nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        systemExtensionManager.installOrUpdate()
                    } label: {
                        Text(primaryActionTitle)
                            .opacity(isExtensionBusy ? 0 : 1)
                            .overlay {
                                if isExtensionBusy {
                                    ProgressView().controlSize(.small)
                                }
                            }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isExtensionBusy || proxyManager.isBusy)
                    .help(isExtensionBusy ? systemExtensionManager.lastMessage : "")

                    Button(language.text("extension.refresh")) {
                        systemExtensionManager.refreshVersionInfo()
                    }
                    .disabled(isExtensionBusy)

                    Spacer()

                    Button(language.text("extension.uninstallButton")) {
                        confirmUninstall = true
                    }
                    .disabled(isExtensionBusy
                              || proxyManager.isBusy
                              || (!systemExtensionManager.versionInfo.isInstalled
                                  && systemExtensionManager.status != .installed
                                  && systemExtensionManager.status != .waitingForUserApproval))
                }

                Text(language.text("extension.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var isExtensionBusy: Bool {
        switch systemExtensionManager.status {
        case .installing, .uninstalling: return true
        default: return false
        }
    }

    private var guideCard: some View {
        SettingsCard(
            title: language.text("extension.guide.title"),
            subtitle: language.text("extension.guide.subtitle")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                numbered("1", language.text("extension.guide.1"))
                numbered("2", language.text("extension.guide.2"))
                numbered("3", language.text("extension.guide.3"))

                HStack(spacing: 10) {
                    Button(language.text("overview.step.approve.action")) {
                        openSystemSettings("x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(language.text("overview.approval.privacy")) {
                        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?General")
                    }

                    Spacer()
                }
                .padding(.top, 4)
            }
        }
    }

    private var waitingCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Label(language.text("extension.waiting"), systemImage: "clock.badge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(systemExtensionManager.lastMessage)
                    .font(.callout)
                Text(language.text("extension.waiting.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var primaryActionTitle: String {
        if !systemExtensionManager.versionInfo.isInstalled {
            return language.text("extension.action.install")
        }
        if systemExtensionManager.versionInfo.needsUpdate {
            return language.text("extension.action.update")
        }
        return language.text("extension.action.reinstall")
    }

    private var statusText: String {
        switch systemExtensionManager.status {
        case .unknown: return language.text("extension.status.unknown")
        case .installing: return language.text("extension.status.installing")
        case .uninstalling: return language.text("extension.status.uninstalling")
        case .waitingForUserApproval: return language.text("extension.status.waiting")
        case .installed: return language.text("extension.status.installed")
        case .notInstalled: return language.text("extension.status.notInstalled")
        case .failed(let message): return language.format("extension.status.failed", message)
        }
    }

    private func gridRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 148, alignment: .leading)
            Text(value)
                .font(.callout.monospaced())
            Spacer()
        }
    }

    private func numbered(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(n)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 16)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}
