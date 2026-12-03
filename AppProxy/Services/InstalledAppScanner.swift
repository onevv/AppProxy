import AppKit
import Foundation

/// 已安装应用信息（图标、名称、Bundle ID、路径）
struct InstalledAppInfo: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var bundleIdentifier: String?
    var path: String
    var icon: NSImage
}

/// 扫描 /Applications（及可选目录）下的 .app，供规则添加使用
enum InstalledAppScanner {
    /// 从 .app 路径提取展示信息
    static func info(forAppAt path: String) -> InstalledAppInfo? {
        let url = URL(fileURLWithPath: path)
        guard path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path) else {
            return nil
        }

        let bundle = Bundle(url: url)
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let bundleID = bundle?.bundleIdentifier
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 32, height: 32)

        return InstalledAppInfo(
            name: name,
            bundleIdentifier: bundleID,
            path: (path as NSString).standardizingPath,
            icon: icon
        )
    }

    /// 为任意路径生成图标（自定义进程规则用）
    static func icon(forPath path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 32, height: 32)
        return icon
    }
}
