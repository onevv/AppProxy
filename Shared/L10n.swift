import Foundation

/// 界面语言。`system` 跟随 macOS 首选语言，并在简体中文、English、繁體中文之间回落。
enum AppLanguage: String, CaseIterable, Identifiable, Equatable {
    case system
    case zhHans = "zh-Hans"
    case en
    case zhHant = "zh-Hant"

    var id: String { rawValue }

    /// 实际加载的 .lproj 代码
    var code: String {
        switch self {
        case .system:
            return Self.resolveSystemCode()
        case .zhHans:
            return "zh-Hans"
        case .en:
            return "en"
        case .zhHant:
            return "zh-Hant"
        }
    }

    static func resolveSystemCode(preferred: [String] = Locale.preferredLanguages) -> String {
        for language in preferred {
            let id = language.replacingOccurrences(of: "_", with: "-").lowercased()
            if id.hasPrefix("zh-hant")
                || id.contains("-hant")
                || id.hasPrefix("zh-tw")
                || id.hasPrefix("zh-hk")
                || id.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if id.hasPrefix("zh") {
                return "zh-Hans"
            }
            if id.hasPrefix("en") {
                return "en"
            }
        }
        return "en"
    }
}

/// 按当前偏好从 App 包内的 Localizable.strings 取文案。不修改 AppleLanguages，因此切换后无需重启。
enum L10n {
    static let defaultsKey = "appLanguage"

    static var preference: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? AppLanguage.system.rawValue
        return AppLanguage(rawValue: raw) ?? .system
    }

    static func text(_ key: String) -> String {
        let value = bundle(for: preference.code).localizedString(forKey: key, value: nil, table: nil)
        if value != key {
            return value
        }
        return bundle(for: "zh-Hans").localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: text(key), arguments: args)
    }

    private static func bundle(for code: String) -> Bundle {
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return .main
    }
}
