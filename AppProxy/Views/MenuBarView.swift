import AppKit
import SwiftUI

/// 菜单栏弹出面板：紧凑、分层清晰的现代 macOS 风格
struct MenuBarView: View {
    @ObservedObject var systemExtensionManager: SystemExtensionManager
    @ObservedObject var proxyManager: ProxyManager
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var systemProxyMonitor: SystemProxyMonitor
    @ObservedObject var upstreamHealth: UpstreamHealthMonitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject private var appearance = AppearanceStore.shared

    private var isRunning: Bool {
        proxyManager.status == .enabled && proxyManager.isSessionConnected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            powerCard

            ruleList

            if case .waitingForUserApproval = systemExtensionManager.status {
                warningBanner(
                    text: language.text("flow.approval"),
                    actionTitle: language.text("menu.warn.approval.action")
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else if !systemExtensionManager.versionInfo.isInstalled || systemExtensionManager.versionInfo.needsUpdate {
                warningBanner(
                    text: language.text("flow.extension"),
                    actionTitle: language.text("menu.warn.extension.action")
                ) {
                    openSection("overview")
                }
            } else if configStore.config.enabledRules.isEmpty {
                warningBanner(
                    text: language.text("flow.rules"),
                    actionTitle: language.text("overview.step.rules.action")
                ) {
                    openSection("rules")
                }
            } else if !hasUpstreamProxy {
                warningBanner(
                    text: language.text("flow.upstream"),
                    actionTitle: language.text("overview.step.upstream.action")
                ) {
                    openSection("proxy")
                }
            } else if upstreamHealth.isUnreachable, isRunning {
                warningBanner(
                    text: language.text("menu.warn.upstream"),
                    actionTitle: language.text("menu.warn.upstream.action")
                ) {
                    openSection("proxy")
                }
            } else if let message = proxyManager.blockMessage, !isRunning {
                warningBanner(
                    text: message,
                    actionTitle: language.text("menu.openWindow")
                ) {
                    openSection("overview")
                }
            }

            footerActions
        }
        .padding(14)
        .frame(width: 340)
        .fixedSize(horizontal: true, vertical: false)
        .background(PopoverWindowAnchor())
        .background(WindowAppearanceAnchor(appearance: appearance.preference.nsAppearance))
        .preferredColorScheme(appearance.preference.colorScheme)
        .environment(\.locale, language.locale)
        .disabled(proxyManager.isQuitting)
        .onChange(of: language.preference) { _ in
            systemExtensionManager.refreshVersionInfo()
            systemProxyMonitor.refresh()
            Task {
                await upstreamHealth.check(
                    configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy
                )
            }
        }
        .onAppear {
            proxyManager.refreshSessionStatus()
            systemExtensionManager.refreshVersionInfo()
            systemProxyMonitor.refresh()
            Task {
                await upstreamHealth.check(
                    configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appProxyOpenMainWindow)) { _ in
            openMainWindow()
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            BrandMark(size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text("AppProxy")
                    .font(.headline)
                Text(isRunning ? language.text("menu.running") : language.text("menu.stopped"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            StatusChip(
                text: proxyManager.isBusy
                    ? language.text("menu.busy")
                    : (isRunning ? language.text("menu.running.chip") : language.text("menu.stopped.chip")),
                kind: proxyManager.isBusy
                    ? .info
                    : (isRunning ? .success : .neutral)
            )
        }
    }

    private var powerCard: some View {
        Button(action: toggleMasterProxy) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("topbar.proxy"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(isRunning ? language.text("menu.power.on") : language.text("menu.power.off"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                DisplaySwitch(isOn: isRunning)
                    .busyOverlay(proxyManager.isBusy || proxyManager.isQuitting)
            }
            .padding(12)
        }
        .buttonStyle(MenuBarRowButtonStyle())
        .background(cardBackground)
        .transaction { $0.disablesAnimations = true }
        .help(proxyManager.isBusy
              ? (proxyManager.busyMessage.isEmpty ? language.text("common.processing") : proxyManager.busyMessage)
              : "")
        .accessibilityLabel(language.text("topbar.proxy"))
        .accessibilityValue(isRunning ? language.text("common.on") : language.text("common.off"))
    }

    private func toggleMasterProxy() {
        guard !proxyManager.isBusy, !proxyManager.isQuitting else { return }
        let enabled = !isRunning
        Task {
            if enabled {
                systemProxyMonitor.refresh()
                await proxyManager.enableProxy(
                    with: configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
                )
            } else {
                await proxyManager.disableProxy()
            }
        }
    }

    private var ruleList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if configStore.config.rules.isEmpty {
                Text(language.text("menu.rules.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
            } else {
                ReorderableRuleList(
                    rules: configStore.config.rules,
                    scrollAfter: 10,
                    onCommit: { ids in
                        configStore.reorderRules(ids: ids)
                        Task { await syncRules() }
                    }
                ) { rule in
                    ruleRow(rule)
                } separator: {
                    Divider()
                        .padding(.leading, 56)
                }
                .padding(.vertical, 4)
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func ruleRow(_ rule: ProxyRule) -> some View {
        HStack(spacing: 0) {
            RuleDragHandle(ruleID: rule.id, helpText: language.text("rules.reorder"))
                .padding(.leading, 6)

            Button {
                setRuleEnabled(rule, enabled: !rule.enabled)
            } label: {
                HStack(spacing: 12) {
                    Image(nsImage: icon(for: rule))
                        .resizable()
                        .scaledToFit()
                        .padding(3)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                        )

                    Text(rule.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    DisplaySwitch(isOn: rule.enabled)
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .padding(.vertical, 8)
            }
            .buttonStyle(MenuBarRowButtonStyle())
            .transaction { $0.disablesAnimations = true }
            .accessibilityLabel(rule.name)
            .accessibilityValue(rule.enabled ? language.text("common.on") : language.text("common.off"))
        }
    }

    private func setRuleEnabled(_ rule: ProxyRule, enabled: Bool) {
        configStore.setRuleEnabled(id: rule.id, enabled: enabled)
        Task { await syncRules() }
    }

    private func icon(for rule: ProxyRule) -> NSImage {
        if let path = rule.appPath, !path.isEmpty {
            return InstalledAppScanner.icon(forPath: path)
        }
        let fallback = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 32, height: 32))
        fallback.size = NSSize(width: 32, height: 32)
        return fallback
    }

    private func syncRules() async {
        let runtime = configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
        guard proxyManager.isSessionConnected || proxyManager.status == .enabled else { return }
        await proxyManager.pushConfig(runtime, quiet: true)
    }

    private func warningBanner(
        text: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var footerActions: some View {
        VStack(spacing: 10) {
            Button {
                configStore.modify { $0.keepProxyAfterQuit.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(language.text("menu.keep"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    DisplaySwitch(
                        isOn: configStore.config.keepProxyAfterQuit,
                        controlSize: .small
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .buttonStyle(MenuBarRowButtonStyle())
            .transaction { $0.disablesAnimations = true }
            .background(cardBackground)
            .help(quitButtonHelp)
            .accessibilityLabel(language.text("menu.keep"))
            .accessibilityValue(configStore.config.keepProxyAfterQuit ? language.text("common.on") : language.text("common.off"))

            HStack(spacing: 10) {
                Button {
                    openMainWindow()
                } label: {
                    Text(language.text("menu.openWindow"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(proxyManager.isBusy || proxyManager.isQuitting)

                Button {
                    // 具体是否停代理由 keepProxyAfterQuit + AppDelegate 异步决定
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text(quitButtonTitle)
                        .opacity(proxyManager.isQuitting ? 0 : 1)
                        .overlay {
                            if proxyManager.isQuitting {
                                ProgressView().controlSize(.small)
                            }
                        }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(proxyManager.isBusy || proxyManager.isQuitting)
                .help(proxyManager.isQuitting ? language.text("menu.quitting") : quitButtonHelp)
            }
        }
    }

    private var quitButtonTitle: String {
        if configStore.config.keepProxyAfterQuit, isRunning {
            return language.text("menu.quit")
        }
        if isRunning {
            return language.text("menu.quitStop")
        }
        return language.text("menu.quit")
    }

    private var quitButtonHelp: String {
        if configStore.config.keepProxyAfterQuit {
            return language.text("menu.quit.help.keep")
        }
        return language.text("menu.quit.help.stop")
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }

    // MARK: - Helpers

    private var hasUpstreamProxy: Bool {
        configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy?.isValid == true
    }

    private func openSection(_ section: String) {
        AppNavigation.pendingSection = section
        NotificationCenter.default.post(name: .appProxyFocusSection, object: section)
        openMainWindow()
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
        // 关闭菜单栏弹窗，避免挡在主窗口前面
        dismiss()
    }
}
