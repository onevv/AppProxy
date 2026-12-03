import AppKit
import SwiftUI

/// 概览页：状态总览 + 分步安装/授权引导
struct OverviewView: View {
    @ObservedObject var systemExtensionManager: SystemExtensionManager
    @ObservedObject var proxyManager: ProxyManager
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var systemProxyMonitor: SystemProxyMonitor
    @ObservedObject var upstreamHealth: UpstreamHealthMonitor
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject private var appearance = AppearanceStore.shared
    @ObservedObject private var updater = AppUpdater.shared
    var onOpenRulesPage: () -> Void
    var onOpenProxyPage: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(
                    title: language.text("overview.title"),
                    subtitle: language.text("overview.subtitle")
                )

                statusGrid

                if case .unreachable(let reason) = upstreamHealth.result, proxyManager.isSessionConnected {
                    SettingsCard(title: language.text("overview.unreachable.title"), subtitle: nil) {
                        Label(reason, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                        Text(language.text("overview.unreachable.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsCard(
                    title: language.text("overview.quick.title"),
                    subtitle: language.text("overview.quick.subtitle")
                ) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                            SetupStepRow(
                                index: index + 1,
                                title: step.title,
                                detail: step.detail,
                                done: step.done,
                                active: step.id == currentStepID,
                                actionTitle: step.id == currentStepID && !step.done ? step.actionTitle : nil,
                                actionBusy: step.id == "proxy" && proxyManager.isBusy,
                                actionBusyTitle: proxyManager.busyMessage.isEmpty
                                    ? language.text("overview.step.proxy.busy")
                                    : proxyManager.busyMessage,
                                action: step.id == currentStepID && !step.done ? step.action : nil
                            )
                            if index < steps.count - 1 {
                                Divider().padding(.leading, 42)
                            }
                        }
                    }
                }

                if case .waitingForUserApproval = systemExtensionManager.status {
                    approvalHelpCard
                }

                languageCard
                appearanceCard
                updateCard
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            systemExtensionManager.refreshVersionInfo()
            proxyManager.refreshSessionStatus()
            systemProxyMonitor.refresh()
            Task {
                await upstreamHealth.check(
                    configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy
                )
            }
        }
    }

    private var upstreamChip: StatusChip {
        switch upstreamHealth.result {
        case .reachable:
            return StatusChip(text: language.text("overview.chip.reachable"), kind: .success)
        case .unreachable:
            return StatusChip(text: language.text("overview.chip.unreachable"), kind: .danger)
        case .skipped:
            return StatusChip(
                text: hasUpstreamProxy
                    ? language.text("overview.chip.checking")
                    : language.text("overview.chip.missing"),
                kind: .warning
            )
        }
    }

    // MARK: - Status

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metricCard(
                title: language.text("overview.metric.proxy"),
                value: proxyManager.isSessionConnected
                    ? language.text("overview.metric.running")
                    : language.text("overview.metric.off")
            )
            metricCard(
                title: language.text("overview.metric.extension"),
                value: systemExtensionManager.versionInfo.installedDisplay,
                chip: extensionChip
            )
            metricCard(
                title: language.text("overview.metric.upstream"),
                value: effectiveProxyText,
                chip: upstreamChip
            )
            metricCard(
                title: language.text("overview.metric.rules"),
                value: language.format("overview.metric.rules.count", configStore.config.enabledRules.count),
                chip: configStore.config.enabledRules.isEmpty
                    ? StatusChip(text: language.text("overview.chip.pending"), kind: .warning)
                    : StatusChip(text: language.text("overview.chip.ready"), kind: .success)
            )
        }
    }

    private func metricCard(title: String, value: String, chip: StatusChip? = nil) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let chip {
                        chip
                    }
                }
                Text(value)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    private var extensionChip: StatusChip {
        if !systemExtensionManager.versionInfo.isInstalled {
            return StatusChip(text: language.text("overview.chip.uninstalled"), kind: .danger)
        }
        if systemExtensionManager.versionInfo.needsUpdate {
            return StatusChip(text: language.text("overview.chip.update"), kind: .warning)
        }
        return StatusChip(text: language.text("overview.chip.latest"), kind: .success)
    }

    // MARK: - Steps

    private struct Step: Identifiable {
        let id: String
        let title: String
        let detail: String
        let done: Bool
        let actionTitle: String
        let action: () -> Void
    }

    private var steps: [Step] {
        [
            Step(
                id: "extension",
                title: language.text("overview.step.extension.title"),
                detail: systemExtensionManager.versionInfo.isInstalled
                    ? language.format(
                        systemExtensionManager.versionInfo.needsUpdate
                            ? "overview.step.extension.detail.outdated"
                            : "overview.step.extension.detail.current",
                        systemExtensionManager.versionInfo.installedDisplay,
                        systemExtensionManager.versionInfo.embeddedDisplay
                    )
                    : language.text("overview.step.extension.detail.missing"),
                done: systemExtensionManager.versionInfo.isInstalled && !systemExtensionManager.versionInfo.needsUpdate,
                actionTitle: systemExtensionManager.versionInfo.isInstalled
                    ? language.text("overview.step.extension.update")
                    : language.text("overview.step.extension.install"),
                action: { systemExtensionManager.installOrUpdate() }
            ),
            Step(
                id: "approve",
                title: language.text("overview.step.approve.title"),
                detail: language.text("overview.step.approve.detail"),
                done: systemExtensionManager.versionInfo.isInstalled
                    && systemExtensionManager.status != .waitingForUserApproval,
                actionTitle: language.text("overview.step.approve.action"),
                action: {
                    openSystemSettings("x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
                }
            ),
            Step(
                id: "rules",
                title: language.text("overview.step.rules.title"),
                detail: language.text("overview.step.rules.detail"),
                done: !configStore.config.enabledRules.isEmpty,
                actionTitle: language.text("overview.step.rules.action"),
                action: onOpenRulesPage
            ),
            Step(
                id: "upstream",
                title: language.text("overview.step.upstream.title"),
                detail: upstreamStepDetail,
                done: hasUpstreamProxy && !upstreamHealth.isUnreachable,
                actionTitle: language.text("overview.step.upstream.action"),
                action: onOpenProxyPage
            ),
            Step(
                id: "proxy",
                title: language.text("overview.step.proxy.title"),
                detail: proxyManager.blockMessage ?? language.text("overview.step.proxy.detail"),
                done: proxyManager.isSessionConnected,
                actionTitle: language.text("overview.step.proxy.action"),
                action: {
                    Task {
                        systemProxyMonitor.refresh()
                        await proxyManager.enableProxy(
                            with: configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
                        )
                    }
                }
            )
        ]
    }

    private var currentStepID: String {
        steps.first(where: { !$0.done })?.id ?? steps.last!.id
    }

    private var hasUpstreamProxy: Bool {
        configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy?.isValid == true
    }

    private var effectiveProxyText: String {
        configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy?.displayString
            ?? language.text("common.none")
    }

    private var upstreamStepDetail: String {
        if case .unreachable(let reason) = upstreamHealth.result {
            return reason
        }
        return language.text("overview.step.upstream.detail")
    }

    private var languageCard: some View {
        SettingsCard(
            title: language.text("language.title"),
            subtitle: language.text("language.subtitle")
        ) {
            Picker(language.text("language.title"), selection: $language.preference) {
                ForEach(AppLanguage.allCases) { item in
                    Text(languageTitle(item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var updateCard: some View {
        SettingsCard(
            title: language.text("update.title"),
            subtitle: language.text("update.subtitle")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    Text(language.format("update.current", currentAppVersion))
                        .font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Button {
                        updater.checkNow()
                    } label: {
                        Text(language.text("update.check"))
                            .opacity(updater.isBusy ? 0 : 1)
                            .overlay {
                                if updater.isBusy {
                                    ProgressView().controlSize(.small)
                                }
                            }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.isBusy)
                }

                Text(updateStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if case .failed(let message) = updater.phase, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(language.text("update.extension.note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var currentAppVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "v\(short)"
    }

    private var updateStatusText: String {
        switch updater.phase {
        case .idle:
            return language.text("update.status.idle")
        case .checking:
            return language.text("update.status.checking")
        case .downloading(let version):
            return language.format("update.status.downloading", version)
        case .installing(let version):
            return language.format("update.status.installing", version)
        case .upToDate:
            return language.text("update.status.latest")
        case .failed:
            return language.text("update.status.failed")
        }
    }

    private var appearanceCard: some View {
        SettingsCard(
            title: language.text("appearance.title"),
            subtitle: language.text("appearance.subtitle")
        ) {
            Picker(language.text("appearance.title"), selection: $appearance.preference) {
                ForEach(AppAppearance.allCases) { item in
                    Text(appearanceTitle(item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private func appearanceTitle(_ item: AppAppearance) -> String {
        switch item {
        case .system:
            return language.text("appearance.followSystem")
        case .light:
            return language.text("appearance.light")
        case .dark:
            return language.text("appearance.dark")
        }
    }

    private func languageTitle(_ item: AppLanguage) -> String {
        switch item {
        case .system:
            return language.text("language.followSystem")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        case .zhHant:
            return "繁體中文"
        }
    }

    private var approvalHelpCard: some View {
        SettingsCard(title: language.text("overview.approval.title"), subtitle: nil) {
            VStack(alignment: .leading, spacing: 10) {
                Label(systemExtensionManager.lastMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.callout)

                Text(language.text("overview.approval.path"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
            }
        }
    }

    private func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}
