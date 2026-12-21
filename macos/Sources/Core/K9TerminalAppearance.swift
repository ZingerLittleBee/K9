import AppKit
import CoreText
import Foundation
import GhosttyTerminal
import GhosttyTheme

public enum K9TerminalCursorStyle: String, Codable, CaseIterable, Sendable {
    case block
    case bar
    case underline

    public var terminalCursorStyle: TerminalCursorStyle {
        switch self {
        case .block:
            return .block
        case .bar:
            return .bar
        case .underline:
            return .underline
        }
    }

    init(rexValue: String?) {
        switch rexValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "bar":
            self = .bar
        case "underline":
            self = .underline
        default:
            self = .block
        }
    }
}

public enum K9TerminalColorSource: String, Codable, CaseIterable, Sendable {
    case rex
    case custom
}

public struct K9TerminalAppearance: Codable, Equatable, Sendable {
    public static let fontSizeRange = 9 ... 28
    public static let lineHeightRange = 80 ... 200
    public static let lineHeightStep = 5
    public static let paddingRange = 0 ... 40
    public static let fallbackFontFamily = "Menlo"
    public static let fallbackFontSize = 13

    private static let defaultsKey = "k9.terminal.appearance"
    private static let legacyFontSizeKey = "k9.terminal.fontSize"
    private static let legacyDefaultFontSize = 13.0
    private static let rexSuiteName = "com.superlogical.rex"

    public var fontFamily: String
    public var fontSize: Int
    public var lineHeight: Int
    public var fontThicken: Bool
    public var cursorStyle: K9TerminalCursorStyle
    public var cursorBlink: Bool
    public var paddingX: Int
    public var paddingY: Int
    public var colorSource: K9TerminalColorSource
    public var lightTheme: String
    public var darkTheme: String

    private enum CodingKeys: String, CodingKey {
        case fontFamily
        case fontSize
        case lineHeight
        case fontThicken
        case cursorStyle
        case cursorBlink
        case paddingX
        case paddingY
        case colorSource
        case lightTheme
        case darkTheme
    }

    public init(
        fontFamily: String = K9TerminalAppearance.fallbackFontFamily,
        fontSize: Int = K9TerminalAppearance.fallbackFontSize,
        lineHeight: Int = 100,
        fontThicken: Bool = true,
        cursorStyle: K9TerminalCursorStyle = .block,
        cursorBlink: Bool = false,
        paddingX: Int = 12,
        paddingY: Int = 10,
        colorSource: K9TerminalColorSource = .rex,
        lightTheme: String = K9TerminalThemes.k9LightName,
        darkTheme: String = K9TerminalThemes.k9DarkName
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineHeight = lineHeight
        self.fontThicken = fontThicken
        self.cursorStyle = cursorStyle
        self.cursorBlink = cursorBlink
        self.paddingX = paddingX
        self.paddingY = paddingY
        self.colorSource = colorSource
        self.lightTheme = lightTheme
        self.darkTheme = darkTheme
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }
        let base = K9TerminalAppearance()
        self.init(
            fontFamily: value(String.self, .fontFamily) ?? base.fontFamily,
            fontSize: value(Int.self, .fontSize) ?? base.fontSize,
            lineHeight: value(Int.self, .lineHeight) ?? base.lineHeight,
            fontThicken: value(Bool.self, .fontThicken) ?? base.fontThicken,
            cursorStyle: value(K9TerminalCursorStyle.self, .cursorStyle) ?? base.cursorStyle,
            cursorBlink: value(Bool.self, .cursorBlink) ?? base.cursorBlink,
            paddingX: value(Int.self, .paddingX) ?? base.paddingX,
            paddingY: value(Int.self, .paddingY) ?? base.paddingY,
            colorSource: value(K9TerminalColorSource.self, .colorSource) ?? base.colorSource,
            lightTheme: value(String.self, .lightTheme) ?? base.lightTheme,
            darkTheme: value(String.self, .darkTheme) ?? base.darkTheme
        )
        self = clamped()
    }

    public func clamped() -> K9TerminalAppearance {
        var copy = self
        let family = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fontFamily = family.isEmpty ? Self.fallbackFontFamily : family
        copy.fontSize = Self.clamp(fontSize, to: Self.fontSizeRange)
        copy.lineHeight = Self.clamp(lineHeight, to: Self.lineHeightRange)
        copy.paddingX = Self.clamp(paddingX, to: Self.paddingRange)
        copy.paddingY = Self.clamp(paddingY, to: Self.paddingRange)
        if lightTheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.lightTheme = K9TerminalThemes.k9LightName
        }
        if darkTheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.darkTheme = K9TerminalThemes.k9DarkName
        }
        return copy
    }

    public static func rexDefaults() -> K9TerminalAppearance {
        var appearance = K9TerminalAppearance()
        guard let rex = UserDefaults(suiteName: rexSuiteName) else { return appearance }
        if let name = rex.string(forKey: "Workspace.terminalFontName"), let family = installedFamily(matching: name) {
            appearance.fontFamily = family
        }
        if let size = rex.object(forKey: "Workspace.terminalFontPointSize") as? NSNumber {
            appearance.fontSize = Int(size.doubleValue.rounded())
        }
        if let smoothing = rex.object(forKey: "Workspace.terminalFontSmoothing") as? NSNumber {
            appearance.fontThicken = smoothing.boolValue
        }
        appearance.cursorStyle = K9TerminalCursorStyle(rexValue: rex.string(forKey: "Workspace.terminalCursorStyle"))
        return appearance.clamped()
    }

    public static func monospaceFontFamilies() -> [String] {
        queryMonospaceFontFamilies()
    }

    public static func loadMonospaceFontFamilies(forceRefresh: Bool = false) async -> [String] {
        await K9TerminalAppearanceCache.shared.loadMonospaceFontFamilies(forceRefresh: forceRefresh)
    }

    public static func loadRexDefaults() async -> K9TerminalAppearance {
        await Task.detached(priority: .userInitiated) {
            K9TerminalAppearance.rexDefaults()
        }.value
    }

    fileprivate static func queryMonospaceFontFamilies() -> [String] {
        let collection = CTFontCollectionCreateFromAvailableFonts(nil)
        guard let descriptors = CTFontCollectionCreateMatchingFontDescriptors(collection) as? [CTFontDescriptor] else {
            return []
        }
        let symbolicTraitKey = kCTFontSymbolicTrait as String
        var families = Set<String>()
        for descriptor in descriptors {
            guard let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [String: Any],
                  let symbolic = (traits[symbolicTraitKey] as? NSNumber)?.uint32Value,
                  CTFontSymbolicTraits(rawValue: symbolic).contains(.traitMonoSpace),
                  let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String,
                  !family.isEmpty
            else {
                continue
            }
            families.insert(family)
        }
        return families.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public static func load(from defaults: UserDefaults = .standard) -> K9TerminalAppearance {
        if let data = defaults.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(K9TerminalAppearance.self, from: data)
        {
            return saved
        }
        var appearance = rexDefaults()
        if let legacy = defaults.object(forKey: legacyFontSizeKey) as? NSNumber, legacy.doubleValue != legacyDefaultFontSize {
            appearance.fontSize = Int(legacy.doubleValue.rounded())
        }
        appearance = appearance.clamped()
        defaults.removeObject(forKey: legacyFontSizeKey)
        appearance.save(to: defaults)
        return appearance
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public func terminalConfiguration() -> TerminalConfiguration {
        let appearance = clamped()
        return TerminalConfiguration(startingFrom: .default) { builder in
            builder.withFontFamily(appearance.fontFamily)
            builder.withFontSize(Float(appearance.fontSize))
            builder.withFontThicken(appearance.fontThicken)
            builder.withCursorStyle(appearance.cursorStyle.terminalCursorStyle)
            builder.withCursorStyleBlink(appearance.cursorBlink)
            builder.withWindowPaddingX(appearance.paddingX)
            builder.withWindowPaddingY(appearance.paddingY)
            if appearance.lineHeight != 100 {
                builder.withCustom("adjust-cell-height", "\(appearance.lineHeight - 100)%")
            }
            builder.withCustom("scrollback-limit", "10000000")
            builder.withCustom("scroll-to-bottom", "no-keystroke,no-output")
            builder.withCustom("copy-on-select", "false")
            builder.withCustom("macos-option-as-alt", "true")
        }
    }

    public func requestedColors(dark: Bool) -> K9TerminalColors? {
        guard colorSource == .custom else { return nil }
        return K9TerminalThemes.resolvedColors(named: dark ? darkTheme : lightTheme, dark: dark)
    }

    private static func installedFamily(matching name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []
        let familySet = Set(families)
        if familySet.contains(trimmed) {
            return trimmed
        }
        let descriptor = CTFontDescriptorCreateWithNameAndSize(trimmed as CFString, 12)
        let mandatory = NSSet(object: kCTFontNameAttribute) as CFSet
        if let matched = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, mandatory),
           let family = CTFontDescriptorCopyAttribute(matched, kCTFontFamilyNameAttribute) as? String,
           familySet.contains(family)
        {
            return family
        }
        return nil
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

enum K9TerminalHex {
    static func normalize(_ value: String?) -> String? {
        guard var text = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, text.allSatisfy(\.isHexDigit) else { return nil }
        return text.uppercased()
    }

    static func color(_ value: String?) -> TerminalColor? {
        guard let hex = normalize(value), let rgb = UInt32(hex, radix: 16) else { return nil }
        return TerminalColor(
            red: UInt8((rgb >> 16) & 0xFF),
            green: UInt8((rgb >> 8) & 0xFF),
            blue: UInt8(rgb & 0xFF)
        )
    }

    static func luminance(_ color: TerminalColor) -> Double {
        0.299 * Double(color.red) + 0.587 * Double(color.green) + 0.114 * Double(color.blue)
    }

    static func contrastingCursorText(for cursor: String, background: String?) -> String {
        guard let cursorColor = color(cursor) else { return "FFFFFF" }
        if luminance(cursorColor) < 128 {
            return "FFFFFF"
        }
        if let background, let bgColor = color(background), luminance(bgColor) < 128 {
            return background
        }
        return "000000"
    }

    static func palette(_ entries: [Int: String]) -> [Int: String] {
        var result: [Int: String] = [:]
        for (index, value) in entries where (0 ... 255).contains(index) {
            if let color = normalize(value) {
                result[index] = color
            }
        }
        return result
    }

    static func paletteArgs(_ palette: [Int: String]) -> [String] {
        palette.sorted { $0.key < $1.key }.map { "\($0.key)=#\($0.value)" }
    }
}

public struct K9TerminalColors: Equatable, Sendable {
    public let background: String
    public let foreground: String
    public let cursor: String?
    public let cursorText: String?
    public let selectionBackground: String?
    public let selectionForeground: String?
    public let palette: [Int: String]
    public let isDark: Bool
    public let backgroundColor: TerminalColor
    public let foregroundColor: TerminalColor
    public let swatchColors: [TerminalColor]

    public init(
        background: String,
        foreground: String,
        cursor: String? = nil,
        cursorText: String? = nil,
        selectionBackground: String? = nil,
        selectionForeground: String? = nil,
        palette: [Int: String] = [:]
    ) {
        let normalizedBackground = K9TerminalHex.normalize(background) ?? "000000"
        let normalizedForeground = K9TerminalHex.normalize(foreground) ?? "FFFFFF"
        let normalizedPalette = K9TerminalHex.palette(palette)
        let bgColor = K9TerminalHex.color(normalizedBackground) ?? TerminalColor(red: 0, green: 0, blue: 0)
        let fgColor = K9TerminalHex.color(normalizedForeground) ?? TerminalColor(red: 255, green: 255, blue: 255)
        let luminance = K9TerminalHex.luminance(bgColor)

        self.background = normalizedBackground
        self.foreground = normalizedForeground
        self.cursor = K9TerminalHex.normalize(cursor)
        self.cursorText = K9TerminalHex.normalize(cursorText)
        self.selectionBackground = K9TerminalHex.normalize(selectionBackground)
        self.selectionForeground = K9TerminalHex.normalize(selectionForeground)
        self.palette = normalizedPalette
        self.isDark = luminance < 128
        self.backgroundColor = bgColor
        self.foregroundColor = fgColor
        self.swatchColors = (1 ... 6).map { index in
            K9TerminalHex.color(normalizedPalette[index]) ?? fgColor
        }
    }

    init(definition: GhosttyThemeDefinition) {
        self.init(
            background: definition.background,
            foreground: definition.foreground,
            cursor: definition.cursorColor,
            cursorText: definition.cursorText,
            selectionBackground: definition.selectionBackground,
            selectionForeground: definition.selectionForeground,
            palette: definition.palette
        )
    }

    public func terminalConfiguration() -> TerminalConfiguration {
        TerminalConfiguration { builder in
            builder.withBackground(background)
            builder.withForeground(foreground)
            if let cursor {
                builder.withCursorColor(cursor)
                let resolvedCursorText = cursorText ?? K9TerminalHex.contrastingCursorText(for: cursor, background: background)
                builder.withCursorText(resolvedCursorText)
            } else if let cursorText {
                builder.withCursorText(cursorText)
            }
            if let selectionBackground {
                builder.withSelectionBackground(selectionBackground)
            }
            if let selectionForeground {
                builder.withSelectionForeground(selectionForeground)
            }
            for (index, color) in palette.sorted(by: { $0.key < $1.key }) {
                builder.withPalette(index, color: "#\(color)")
            }
        }
    }

    public func rexThemeArgs() -> [String: Any] {
        var args: [String: Any] = [
            "foreground": "#\(foreground)",
            "background": "#\(background)",
        ]
        if let cursor {
            args["cursor"] = "#\(cursor)"
        }
        if !palette.isEmpty {
            args["palette"] = K9TerminalHex.paletteArgs(palette)
        }
        return args
    }
}

public struct K9TerminalThemeChoice: Identifiable, Equatable, Sendable {
    public let name: String
    public let colors: K9TerminalColors
    public let isBuiltIn: Bool

    public var id: String {
        name
    }

    public var isDark: Bool {
        colors.isDark
    }
}

public enum K9TerminalThemes {
    public static let k9LightName = "K9 Light"
    public static let k9DarkName = "K9 Dark"

    public static let k9Light = K9TerminalColors(
        background: "F8F9FB",
        foreground: "1F2329",
        cursor: "007AFF",
        selectionBackground: "C7DFFB",
        selectionForeground: "111827",
        palette: [
            0: "1F2329", 1: "CF222E", 2: "1A7F37", 3: "9A6700",
            4: "0969DA", 5: "8250DF", 6: "1B7C83", 7: "6E7781",
            8: "57606A", 9: "D1242F", 10: "2DA44E", 11: "BF8700",
            12: "218BFF", 13: "A475F9", 14: "3192AA", 15: "111827",
        ]
    )

    public static let k9Dark = K9TerminalColors(
        background: "14161B",
        foreground: "E4E7EE",
        cursor: "60A5FA",
        selectionBackground: "2B4C7E",
        selectionForeground: "FFFFFF",
        palette: [
            0: "1C1F26", 1: "F87171", 2: "4ADE80", 3: "FBBF24",
            4: "60A5FA", 5: "C084FC", 6: "22D3EE", 7: "D1D5DB",
            8: "6B7280", 9: "FCA5A5", 10: "86EFAC", 11: "FDE68A",
            12: "93C5FD", 13: "D8B4FE", 14: "67E8F9", 15: "F9FAFB",
        ]
    )

    public static var builtInTheme: TerminalTheme {
        TerminalTheme(light: k9Light.terminalConfiguration(), dark: k9Dark.terminalConfiguration())
    }

    fileprivate struct ThemeCatalog: Sendable {
        let all: [K9TerminalThemeChoice]
        let light: [K9TerminalThemeChoice]
        let dark: [K9TerminalThemeChoice]
        let byName: [String: K9TerminalThemeChoice]
    }

    private static let defaultChoices = [
        K9TerminalThemeChoice(name: k9LightName, colors: k9Light, isBuiltIn: true),
        K9TerminalThemeChoice(name: k9DarkName, colors: k9Dark, isBuiltIn: true),
    ]

    private static let builtInLightChoices = defaultChoices.filter { !$0.isDark }
    private static let builtInDarkChoices = defaultChoices.filter { $0.isDark }

    fileprivate static let catalog: ThemeCatalog = {
        let builtInNames = Set(defaultChoices.map(\.name))
        let all = GhosttyThemeCatalog.allThemes
            .filter { !builtInNames.contains($0.name) }
            .map { K9TerminalThemeChoice(name: $0.name, colors: K9TerminalColors(definition: $0), isBuiltIn: false) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var light = builtInLightChoices
        var dark = builtInDarkChoices
        light.reserveCapacity(light.count + all.count / 2)
        dark.reserveCapacity(dark.count + all.count / 2)
        for item in all {
            if item.isDark {
                dark.append(item)
            } else {
                light.append(item)
            }
        }
        let byName = Dictionary(
            all.map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return ThemeCatalog(all: all, light: light, dark: dark, byName: byName)
    }()

    public static func choice(named name: String) -> K9TerminalThemeChoice? {
        if let builtIn = defaultChoices.first(where: { $0.name == name }) {
            return builtIn
        }
        return catalog.byName[name]
    }

    public static func colors(named name: String) -> K9TerminalColors? {
        choice(named: name)?.colors
    }

    public static func resolvedColors(named name: String, dark: Bool) -> K9TerminalColors {
        colors(named: name) ?? (dark ? k9Dark : k9Light)
    }

    public static func builtInChoices(dark: Bool) -> [K9TerminalThemeChoice] {
        dark ? builtInDarkChoices : builtInLightChoices
    }

    public static func choices(dark: Bool) -> [K9TerminalThemeChoice] {
        dark ? catalog.dark : catalog.light
    }

    public static func preloadCatalog() async {
        await K9TerminalThemeCatalogLoader.shared.ensureLoaded()
    }

    public static func loadCatalogChoices() async -> [K9TerminalThemeChoice] {
        await K9TerminalThemeCatalogLoader.shared.ensureLoaded()
        return catalog.all
    }

    public static func loadChoices(dark: Bool) async -> [K9TerminalThemeChoice] {
        await K9TerminalThemeCatalogLoader.shared.ensureLoaded()
        return dark ? catalog.dark : catalog.light
    }

    public static func customTheme(for appearance: K9TerminalAppearance) -> TerminalTheme {
        TerminalTheme(
            light: resolvedColors(named: appearance.lightTheme, dark: false).terminalConfiguration(),
            dark: resolvedColors(named: appearance.darkTheme, dark: true).terminalConfiguration()
        )
    }
}

private actor K9TerminalAppearanceCache {
    static let shared = K9TerminalAppearanceCache()

    private var monospaceFamilies: [String]?
    private var loadingTask: Task<[String], Never>?

    func loadMonospaceFontFamilies(forceRefresh: Bool) async -> [String] {
        if !forceRefresh, let monospaceFamilies {
            return monospaceFamilies
        }
        if !forceRefresh, let loadingTask {
            return await loadingTask.value
        }
        let task = Task.detached(priority: .userInitiated) {
            K9TerminalAppearance.queryMonospaceFontFamilies()
        }
        loadingTask = task
        let result = await task.value
        monospaceFamilies = result
        loadingTask = nil
        return result
    }
}

private actor K9TerminalThemeCatalogLoader {
    static let shared = K9TerminalThemeCatalogLoader()

    private var isLoaded = false
    private var loadingTask: Task<Void, Never>?

    func ensureLoaded() async {
        if isLoaded {
            return
        }
        if let loadingTask {
            await loadingTask.value
            return
        }
        let task = Task.detached(priority: .userInitiated) {
            _ = K9TerminalThemes.catalog
        }
        loadingTask = task
        await task.value
        isLoaded = true
        loadingTask = nil
    }
}

public struct RexTerminalTheme: Codable, Equatable, Sendable {
    public var foreground: String?
    public var background: String?
    public var cursor: String?
    public var cursorText: String?
    public var palette: [Int: String]
    public var scheme: String?

    private enum CodingKeys: String, CodingKey {
        case foreground
        case background
        case cursor
        case cursorText
        case palette
        case scheme
    }

    public init(
        foreground: String? = nil,
        background: String? = nil,
        cursor: String? = nil,
        cursorText: String? = nil,
        palette: [Int: String] = [:],
        scheme: String? = nil
    ) {
        self.foreground = K9TerminalHex.normalize(foreground)
        self.background = K9TerminalHex.normalize(background)
        self.cursor = K9TerminalHex.normalize(cursor)
        self.cursorText = K9TerminalHex.normalize(cursorText)
        self.palette = K9TerminalHex.palette(palette)
        self.scheme = scheme == "light" || scheme == "dark" ? scheme : nil
    }

    init(apc object: [String: Any]) {
        var palette: [Int: String] = [:]
        for entry in object["palette"] as? [Any] ?? [] {
            guard let text = entry as? String, let separator = text.firstIndex(of: "=") else { continue }
            let indexText = text[..<separator].trimmingCharacters(in: .whitespaces)
            guard let index = Int(indexText), (0 ... 255).contains(index),
                  let color = K9TerminalHex.normalize(String(text[text.index(after: separator)...]))
            else { continue }
            palette[index] = color
        }
        self.init(
            foreground: object["foreground"] as? String,
            background: object["background"] as? String,
            cursor: object["cursor"] as? String,
            cursorText: (object["cursorText"] as? String) ?? (object["cursor_text"] as? String),
            palette: palette,
            scheme: object["scheme"] as? String
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            foreground: try? container.decodeIfPresent(String.self, forKey: .foreground),
            background: try? container.decodeIfPresent(String.self, forKey: .background),
            cursor: try? container.decodeIfPresent(String.self, forKey: .cursor),
            cursorText: try? container.decodeIfPresent(String.self, forKey: .cursorText),
            palette: (try? container.decodeIfPresent([Int: String].self, forKey: .palette)) ?? [:],
            scheme: try? container.decodeIfPresent(String.self, forKey: .scheme)
        )
    }

    public var isBuiltIn: Bool {
        foreground == nil && background == nil && cursor == nil && cursorText == nil && palette.isEmpty
    }

    public func terminalConfiguration() -> TerminalConfiguration {
        TerminalConfiguration { builder in
            if let background {
                builder.withBackground(background)
            }
            if let foreground {
                builder.withForeground(foreground)
            }
            if let cursor {
                builder.withCursorColor(cursor)
                let resolvedCursorText = cursorText ?? K9TerminalHex.contrastingCursorText(for: cursor, background: background)
                builder.withCursorText(resolvedCursorText)
            } else if let cursorText {
                builder.withCursorText(cursorText)
            }
            for (index, color) in palette.sorted(by: { $0.key < $1.key }) {
                builder.withPalette(index, color: "#\(color)")
            }
        }
    }

    public var terminalTheme: TerminalTheme {
        let configuration = terminalConfiguration()
        return TerminalTheme(light: configuration, dark: configuration)
    }

    public func rexThemeArgs() -> [String: Any] {
        var args: [String: Any] = [:]
        if let foreground {
            args["foreground"] = "#\(foreground)"
        }
        if let background {
            args["background"] = "#\(background)"
        }
        if let cursor {
            args["cursor"] = "#\(cursor)"
        }
        if !palette.isEmpty {
            args["palette"] = K9TerminalHex.paletteArgs(palette)
        }
        if let scheme {
            args["scheme"] = scheme
        }
        return args
    }
}
