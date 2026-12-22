import Foundation

/// An RGBA color stored in SillyTavern's CSS format (`rgba(r, g, b, a)`).
public struct ThemeColor: Sendable, Equatable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = Self.clamp01(red)
        self.green = Self.clamp01(green)
        self.blue = Self.clamp01(blue)
        self.alpha = Self.clamp01(alpha)
    }

    /// Parses CSS `rgba(r, g, b, a)`, `rgb(r, g, b)`, or hex `#RGB`/`#RGBA`/`#RRGGBB`/`#RRGGBBAA`.
    public init?(cssString: String) {
        let trimmed = cssString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        if lower.hasPrefix("rgba(") || lower.hasPrefix("rgb("), lower.hasSuffix(")") {
            guard let open = lower.firstIndex(of: "("), let close = lower.lastIndex(of: ")") else {
                return nil
            }
            let body = lower[lower.index(after: open)..<close]
            let parts = body.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 || parts.count == 4,
                  let r = Double(parts[0]),
                  let g = Double(parts[1]),
                  let b = Double(parts[2]) else {
                return nil
            }
            let a: Double
            if parts.count == 4 {
                guard let parsedAlpha = Double(parts[3]) else { return nil }
                a = parsedAlpha
            } else {
                a = 1.0
            }
            self.init(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
            return
        }

        if lower.hasPrefix("#") {
            let hex = String(lower.dropFirst())
            switch hex.count {
            case 3, 4:
                let chars = Array(hex)
                guard let r = Self.hexByte("\(chars[0])\(chars[0])"),
                      let g = Self.hexByte("\(chars[1])\(chars[1])"),
                      let b = Self.hexByte("\(chars[2])\(chars[2])") else {
                    return nil
                }
                let a: UInt8
                if chars.count == 4 {
                    guard let parsed = Self.hexByte("\(chars[3])\(chars[3])") else { return nil }
                    a = parsed
                } else {
                    a = 255
                }
                self.init(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: Double(a) / 255.0)
                return
            case 6, 8:
                let chars = Array(hex)
                guard let r = Self.hexByte(String(chars[0...1])),
                      let g = Self.hexByte(String(chars[2...3])),
                      let b = Self.hexByte(String(chars[4...5])) else {
                    return nil
                }
                let a: UInt8
                if chars.count == 8 {
                    guard let parsed = Self.hexByte(String(chars[6...7])) else { return nil }
                    a = parsed
                } else {
                    a = 255
                }
                self.init(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: Double(a) / 255.0)
                return
            default:
                return nil
            }
        }

        return nil
    }

    /// Formats as SillyTavern's `rgba(r, g, b, a)`.
    public var cssRGBA: String {
        let r = Int((Self.clamp01(red) * 255.0).rounded())
        let g = Int((Self.clamp01(green) * 255.0).rounded())
        let b = Int((Self.clamp01(blue) * 255.0).rounded())
        let alphaHundredths = Int((Self.clamp01(alpha) * 100.0).rounded())
        let a: String
        if alphaHundredths >= 100 {
            a = "1"
        } else if alphaHundredths <= 0 {
            a = "0"
        } else {
            let tens = alphaHundredths / 10
            let ones = alphaHundredths % 10
            a = ones == 0 ? "0.\(tens)" : "0.\(tens)\(ones)"
        }
        return "rgba(\(r), \(g), \(b), \(a))"
    }

    /// Approximate sRGB relative luminance in `0...1`.
    public var relativeLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    private static func hexByte(_ pair: String) -> UInt8? {
        UInt8(pair, radix: 16)
    }
}

/// Visual theme settings stored in `settings["power_user"]` and `themes/*.json`.
public struct ThemeSettings: Sendable, Equatable {
    public static let defaultMainTextColor = ThemeColor(red: 220.0 / 255.0, green: 220.0 / 255.0, blue: 210.0 / 255.0, alpha: 1)
    public static let defaultItalicsTextColor = ThemeColor(red: 145.0 / 255.0, green: 145.0 / 255.0, blue: 145.0 / 255.0, alpha: 1)
    public static let defaultQuoteTextColor = ThemeColor(red: 225.0 / 255.0, green: 138.0 / 255.0, blue: 36.0 / 255.0, alpha: 1)
    public static let defaultBlurStrength: Double = 10
    public static let defaultShadowWidth: Double = 2
    public static let defaultFontScale: Double = 1.0
    public static let defaultChatDisplay: Int = 0
    public static let defaultWaifuMode: Bool = false

    /// Core visual keys requested and edited natively.
    public static let visualKeys: [String] = [
        "main_text_color",
        "italics_text_color",
        "quote_text_color",
        "blur_strength",
        "shadow_width",
        "font_scale",
        "chat_display",
        "waifuMode",
    ]

    /// All keys exported and applied by SillyTavern's `Themes/*.json` (`getThemeObject`).
    public static let themeKeys: [String] = [
        "blur_strength",
        "main_text_color",
        "italics_text_color",
        "underline_text_color",
        "quote_text_color",
        "blur_tint_color",
        "chat_tint_color",
        "user_mes_blur_tint_color",
        "bot_mes_blur_tint_color",
        "shadow_color",
        "shadow_width",
        "border_color",
        "font_scale",
        "fast_ui_mode",
        "waifuMode",
        "avatar_style",
        "chat_display",
        "toastr_position",
        "noShadows",
        "chat_width",
        "timer_enabled",
        "timestamps_enabled",
        "timestamp_model_icon",
        "mesIDDisplay_enabled",
        "hideChatAvatars_enabled",
        "message_token_count_enabled",
        "expand_message_actions",
        "enableZenSliders",
        "enableLabMode",
        "hotswap_enabled",
        "custom_css",
        "bogus_folders",
        "zoomed_avatar_magnification",
        "reduced_motion",
        "compact_input_area",
        "show_swipe_num_all_messages",
        "click_to_edit",
        "media_display",
    ]

    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    public init(powerUser: JSONObject) {
        self.settings = ["power_user": .object(powerUser)]
    }

    public var powerUser: JSONObject {
        get { settings["power_user"]?.objectValue ?? JSONObject() }
        set { settings["power_user"] = .object(newValue) }
    }

    public var themeName: String {
        get {
            powerUser["theme"]?.stringValue ?? settings["theme"]?.stringValue ?? ""
        }
        set {
            var power = powerUser
            power["theme"] = .string(newValue)
            powerUser = power
            if settings["theme"] != nil {
                settings["theme"] = .string(newValue)
            }
        }
    }

    public var mainTextColor: ThemeColor {
        get { colorValue(for: "main_text_color") ?? Self.defaultMainTextColor }
        set { setPowerValue(.string(newValue.cssRGBA), for: "main_text_color") }
    }

    public var italicsTextColor: ThemeColor {
        get { colorValue(for: "italics_text_color") ?? Self.defaultItalicsTextColor }
        set { setPowerValue(.string(newValue.cssRGBA), for: "italics_text_color") }
    }

    public var quoteTextColor: ThemeColor {
        get { colorValue(for: "quote_text_color") ?? Self.defaultQuoteTextColor }
        set { setPowerValue(.string(newValue.cssRGBA), for: "quote_text_color") }
    }

    public var underlineTextColor: ThemeColor? {
        get { colorValue(for: "underline_text_color") }
        set { setPowerValue(newValue.map { .string($0.cssRGBA) }, for: "underline_text_color") }
    }

    public var blurTintColor: ThemeColor? {
        get { colorValue(for: "blur_tint_color") }
        set { setPowerValue(newValue.map { .string($0.cssRGBA) }, for: "blur_tint_color") }
    }

    public var chatTintColor: ThemeColor? {
        get { colorValue(for: "chat_tint_color") }
        set { setPowerValue(newValue.map { .string($0.cssRGBA) }, for: "chat_tint_color") }
    }

    public var blurStrength: Double {
        get {
            let value = powerUser["blur_strength"].jsNumber
            return value.isFinite ? max(0, value) : Self.defaultBlurStrength
        }
        set {
            setPowerValue(.number(max(0, newValue.finiteOr(Self.defaultBlurStrength))), for: "blur_strength")
        }
    }

    public var shadowWidth: Double {
        get {
            let value = powerUser["shadow_width"].jsNumber
            return value.isFinite ? max(0, value) : Self.defaultShadowWidth
        }
        set {
            setPowerValue(.number(max(0, newValue.finiteOr(Self.defaultShadowWidth))), for: "shadow_width")
        }
    }

    public var fontScale: Double {
        get {
            let value = powerUser["font_scale"].jsNumber
            return value.isFinite && value > 0 ? value : Self.defaultFontScale
        }
        set {
            let valid = newValue.isFinite && newValue > 0 ? newValue : Self.defaultFontScale
            setPowerValue(.number(valid), for: "font_scale")
        }
    }

    public var chatDisplay: Int {
        get {
            guard let value = powerUser["chat_display"], !value.isNull else {
                return Self.defaultChatDisplay
            }
            let numeric = value.jsNumber
            return numeric.isFinite ? numeric.boundedInt ?? Self.defaultChatDisplay : Self.defaultChatDisplay
        }
        set {
            setPowerValue(.number(Double(newValue)), for: "chat_display")
        }
    }

    public var waifuMode: Bool {
        get {
            guard let value = powerUser["waifuMode"], !value.isNull else {
                return Self.defaultWaifuMode
            }
            return value.isTruthy
        }
        set {
            setPowerValue(.bool(newValue), for: "waifuMode")
        }
    }

    /// Applies a `Themes/*.json` object into `power_user` and updates the active theme name.
    public mutating func apply(theme: JSONObject, named name: String? = nil) {
        var power = powerUser
        Self.apply(theme: theme, named: name, to: &power)
        powerUser = power
        if settings["theme"] != nil, let resolved = power["theme"] {
            settings["theme"] = resolved
        }
    }

    /// Applies a theme `JSONObject` into `power_user` without clobbering unrelated keys.
    public static func apply(theme: JSONObject, named name: String? = nil, to powerUser: inout JSONObject) {
        for key in themeKeys {
            if let value = theme[key] {
                powerUser[key] = value
            }
        }
        let resolvedName = name ?? theme["name"]?.stringValue
        if let resolvedName, !resolvedName.isEmpty {
            powerUser["theme"] = .string(resolvedName)
        }
    }

    /// Extracts a `Themes/*.json` object from this `ThemeSettings` state.
    public func extractTheme(named name: String? = nil) -> JSONObject {
        Self.extractTheme(from: powerUser, named: name ?? (themeName.isEmpty ? nil : themeName))
    }

    /// Extracts a SillyTavern-compatible theme `JSONObject` from `power_user`.
    public static func extractTheme(from powerUser: JSONObject, named name: String? = nil) -> JSONObject {
        let reader = ThemeSettings(powerUser: powerUser)
        var theme = JSONObject()
        let resolvedName = name ?? powerUser["theme"]?.stringValue ?? ""
        theme["name"] = .string(resolvedName)

        for key in themeKeys {
            if let value = powerUser[key] {
                theme[key] = value
            }
        }

        // Ensure core visual keys are always present with SillyTavern defaults.
        if theme["blur_strength"] == nil { theme["blur_strength"] = .number(reader.blurStrength) }
        if theme["main_text_color"] == nil { theme["main_text_color"] = .string(reader.mainTextColor.cssRGBA) }
        if theme["italics_text_color"] == nil { theme["italics_text_color"] = .string(reader.italicsTextColor.cssRGBA) }
        if theme["quote_text_color"] == nil { theme["quote_text_color"] = .string(reader.quoteTextColor.cssRGBA) }
        if theme["shadow_width"] == nil { theme["shadow_width"] = .number(reader.shadowWidth) }
        if theme["font_scale"] == nil { theme["font_scale"] = .number(reader.fontScale) }
        if theme["waifuMode"] == nil { theme["waifuMode"] = .bool(reader.waifuMode) }
        if theme["chat_display"] == nil { theme["chat_display"] = .number(Double(reader.chatDisplay)) }

        return theme
    }

    private func colorValue(for key: String) -> ThemeColor? {
        guard let raw = powerUser[key]?.stringValue else { return nil }
        return ThemeColor(cssString: raw)
    }

    private mutating func setPowerValue(_ value: JSONValue?, for key: String) {
        var power = powerUser
        power[key] = value
        powerUser = power
    }
}

/// How the background image fills the chat canvas (`background.fitting`).
public enum BackgroundFitting: String, Sendable, CaseIterable {
    case classic
    case cover
    case contain
    case stretch
    case center
}

/// Global (`settings["background"]` / `settings["bg"]`) and per-chat
/// (`chat_metadata["custom_background"]`) background settings.
public struct BackgroundSettings: Sendable, Equatable {
    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    /// Global background file name in `backgrounds/`, or `nil` when unset.
    public var globalBackground: String? {
        get {
            if let bg = settings["background"] {
                switch bg {
                case .object(let object):
                    if let name = Self.fileName(from: object["name"]?.stringValue) {
                        return name
                    }
                    if let url = Self.fileName(from: object["url"]?.stringValue) {
                        return url
                    }
                case .string(let value):
                    if let name = Self.fileName(from: value) {
                        return name
                    }
                default:
                    break
                }
            }
            if let legacy = settings["bg"]?["image"]?.stringValue {
                return Self.fileName(from: legacy)
            }
            if let legacyDirect = settings["bg"]?.stringValue {
                return Self.fileName(from: legacyDirect)
            }
            return nil
        }
        set {
            if let name = newValue.flatMap(Self.fileName(from:)), !name.isEmpty {
                var object = settings["background"]?.objectValue ?? JSONObject()
                object["name"] = .string(name)
                object["url"] = .string(Self.cssURL(for: name))
                if object["fitting"] == nil {
                    object["fitting"] = .string(BackgroundFitting.classic.rawValue)
                }
                settings["background"] = .object(object)
                if var legacy = settings["bg"]?.objectValue {
                    legacy["image"] = .string(name)
                    settings["bg"] = .object(legacy)
                }
            } else {
                if var object = settings["background"]?.objectValue {
                    object["name"] = nil
                    object["url"] = nil
                    settings["background"] = object.isEmpty ? nil : .object(object)
                } else {
                    settings["background"] = nil
                }
                if var legacy = settings["bg"]?.objectValue {
                    legacy["image"] = nil
                    settings["bg"] = legacy.isEmpty ? nil : .object(legacy)
                } else if settings["bg"]?.stringValue != nil {
                    settings["bg"] = nil
                }
            }
        }
    }

    public var fitting: BackgroundFitting {
        get {
            let raw = settings["background"]?["fitting"]?.stringValue ?? ""
            return BackgroundFitting(rawValue: raw) ?? .classic
        }
        set {
            var object = settings["background"]?.objectValue ?? JSONObject()
            object["fitting"] = .string(newValue.rawValue)
            settings["background"] = .object(object)
        }
    }

    /// `generateUrlParameter(bg, false)` in `public/scripts/backgrounds.js`.
    public static func cssURL(for fileName: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: safe) ?? fileName
        return "url(\"backgrounds/\(encoded)\")"
    }

    /// Extracts a sanitized filename from a bare filename, `backgrounds/...` path, or CSS `url(...)`.
    public static func fileName(from reference: String?) -> String? {
        guard var value = reference?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.lowercased().hasPrefix("url("), value.hasSuffix(")") {
            value = String(value.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
        }
        value = value.removingPercentEncoding ?? value
        if value.hasPrefix("/") {
            value.removeFirst()
        }
        if value.hasPrefix("backgrounds/") {
            value = String(value.dropFirst("backgrounds/".count))
        }
        let sanitized = STFormat.sanitizeFileName(value)
        guard !sanitized.isEmpty, !value.contains("/"), !value.contains("\\") else {
            let parts = value.split(whereSeparator: { $0 == "/" || $0 == "\\" })
            if parts.contains("..") { return nil }
            let last = parts.last.map(String.init) ?? ""
            let safeLast = STFormat.sanitizeFileName(last)
            return safeLast.isEmpty ? nil : safeLast
        }
        return sanitized
    }

    /// Reads `chat_metadata["custom_background"]`.
    public static func chatBackground(in metadata: JSONObject) -> String? {
        fileName(from: metadata["custom_background"]?.stringValue)
    }

    /// Writes or clears `chat_metadata["custom_background"]`.
    public static func setChatBackground(_ fileName: String?, metadata: inout JSONObject) {
        if let resolved = fileName.flatMap(Self.fileName(from:)), !resolved.isEmpty {
            metadata["custom_background"] = .string(cssURL(for: resolved))
        } else {
            metadata["custom_background"] = nil
        }
    }

    /// Locked per-chat background when set; otherwise the global background.
    public func effectiveBackground(chatMetadata: JSONObject?) -> String? {
        if let chatMetadata, let locked = Self.chatBackground(in: chatMetadata) {
            return locked
        }
        return globalBackground
    }
}

// MARK: - DataStore: Backgrounds, Character Export & Duplicate, Persona Avatar Duplicate

extension DataStore {
    /// Saves background image bytes into `backgrounds/` and returns the sanitized file name.
    @discardableResult
    public func saveBackground(_ data: Data, named: String) throws -> String {
        guard !named.contains("/"), !named.contains("\\") else {
            throw DataStoreError.invalidName(named)
        }
        let sanitized = STFormat.sanitizeFileName(named)
        guard !sanitized.isEmpty else {
            throw DataStoreError.invalidName(named)
        }
        guard !data.isEmpty else {
            throw DataStoreError.invalidFile(sanitized)
        }
        let url = directories.backgrounds.appendingPathComponent(sanitized)
        try write(data, to: url)
        return sanitized
    }

    /// Deletes a background file from `backgrounds/`.
    public func deleteBackground(named: String) throws {
        guard !named.isEmpty, named == STFormat.sanitizeFileName(named) else {
            throw DataStoreError.invalidName(named)
        }
        let url = directories.backgrounds.appendingPathComponent(named)
        guard fileExists(url) else {
            throw DataStoreError.notFound(named)
        }
        try FileManager.default.removeItem(at: url)
    }

    /// Returns the file URL for a background in `backgrounds/` if it exists and is valid.
    public func backgroundURL(named: String) -> URL? {
        guard !named.isEmpty, named == STFormat.sanitizeFileName(named) else {
            return nil
        }
        let url = directories.backgrounds.appendingPathComponent(named)
        return fileExists(url) ? url : nil
    }

    /// Exports a character PNG with private fields cleared in both `chara` and `ccv3` chunks
    /// (`/api/characters/export` with `format: "png"`).
    public func exportCharacterPNG(avatar: String) throws -> Data {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else {
            throw DataStoreError.invalidName(avatar)
        }
        let url = directories.characters.appendingPathComponent(avatar)
        guard fileExists(url) else {
            throw DataStoreError.notFound(avatar)
        }
        let pngData = try Data(contentsOf: url)
        let rawJSON = try CharacterCardPNG.read(pngData)
        guard case .object(let parsed) = try JSON.parse(rawJSON) else {
            throw DataStoreError.invalidFile(avatar)
        }
        let cleaned = CharacterCardFormat.removingPrivateFields(parsed)
        return try CharacterCardPNG.write(pngData, cardJSON: JSON.stringify(.object(cleaned)))
    }

    /// Exports a normalized V2/V3 character card JSON with 4-space indentation and private fields cleared
    /// (`/api/characters/export` with `format: "json"`).
    public func exportCharacterJSON(avatar: String) throws -> Data {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else {
            throw DataStoreError.invalidName(avatar)
        }
        let url = directories.characters.appendingPathComponent(avatar)
        guard fileExists(url) else {
            throw DataStoreError.notFound(avatar)
        }
        let rawJSON = try CharacterCardPNG.read(fileAt: url)
        guard case .object(let parsed) = try JSON.parse(rawJSON) else {
            throw DataStoreError.invalidFile(avatar)
        }
        var normalized = CharacterCardFormat.normalize(parsed, humanizedNow: humanizedNow)
        normalized = CharacterCardFormat.removingPrivateFields(normalized)
        return JSON.stringifyData(.object(normalized), indent: 4)
    }

    /// Duplicates a character card and PNG using SillyTavern's `_1`, `_2`, ... conflict suffix
    /// (`/api/characters/duplicate`) and initializes a fresh chat without copying prior history.
    public func duplicateCharacter(avatar: String) throws -> TavernCharacter {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else {
            throw DataStoreError.invalidName(avatar)
        }
        let sourceURL = directories.characters.appendingPathComponent(avatar)
        guard fileExists(sourceURL) else {
            throw DataStoreError.notFound(avatar)
        }

        let sourceData = try Data(contentsOf: sourceURL)
        let rawJSON = try CharacterCardPNG.read(sourceData)
        guard case .object(var card) = try JSON.parse(rawJSON) else {
            throw DataStoreError.invalidFile(avatar)
        }

        let newAvatar = uniqueDuplicateAvatarName(for: avatar)
        let normalized = CharacterCardFormat.normalize(card, humanizedNow: humanizedNow)
        let displayName = normalized["name"]?.stringValue ?? ""
        let stem = URL(fileURLWithPath: newAvatar).deletingPathExtension().lastPathComponent
        let rawChatName = ChatFactory.newChatName(
            characterName: displayName.isEmpty ? stem : displayName,
            now: now(),
            timeZone: timeZone
        )
        let freshChatName = STFormat.sanitizeFileName(rawChatName)
        card["chat"] = .string(freshChatName)

        try writeCard(JSON.stringify(.object(card)), avatar: newAvatar, image: sourceData)
        let duplicated = try loadCharacter(avatar: newAvatar)

        let chatFolder = directories.chats.appendingPathComponent(duplicated.chatFolderName, isDirectory: true)
        if !fileExists(chatFolder) {
            try FileManager.default.createDirectory(at: chatFolder, withIntermediateDirectories: true)
        }
        let freshChat = ChatFactory.newChat(for: duplicated, now: now())
        try saveChat(freshChat, avatar: newAvatar, chat: freshChatName, force: true)
        return try loadCharacter(avatar: newAvatar)
    }

    /// Copies a persona avatar PNG in `User Avatars/` to a new avatar name.
    public func duplicatePersonaAvatar(from avatar: String, to newAvatar: String) throws {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else {
            throw DataStoreError.invalidName(avatar)
        }
        guard !newAvatar.isEmpty, newAvatar == STFormat.sanitizeFileName(newAvatar) else {
            throw DataStoreError.invalidName(newAvatar)
        }
        let sourceURL = directories.avatars.appendingPathComponent(avatar)
        guard fileExists(sourceURL) else {
            throw DataStoreError.notFound(avatar)
        }
        let data = try Data(contentsOf: sourceURL)
        try savePersonaAvatar(data, named: newAvatar, overwrite: false)
    }

    private func uniqueDuplicateAvatarName(for avatar: String) -> String {
        let url = URL(fileURLWithPath: avatar)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        let parts = stem.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        let baseName: String
        var suffix: Int
        if parts.count > 1, let last = parts.last, !last.isEmpty, let number = Int(last) {
            suffix = number + 1
            baseName = parts.dropLast().joined(separator: "_")
        } else {
            suffix = 1
            baseName = stem
        }
        while suffix < 100_000 {
            let candidate = "\(baseName)_\(suffix).\(ext)"
            if !fileExists(directories.characters.appendingPathComponent(candidate)) {
                return candidate
            }
            suffix += 1
        }
        return "\(baseName)_\(UUID().uuidString).\(ext)"
    }
}

// MARK: - Tags

/// A character tag stored in `settings["tags"]`.
public struct TavernTag: Sendable, Equatable, Identifiable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        color: String? = nil,
        color2: String? = nil,
        sortOrder: Int? = nil
    ) {
        var object: JSONObject = [
            "id": .string(id),
            "name": .string(name),
            "color": .string(color ?? ""),
        ]
        if let color2 {
            object["color2"] = .string(color2)
        }
        if let sortOrder {
            object["sort_order"] = .number(Double(sortOrder))
        }
        self.raw = object
    }

    public var id: String {
        get { raw["id"]?.jsString ?? "" }
        set { raw["id"] = .string(newValue) }
    }

    public var name: String {
        get { raw["name"]?.stringValue ?? "" }
        set { raw["name"] = .string(newValue) }
    }

    public var color: String? {
        get {
            guard let text = raw["color"]?.stringValue, !text.isEmpty else { return nil }
            return text
        }
        set {
            raw["color"] = newValue.map(JSONValue.string) ?? .string("")
        }
    }

    public var color2: String? {
        get {
            guard let text = raw["color2"]?.stringValue, !text.isEmpty else { return nil }
            return text
        }
        set {
            raw["color2"] = newValue.map(JSONValue.string)
        }
    }

    public var sortOrder: Int? {
        get { raw["sort_order"]?.intValue }
        set { raw["sort_order"] = newValue.map { .number(Double($0)) } }
    }
}

/// Manages `settings["tags"]` and `settings["tag_map"]` matching `public/scripts/tags.js`.
public struct TagLibrary: Sendable, Equatable {
    public static let importExcludedTagNames: Set<String> = ["ROOT", "TAVERN"]
    private static let maxCardImportTags = 50

    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    public var tags: [TavernTag] {
        get {
            (settings["tags"]?.arrayValue ?? []).compactMap { value in
                guard let object = value.objectValue else { return nil }
                let tag = TavernTag(raw: object)
                return tag.id.isEmpty ? nil : tag
            }
        }
        set {
            settings["tags"] = .array(newValue.map { .object($0.raw) })
        }
    }

    public var tagMap: [String: [String]] {
        get {
            var result: [String: [String]] = [:]
            guard let object = settings["tag_map"]?.objectValue else { return result }
            for (avatar, value) in object.entries {
                guard let ids = value.arrayValue else { continue }
                result[avatar] = ids.map(\.jsString).filter { !$0.isEmpty }
            }
            return result
        }
        set {
            var object = JSONObject()
            for (avatar, ids) in newValue {
                object[avatar] = .array(ids.map(JSONValue.string))
            }
            settings["tag_map"] = .object(object)
        }
    }

    public func tag(id: String) -> TavernTag? {
        tags.first { $0.id == id }
    }

    public func tag(named name: String) -> TavernTag? {
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        return tags.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    public func tagIDs(for avatar: String) -> [String] {
        settings["tag_map"]?[avatar]?.arrayValue?.map(\.jsString).filter { !$0.isEmpty } ?? []
    }

    public func tags(for avatar: String) -> [TavernTag] {
        // A settings.json can hold two tags with one id; keep the first instead of trapping.
        let byID = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Self.sorted(tagIDs(for: avatar).compactMap { byID[$0] })
    }

    public func tagNames(for avatar: String) -> [String] {
        tags(for: avatar).map(\.name)
    }

    public func hasTag(_ tagID: String, on avatar: String) -> Bool {
        tagIDs(for: avatar).contains(tagID)
    }

    public func characterCount(for tagID: String, characters: [TavernCharacter]? = nil) -> Int {
        let map = tagMap
        if let characters {
            return characters.reduce(0) { count, character in
                count + ((map[character.avatar]?.contains(tagID) ?? false) ? 1 : 0)
            }
        }
        return map.values.reduce(0) { count, ids in
            count + (ids.contains(tagID) ? 1 : 0)
        }
    }

    public func allTagsSorted() -> [TavernTag] {
        Self.sorted(tags)
    }

    /// Tags assigned to at least one of `characters`, sorted for filter controls.
    public func filterTags(for characters: [TavernCharacter]) -> [TavernTag] {
        let activeAvatars = Set(characters.map(\.avatar))
        let map = tagMap
        var usedIDs = Set<String>()
        for (avatar, ids) in map where activeAvatars.contains(avatar) {
            usedIDs.formUnion(ids)
        }
        return Self.sorted(tags.filter { usedIDs.contains($0.id) })
    }

    /// Filters characters using SillyTavern's `AND` semantics for selected tags and `OR` for excluded tags.
    public func filterCharacters(
        _ characters: [TavernCharacter],
        matchingTagIDs selectedTagIDs: Set<String>,
        excludedTagIDs: Set<String> = [],
        favoritesOnly: Bool = false
    ) -> [TavernCharacter] {
        let map = tagMap
        return characters.filter { character in
            if favoritesOnly, !character.isFavorite {
                return false
            }
            let assigned = Set(map[character.avatar] ?? [])
            if !excludedTagIDs.isEmpty, !assigned.isDisjoint(with: excludedTagIDs) {
                return false
            }
            if !selectedTagIDs.isEmpty, !selectedTagIDs.isSubset(of: assigned) {
                return false
            }
            return true
        }
    }

    @discardableResult
    public mutating func createTag(named name: String, color: String? = nil) -> TavernTag? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = tag(named: trimmed) {
            return existing
        }
        var current = tags
        let nextOrder = (current.compactMap(\.sortOrder).max() ?? 0) + 1
        var created = TavernTag(
            id: UUID().uuidString,
            name: trimmed,
            color: color ?? "",
            color2: "",
            sortOrder: nextOrder
        )
        created.raw["folder_type"] = "NONE"
        created.raw["filter_state"] = "UNDEFINED"
        created.raw["is_hidden_on_character_card"] = false
        created.raw["create_date"] = .number(Double(STFormat.milliseconds(of: Date())))
        current.append(created)
        tags = current
        return created
    }

    @discardableResult
    public mutating func renameTag(id: String, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var current = tags
        guard let index = current.firstIndex(where: { $0.id == id }) else { return false }
        current[index].name = trimmed
        tags = current
        return true
    }

    public mutating func setTagColor(id: String, color: String?) {
        var current = tags
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        current[index].color = color
        tags = current
    }

    public mutating func deleteTag(id: String, mergeInto mergeID: String? = nil) {
        var current = tags
        current.removeAll { $0.id == id }
        tags = current

        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        let canMerge = mergeID != nil && mergeID != id && current.contains { $0.id == mergeID }
        for key in mapObject.keys {
            var ids = mapObject[key]?.arrayValue?.map(\.jsString) ?? []
            if ids.contains(id) {
                ids.removeAll { $0 == id }
                if canMerge, let mergeID, !ids.contains(mergeID) {
                    ids.append(mergeID)
                }
                mapObject[key] = .array(ids.map(JSONValue.string))
            }
        }
        settings["tag_map"] = .object(mapObject)
    }

    /// Toggles assignment of `tagID` for `avatar`. Returns `true` if now assigned.
    @discardableResult
    public mutating func toggleTag(_ tagID: String, for avatar: String) -> Bool {
        guard tags.contains(where: { $0.id == tagID }) else { return false }
        let assigned = !hasTag(tagID, on: avatar)
        setTag(tagID, assigned: assigned, for: avatar)
        return assigned
    }

    public mutating func setTag(_ tagID: String, assigned: Bool, for avatar: String) {
        guard !avatar.isEmpty else { return }
        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        var ids = mapObject[avatar]?.arrayValue?.map(\.jsString).filter { !$0.isEmpty } ?? []
        if assigned {
            guard tags.contains(where: { $0.id == tagID }) else { return }
            if !ids.contains(tagID) {
                ids.append(tagID)
            }
        } else {
            ids.removeAll { $0 == tagID }
        }
        mapObject[avatar] = .array(ids.map(JSONValue.string))
        settings["tag_map"] = .object(mapObject)
    }

    public mutating func copyTags(from oldAvatar: String, to newAvatar: String) {
        guard !oldAvatar.isEmpty, !newAvatar.isEmpty else { return }
        let source = tagIDs(for: oldAvatar)
        var combined = tagIDs(for: newAvatar)
        for id in source where !combined.contains(id) {
            combined.append(id)
        }
        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        mapObject[newAvatar] = .array(combined.map(JSONValue.string))
        settings["tag_map"] = .object(mapObject)
    }

    public mutating func removeAvatar(_ avatar: String) {
        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        mapObject.removeValue(forKey: avatar)
        settings["tag_map"] = .object(mapObject)
    }

    /// Syncs a character card's `tags` / `data.tags` names with `settings["tags"]` and `settings["tag_map"]`.
    @discardableResult
    public mutating func syncCardTags(
        for character: TavernCharacter,
        createMissing: Bool = true,
        replaceExisting: Bool = false
    ) -> [TavernTag] {
        let cardTags = !character.tags.isEmpty
            ? character.tags
            : (character.card.value(atPath: "data.tags")?.arrayValue?.map(\.jsString) ?? [])
        let cleanedNames = cardTags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !Self.importExcludedTagNames.contains($0) }
            .prefix(Self.maxCardImportTags)

        var resolvedIDs: [String] = replaceExisting ? [] : tagIDs(for: character.avatar)
        var resolvedTags: [TavernTag] = []

        for name in cleanedNames {
            let resolved: TavernTag?
            if let existing = tag(named: name) {
                resolved = existing
            } else if createMissing {
                resolved = createTag(named: name)
            } else {
                resolved = nil
            }
            if let resolved {
                resolvedTags.append(resolved)
                if !resolvedIDs.contains(resolved.id) {
                    resolvedIDs.append(resolved.id)
                }
            }
        }

        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        mapObject[character.avatar] = .array(resolvedIDs.map(JSONValue.string))
        settings["tag_map"] = .object(mapObject)
        return resolvedTags
    }

    public mutating func syncAllCharacters(_ characters: [TavernCharacter], createMissing: Bool = true) {
        for character in characters {
            _ = syncCardTags(for: character, createMissing: createMissing, replaceExisting: false)
        }
    }

    public mutating func pruneUnused(validAvatars: Set<String>) {
        var mapObject = settings["tag_map"]?.objectValue ?? JSONObject()
        for key in mapObject.keys where !validAvatars.contains(key) {
            mapObject.removeValue(forKey: key)
        }
        settings["tag_map"] = .object(mapObject)

        let usedIDs = Set(mapObject.values.flatMap { $0.arrayValue?.map(\.jsString) ?? [] })
        tags = tags.filter { usedIDs.contains($0.id) }
    }

    private static func sorted(_ list: [TavernTag]) -> [TavernTag] {
        list.sorted { lhs, rhs in
            switch (lhs.sortOrder, rhs.sortOrder) {
            case let (l?, r?) where l != r:
                return l < r
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}

// MARK: - PersonaLibrary Duplicate, Export & Import

public struct PersonaImportResult: Sendable, Equatable {
    public var importedAvatars: [String]
    public var skippedAvatars: [String]
    public var warnings: [String]

    public init(importedAvatars: [String] = [], skippedAvatars: [String] = [], warnings: [String] = []) {
        self.importedAvatars = importedAvatars
        self.skippedAvatars = skippedAvatars
        self.warnings = warnings
    }
}

extension PersonaLibrary {
    /// Generates a unique PNG filename for duplicating or importing a persona.
    public static func uniqueAvatarName(for name: String, existing: [String]) -> String {
        let taken = Set(existing)
        let cleaned = name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let safeBase = STFormat.sanitizeFileName(String(String.UnicodeScalarView(cleaned)))
        let stem = safeBase.isEmpty ? "persona" : safeBase
        let timestamp = STFormat.milliseconds(of: Date())
        let primary = "\(timestamp)-\(stem).png"
        if !taken.contains(primary) {
            return primary
        }
        for index in 1..<10_000 {
            let candidate = "\(timestamp)-\(stem)_\(index).png"
            if !taken.contains(candidate) {
                return candidate
            }
        }
        return "\(UUID().uuidString).png"
    }

    /// Duplicates a persona inside `power_user.personas` and `power_user.persona_descriptions`
    /// without overwriting an existing `newAvatar` (`duplicatePersona` in `public/scripts/personas.js`).
    @discardableResult
    public mutating func duplicate(avatar: String, newAvatar: String) -> Persona? {
        guard !newAvatar.isEmpty,
              newAvatar == STFormat.sanitizeFileName(newAvatar),
              newAvatar != avatar else {
            return nil
        }
        var power = powerUser
        let names = power["personas"]?.objectValue ?? JSONObject()
        guard let personaName = names[avatar]?.stringValue, !personaName.isEmpty, names[newAvatar] == nil else {
            return nil
        }
        let descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        let source = descriptions[avatar]?.objectValue ?? JSONObject()

        var duplicatedDescriptor = Persona.emptyDescriptor
        duplicatedDescriptor["description"] = source["description"] ?? .string("")
        duplicatedDescriptor["position"] = source["position"] ?? .number(0)
        duplicatedDescriptor["depth"] = source["depth"] ?? .number(2)
        duplicatedDescriptor["role"] = source["role"] ?? .number(0)
        duplicatedDescriptor["lorebook"] = source["lorebook"] ?? .string("")
        duplicatedDescriptor["title"] = source["title"] ?? .string("")

        let duplicated = Persona(avatar: newAvatar, name: personaName, descriptor: duplicatedDescriptor)
        upsert(duplicated)
        return duplicated
    }

    /// Exports `personas`, `persona_descriptions`, and `default_persona` (`onBackupPersonas`).
    public func exportBundle() -> JSONObject {
        var bundle = JSONObject()
        bundle["personas"] = .object(powerUser["personas"]?.objectValue ?? JSONObject())
        bundle["persona_descriptions"] = .object(powerUser["persona_descriptions"]?.objectValue ?? JSONObject())
        if let defaultAvatar {
            bundle["default_persona"] = .string(defaultAvatar)
        }
        return bundle
    }

    public func exportBundleData(indent: Int = 2) -> Data {
        JSON.stringifyData(.object(exportBundle()), indent: indent)
    }

    /// Imports a personas backup bundle, merging without overwriting existing entries
    /// (`onPersonasRestoreInput` in `public/scripts/personas.js`).
    @discardableResult
    public mutating func importBundle(_ bundle: JSONObject) throws -> PersonaImportResult {
        guard let importedPersonas = bundle["personas"]?.objectValue,
              let importedDescriptions = bundle["persona_descriptions"]?.objectValue else {
            throw DataStoreError.invalidFile("personas.json")
        }

        var power = powerUser
        var names = power["personas"]?.objectValue ?? JSONObject()
        var descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        var result = PersonaImportResult()

        for (key, value) in importedPersonas.entries {
            guard !key.isEmpty, key == STFormat.sanitizeFileName(key) else {
                result.warnings.append("Invalid persona avatar '\(key)', skipping")
                continue
            }
            if names[key] != nil {
                result.skippedAvatars.append(key)
                result.warnings.append("Persona '\(key)' already exists, skipping")
                continue
            }
            names[key] = .string(value.jsString)
            result.importedAvatars.append(key)
        }

        for (key, value) in importedDescriptions.entries {
            if descriptions[key] != nil {
                result.warnings.append("Persona description for '\(key)' already exists, skipping")
                continue
            }
            guard names[key] != nil else {
                result.warnings.append("Persona for '\(key)' does not exist, skipping")
                continue
            }
            if case .object(let descriptor) = value {
                descriptions[key] = .object(descriptor)
            }
        }

        if let defaultName = bundle["default_persona"]?.stringValue, !defaultName.isEmpty {
            if names[defaultName] != nil {
                power["default_persona"] = .string(defaultName)
            } else {
                result.warnings.append("Default persona '\(defaultName)' does not exist, skipping")
            }
        }

        power["personas"] = .object(names)
        power["persona_descriptions"] = .object(descriptions)
        settings["power_user"] = .object(power)
        return result
    }

    @discardableResult
    public mutating func importBundleData(_ data: Data) throws -> PersonaImportResult {
        guard case .object(let bundle) = try JSON.parse(data) else {
            throw DataStoreError.invalidFile("personas.json")
        }
        return try importBundle(bundle)
    }
}
