import Foundation
import STCore

/// Sets up the data folder on launch.
///
/// The app's Documents folder is the SillyTavern user folder (`data/default-user/`),
/// visible in the Files app. On first launch it gets SillyTavern's default content
/// (Seraphina, backgrounds, themes, the default preset) from the bundle.
public enum AppDataBootstrap {
    public static var documentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Creates missing folders and copies default content not seen before.
    public static func prepare() throws -> DataStore {
        let store = DataStore(root: documentsFolder)
        try store.directories.createMissing()
        if let content = Bundle.main.url(forResource: "content", withExtension: nil) {
            try ContentSeeder(contentRoot: content, directories: store.directories).seed()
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
