import SwiftUI

/// 界面语言偏好。默认跟随系统，写入 UserDefaults 后立即刷新已打开的界面。
@MainActor
final class LanguageStore: ObservableObject {
    static let shared = LanguageStore()

    @Published var preference: AppLanguage {
        didSet {
            UserDefaults.standard.set(preference.rawValue, forKey: L10n.defaultsKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: L10n.defaultsKey) ?? AppLanguage.system.rawValue
        preference = AppLanguage(rawValue: raw) ?? .system
    }

    var locale: Locale {
        switch preference {
        case .system:
            return .autoupdatingCurrent
        case .zhHans, .en, .zhHant:
            return Locale(identifier: preference.code)
        }
    }

    func text(_ key: String) -> String {
        _ = preference
        return L10n.text(key)
    }

    func format(_ key: String, _ args: CVarArg...) -> String {
        _ = preference
        return String(format: L10n.text(key), locale: locale, arguments: args)
    }
}
