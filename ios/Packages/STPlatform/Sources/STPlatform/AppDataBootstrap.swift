import Foundation
import STCore

/// Sets up the data folder on launch.
///
/// The app's Documents folder is the SillyTavern user folder (`data/default-user/`),
/// visible in the Files app. On first launch it gets SillyTavern's default content
/// (Seraphina, backgrounds, themes, the default preset) from the bundle, and the
/// port's roleplay presets, which a new folder starts with.
public enum AppDataBootstrap {
    /// Active on a new data folder instead of SillyTavern's generic "Default".
    public static let starterPreset = "Rol DeepSeek"

    public static var documentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Creates missing folders and copies default content not seen before.
    public static func prepare() throws -> DataStore {
        let store = DataStore(root: documentsFolder)
        try store.directories.createMissing()
        var added: [String] = []
        if let content = Bundle.main.url(forResource: "content", withExtension: nil) {
            added = try ContentSeeder(contentRoot: content, directories: store.directories).seed()
        }
        // Folders from earlier versions get the presets too, without switching to them.
        if let content = Bundle.main.url(forResource: "PortContent", withExtension: nil) {
            try ContentSeeder(contentRoot: content, directories: store.directories).seed()
        }
        if added.contains("settings.json") {
            try? PresetLibrary.selectPreset(named: starterPreset, in: store)
        }
        return store
    }

    /// The image used for characters created or imported without one (`public/img/ai4.png`).
    public static func defaultAvatarPNG() -> Data? {
        guard let url = Bundle.main.url(forResource: "ai4", withExtension: "png") else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    public static func defaultPersonaPNG() -> Data? {
        guard let content = Bundle.main.url(forResource: "content", withExtension: nil) else { return nil }
        return try? Data(contentsOf: content.appendingPathComponent("user-default.png"))
    }
}
