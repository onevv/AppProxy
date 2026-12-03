import AppKit
import SwiftUI

/// 界面外观。`system` 跟随 macOS 的浅色 / 深色设置。
enum AppAppearance: String, CaseIterable, Identifiable, Equatable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// 外观偏好。只作用于本应用的窗口和弹窗，不改菜单栏图标所在的系统状态栏。
@MainActor
final class AppearanceStore: ObservableObject {
    static let shared = AppearanceStore()
    static let defaultsKey = "appAppearance"

    @Published var preference: AppAppearance {
        didSet {
            UserDefaults.standard.set(preference.rawValue, forKey: Self.defaultsKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.defaultsKey) ?? AppAppearance.system.rawValue
        preference = AppAppearance(rawValue: raw) ?? .system
    }
}

/// 把当前外观写到所在窗口。`nil` 表示继续跟随系统。
struct WindowAppearanceAnchor: NSViewRepresentable {
    var appearance: NSAppearance?

    func makeNSView(context: Context) -> NSView {
        let view = Anchor()
        view.appearanceOverride = appearance
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? Anchor)?.appearanceOverride = appearance
    }

    private final class Anchor: NSView {
        var appearanceOverride: NSAppearance? {
            didSet { window?.appearance = appearanceOverride }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.appearance = appearanceOverride
        }
    }
}
