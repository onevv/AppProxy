import AppKit

extension Notification.Name {
    static let appProxyOpenMainWindow = Notification.Name("appProxyOpenMainWindow")
    static let appProxyFocusSection = Notification.Name("appProxyFocusSection")
}

enum AppNavigation {
    static var pendingSection: String?
}

/// 处理 Dock/访达二次点击，以及退出时停用透明代理
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 由 SwiftUI App 注入，供退出时异步清理代理
    weak var proxyManager: ProxyManager?

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        NotificationCenter.default.post(name: .appProxyOpenMainWindow, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏应用：保持 accessory 激活策略，避免额外 Dock 图标
        NSApp.setActivationPolicy(.accessory)
        AppUpdater.shared.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let proxyManager else {
            return .terminateNow
        }

        // 异步清理，避免主线程 semaphore 卡死；UI 可通过 isBusy/isQuitting 显示加载态
        Task { @MainActor in
            await proxyManager.prepareForQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 清理已在 ShouldTerminate 异步完成，这里不再同步阻塞
    }
}
