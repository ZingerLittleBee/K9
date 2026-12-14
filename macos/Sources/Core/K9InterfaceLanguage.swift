import Foundation

public enum K9InterfaceLanguage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case en
    case zhHans = "zh-Hans"

    public static let defaultsKey = "AppleLanguages"
    public static let supportedLocalizations = ["en", "zh-Hans"]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system:
            return String(localized: "Follow System")
        case .en:
            return "English"
        case .zhHans:
            return "简体中文"
        }
    }

    public static var runningLocalization: String {
        let current = Bundle.main.preferredLocalizations.first ?? "en"
        return normalize(preferences: [current])
    }

    public static func currentSelection(
        defaults: UserDefaults = .standard,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> K9InterfaceLanguage {
        guard let bundleIdentifier,
              let saved = defaults.persistentDomain(forName: bundleIdentifier)?[defaultsKey] as? [String],
              !saved.isEmpty
        else {
            return .system
        }
        return normalize(preferences: saved) == "zh-Hans" ? .zhHans : .en
    }

    public static func apply(
        _ language: K9InterfaceLanguage,
        defaults: UserDefaults = .standard
    ) {
        switch language {
        case .system:
            defaults.removeObject(forKey: defaultsKey)
        case .en:
            defaults.set(["en"], forKey: defaultsKey)
        case .zhHans:
            defaults.set(["zh-Hans"], forKey: defaultsKey)
        }
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    }

    public static func systemPreferredLocalization(
        defaults: UserDefaults = .standard
    ) -> String {
        let globalLanguages = defaults.persistentDomain(forName: UserDefaults.globalDomain)?[defaultsKey] as? [String]
        return normalize(preferences: globalLanguages)
    }

    public func resolvedLocalization(systemLocalization: String = Self.systemPreferredLocalization()) -> String {
        switch self {
        case .system:
            return systemLocalization
        case .en:
            return "en"
        case .zhHans:
            return "zh-Hans"
        }
    }

    public func needsRestart(systemLocalization: String = Self.systemPreferredLocalization()) -> Bool {
        resolvedLocalization(systemLocalization: systemLocalization) != Self.runningLocalization
    }

    public static func displayName(for localization: String) -> String {
        switch localization {
        case "en":
            return "English"
        case "zh-Hans":
            return "简体中文"
        default:
            return Locale(identifier: localization).localizedString(forIdentifier: localization) ?? localization
        }
    }

    private static func normalize(preferences: [String]?) -> String {
        guard let preferences, !preferences.isEmpty else {
            return "en"
        }
        return Bundle.preferredLocalizations(from: supportedLocalizations, forPreferences: preferences).first ?? "en"
    }
}
