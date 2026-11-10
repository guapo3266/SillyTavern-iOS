import Foundation

/// The layout of a SillyTavern user data folder (`USER_DIRECTORY_TEMPLATE` in
/// `src/constants.js`).
///
/// The app's Documents folder has exactly this layout, so the contents of
/// `data/default-user/` from a PC can be copied in, and back out, as they are.
public struct UserDirectories: Sendable, Equatable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private func folder(_ path: String) -> URL {
        root.appendingPathComponent(path, isDirectory: true)
    }

    public var thumbnails: URL { folder("thumbnails") }
    public var worlds: URL { folder("worlds") }
    public var user: URL { folder("user") }
    public var avatars: URL { folder("User Avatars") }
    public var userImages: URL { folder("user/images") }
    public var groups: URL { folder("groups") }
    public var groupChats: URL { folder("group chats") }
    public var chats: URL { folder("chats") }
    public var characters: URL { folder("characters") }
    public var backgrounds: URL { folder("backgrounds") }
    public var openAISettings: URL { folder("OpenAI Settings") }
    public var themes: URL { folder("themes") }
    public var extensions: URL { folder("extensions") }
    public var instruct: URL { folder("instruct") }
    public var context: URL { folder("context") }
    public var quickReplies: URL { folder("QuickReplies") }
    public var assets: URL { folder("assets") }
    public var files: URL { folder("user/files") }
    public var vectors: URL { folder("vectors") }
    public var backups: URL { folder("backups") }
    public var sysprompt: URL { folder("sysprompt") }
    public var reasoning: URL { folder("reasoning") }

    public var settingsFile: URL {
        root.appendingPathComponent("settings.json", isDirectory: false)
    }

    /// Folders the app reads or writes. Folders only used by features left out of the
    /// port (Kobold, NovelAI and Text Completion presets, Moving UI, ComfyUI) are not
    /// created, but are kept untouched when present.
    public var all: [URL] {
        [
            worlds, user, avatars, userImages, groups, groupChats, chats, characters, backgrounds,
            openAISettings, themes, quickReplies, files, vectors, backups, reasoning,
        ]
    }

    /// Creates every folder that does not exist yet.
    public func createMissing(fileManager: FileManager = .default) throws {
        for directory in all where !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}
