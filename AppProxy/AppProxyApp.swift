import SwiftUI

@main
struct AppProxyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var systemExtensionManager = SystemExtensionManager()
    @StateObject private var proxyManager = ProxyManager()
    @StateObject private var configStore = ConfigStore()
    @StateObject private var systemProxyMonitor = SystemProxyMonitor()
    @StateObject private var upstreamHealth = UpstreamHealthMonitor()
    @State private var selfHealer: ProxySelfHealer?
    @State private var didBootstrap = false

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                systemExtensionManager: systemExtensionManager,
                proxyManager: proxyManager,
                configStore: configStore,
                systemProxyMonitor: systemProxyMonitor,
                upstreamHealth: upstreamHealth
            )
        } label: {
            MenuBarLabel(openMainWindowOnLaunch: true)
                .task { await bootstrapServices() }
        }
        .menuBarExtraStyle(.window)

        Window("AppProxy", id: "main") {
            MainWindowView(
                systemExtensionManager: systemExtensionManager,
                proxyManager: proxyManager,
                configStore: configStore,
                systemProxyMonitor: systemProxyMonitor,
                upstreamHealth: upstreamHealth
            )
            .frame(minWidth: 860, minHeight: 640)
            .onAppear {
                appDelegate.proxyManager = proxyManager
                proxyManager.configStore = configStore
            }
        }
        .defaultSize(width: 960, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }

    /// 挂在常驻的菜单栏图标上。弹窗内容每次打开都会重建，不能把启动逻辑放在那里。
    private func bootstrapServices() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        appDelegate.proxyManager = proxyManager
        proxyManager.configStore = configStore
        await proxyManager.loadOrCreateManager()
        proxyManager.startGate = { [systemExtensionManager, configStore, systemProxyMonitor] in
            let runtime = configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
            let waiting: Bool
            if case .waitingForUserApproval = systemExtensionManager.status {
                waiting = true
            } else {
                waiting = false
            }
            return ProxyStartGate(
                extensionInstalled: systemExtensionManager.versionInfo.isInstalled,
                needsUpdate: systemExtensionManager.versionInfo.needsUpdate,
                waitingForApproval: waiting,
                hasEnabledRule: !configStore.config.enabledRules.isEmpty,
                hasUpstream: runtime.activeProxy?.isValid == true
            )
        }
        systemProxyMonitor.refresh()
        await proxyManager.restorePreferredProxyIfNeeded(
            runtimeConfig: configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
        )

        upstreamHealth.start {
            configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy).activeProxy
        }
        systemProxyMonitor.onChange = { _ in
            Task {
                let runtime = configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
                if proxyManager.isSessionConnected || proxyManager.status == .enabled {
                    await proxyManager.pushConfig(runtime, quiet: true)
                }
                await upstreamHealth.check(runtime.activeProxy)
            }
        }

        if selfHealer == nil {
            let healer = ProxySelfHealer(
                proxyManager: proxyManager,
                configStore: configStore,
                systemProxyMonitor: systemProxyMonitor,
                upstreamHealth: upstreamHealth
            )
            healer.start()
            selfHealer = healer
        }
    }
}

/// 菜单栏图标；启动台/访达启动时顺带打开主窗口
private struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow
    var openMainWindowOnLaunch: Bool = false
    @State private var didOpenOnLaunch = false

    var body: some View {
        Image(systemName: "shield.lefthalf.filled")
            .font(.system(size: 16, weight: .semibold))
            .scaleEffect(1.18)
            .frame(width: 22, height: 22)
            .accessibilityLabel("AppProxy")
            .task {
                guard openMainWindowOnLaunch, !didOpenOnLaunch else { return }
                didOpenOnLaunch = true
                // 稍延后，等 Scene / openWindow 就绪
                try? await Task.sleep(nanoseconds: 150_000_000)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}
