import Foundation
import STCore
import STPlatform

extension AppModel {
    /// Finished covers. In Caches: they can always be made again.
    static let coverCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Covers", isDirectory: true)

    /// Pictures chosen only for a cover, apart from SillyTavern's data.
    private static let coverPictures = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("CoverPictures", isDirectory: true)

    func coverEdit(for avatar: String) -> CoverEdit {
        CoverEdit(settings: settings, avatar: avatar)
    }

    func setCoverEdit(_ edit: CoverEdit, for avatar: String) {
        updatePowerUser { edit.store(in: &$0, avatar: avatar) }
    }

    private func customCoverPicture(for avatar: String) -> URL? {
        let name = STFormat.sanitizeFileName(avatar)
        return name.isEmpty ? nil : Self.coverPictures?.appendingPathComponent(name)
    }

    func hasCustomCoverPicture(for avatar: String) -> Bool {
        customCoverPicture(for: avatar).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The cover's own picture if it has one; otherwise the card's.
    func coverPicture(for character: TavernCharacter) -> URL? {
        if hasCustomCoverPicture(for: character.avatar) { return customCoverPicture(for: character.avatar) }
        return avatarURL(for: character)
    }

    /// Nil goes back to the card's picture.
    func setCoverPicture(_ data: Data?, for avatar: String) throws {
        guard let url = customCoverPicture(for: avatar) else { return }
        if let data {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        bumpAvatarRevision(avatar)
    }

    /// Cuts out, one after another, the covers nobody has looked at yet, so the
    /// library never shows them half made, and drops the ones no longer used.
    func prepareCovers() async {
        guard isReady, !characters.isEmpty, let cache = Self.coverCache else { return }
        var jobs = personas.compactMap { persona in
            personaAvatarURL(persona.avatar).map { CharacterCutout.Job(picture: $0, usesCutout: true) }
        }
        jobs += characters.compactMap { character in
            coverPicture(for: character).map {
                CharacterCutout.Job(picture: $0, usesCutout: coverEdit(for: character.avatar).usesCutout ?? true)
            }
        }
        // The ones on screen go first.
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        let wanted = jobs
        await Task.detached(priority: .utility) { CharacterCutout.prune(cache, keeping: wanted) }.value
        for job in wanted {
            guard !Task.isCancelled else { return }
            await CharacterCutout.shared.prepare(job, cache: cache)
        }
    }

    // MARK: Chat look

    func chatLook(for chat: ChatModel) -> ChatLook {
        ChatLook(metadata: chat.chatMetadata, owner: chat.lookOwner, settings: settings)
    }

    func change(_ change: ChatLook.Change, at scope: ChatLook.Scope, for chat: ChatModel) {
        var metadata = chat.chatMetadata
        updateSettings { settings in
            ChatLook.apply(change, at: scope, owner: chat.lookOwner, metadata: &metadata, settings: &settings)
        }
        chat.replaceLook(from: metadata)
    }
}
