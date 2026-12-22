import CoreText
import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UIKit

extension Color {
    init(_ color: CoverColor) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
    }
}

/// Covers in memory, over the ones `CharacterCutout` keeps on disk.
@MainActor
final class CoverCache {
    static let shared = CoverCache()

    private final class Box {
        let art: CoverArt
        init(_ art: CoverArt) { self.art = art }
    }

    private let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    func cached(_ request: CoverRequest) -> CoverArt? {
        cache.object(forKey: request.key)?.art
    }

    /// Covers being made: the library shows a character twice, and cutting one
    /// out takes the longest of all this.
    private var loading: [NSString: Task<CoverArt?, Never>] = [:]

    /// The cover as it was left on disk, if it is there.
    func saved(_ request: CoverRequest) async -> CoverArt? {
        if let art = cached(request) { return art }
        guard let job = request.job else { return nil }
        let folder = AppModel.coverCache
        let art = await Task.detached(priority: .userInitiated) { CharacterCutout.saved(for: job, cache: folder) }.value
        if let art { keep(art, for: request) }
        return art
    }

    func load(_ request: CoverRequest) async -> CoverArt? {
        if let art = await saved(request) { return art }
        guard let job = request.job else { return nil }
        if let same = loading[request.key] { return await same.value }
        let task = Task(priority: .userInitiated) {
            await CharacterCutout.shared.art(for: job, cache: AppModel.coverCache)
        }
        loading[request.key] = task
        let art = await task.value
        loading[request.key] = nil
        if let art { keep(art, for: request) }
        return art
    }

    private func keep(_ art: CoverArt, for request: CoverRequest) {
        cache.setObject(Box(art), forKey: request.key, cost: art.image.bytesPerRow * art.image.height)
    }
}

struct CoverRequest: Hashable {
    let picture: URL?
    let revision: Int
    let usesCutout: Bool

    init(picture: URL?, revision: Int, usesCutout: Bool) {
        self.picture = picture
        self.revision = revision
        self.usesCutout = usesCutout
    }

    @MainActor
    init(app: AppModel, character: TavernCharacter) {
        self.init(
            picture: app.coverPicture(for: character),
            revision: app.avatarRevisions[character.avatar, default: 0],
            usesCutout: app.coverEdit(for: character.avatar).usesCutout ?? true
        )
    }

    var key: NSString { "\(picture?.path ?? "")#\(revision)#\(usesCutout)" as NSString }
    var job: CharacterCutout.Job? { picture.map { CharacterCutout.Job(picture: $0, usesCutout: usesCutout) } }
}

/// The name in big condensed letters, sized to fill a width.
struct CoverLettering {
    let text: String
    let font: UIFont

    init(_ name: String, width: CGFloat, maxCapHeight: CGFloat) {
        text = CoverName.display(name)
        let sample = UIFont.systemFont(ofSize: 100, weight: .black, width: .compressed)
        let measured = max((text as NSString).size(withAttributes: [.font: sample]).width, 1)
        let size = min(width / measured, maxCapHeight / sample.capHeight) * 100
        font = UIFont.systemFont(ofSize: max(size, 4), weight: .black, width: .compressed)
    }

    /// Placed by the top of its capitals instead of the line box.
    func view(color: Color, capTop: CGFloat, leading: CGFloat) -> some View {
        Text(verbatim: text)
            .font(Font(font as CTFont))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(x: leading, y: capTop - (font.ascender - font.capHeight))
    }
}

/// A character's cover: a flat color, the name, and the character in front.
/// Until the cutout is ready, a simpler one with the whole picture.
struct CoverView: View {
    enum Style: Equatable {
        /// A tile in the library.
        case poster
        /// Across the top of the screen, under a bar this tall.
        case hero(barHeight: CGFloat)
        /// Small and without a name, closer to the face.
        case thumbnail
        /// Wide and short: the name from side to side, the figure in the middle.
        case banner
    }

    let picture: URL?
    let revision: Int
    let name: String
    var edit = CoverEdit()
    var style = Style.poster

    private struct Shown {
        let id: Int
        let art: CoverArt
    }

    @State private var shown: Shown?
    /// Stays whole underneath while the next one fades in over it, so nothing
    /// is ever seen through the two of them.
    @State private var previous: Shown?

    init(app: AppModel, character: TavernCharacter, name: String? = nil, style: Style = .poster) {
        self.init(
            picture: app.coverPicture(for: character),
            revision: app.avatarRevisions[character.avatar, default: 0],
            name: name ?? character.name,
            edit: app.coverEdit(for: character.avatar),
            style: style
        )
    }

    init(picture: URL?, revision: Int, name: String, edit: CoverEdit = CoverEdit(), style: Style = .poster) {
        self.picture = picture
        self.revision = revision
        self.name = name
        self.edit = edit
        self.style = style
        let ready = CoverCache.shared.cached(CoverRequest(picture: picture, revision: revision, usesCutout: edit.usesCutout ?? true))
        _shown = State(initialValue: ready.map { Shown(id: 0, art: $0) })
    }

    private var request: CoverRequest {
        CoverRequest(picture: picture, revision: revision, usesCutout: edit.usesCutout ?? true)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ObsidianTheme.surfaceRaised
                if let previous {
                    CoverCanvas(art: previous.art, name: name, edit: edit, style: style, size: proxy.size)
                }
                if let shown {
                    CoverCanvas(art: shown.art, name: name, edit: edit, style: style, size: proxy.size)
                        .id(shown.id)
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
        .task(id: request) {
            let cache = CoverCache.shared
            if let ready = cache.cached(request) {
                // Already on screen since the first frame, unless the picture changed.
                if ready.image !== shown?.art.image { show(ready) }
                return
            }
            if let saved = await cache.saved(request) {
                if !Task.isCancelled { show(saved) }
                return
            }
            if shown == nil, let picture {
                let draft = await Task.detached(priority: .userInitiated) { CharacterCutout.draft(for: picture) }.value
                guard !Task.isCancelled else { return }
                if let draft { show(draft) }
            }
            if let finished = await cache.load(request), !Task.isCancelled { show(finished) }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: name))
    }

    private func show(_ art: CoverArt) {
        previous = shown
        let next = Shown(id: (shown?.id ?? 0) + 1, art: art)
        withAnimation(.easeOut(duration: 0.35)) { shown = next } completion: {
            if shown?.id == next.id { previous = nil }
        }
    }
}

private struct CoverCanvas: View {
    let art: CoverArt
    let name: String
    let edit: CoverEdit
    let style: CoverView.Style
    let size: CGSize

    private struct Layout {
        var picture: CGRect
        var bandHeight: CGFloat = 0
        var lettering: CoverLettering?
        var capTop: CGFloat = 0
        var isBehind = false
    }

    private var field: CoverColor { edit.field ?? art.field }
    private var ink: CoverColor {
        // The ink was picked for the automatic color.
        edit.field.map { CoverAnalysis.ink(over: $0) } ?? art.ink
    }

    private var layout: Layout {
        let ratio = CGFloat(art.image.height) / CGFloat(max(art.image.width, 1))
        let headroom = CGFloat(art.headroom)
        // Only a clean cutout with air above the head lets the name go behind.
        let stands = art.trust == .sure && headroom > 0.012
        var width = size.width * 1.06

        func frame(top: CGFloat, bottom: CGFloat) -> CGRect {
            // The drawing's lower edge is a straight cut: never let it show.
            let needed = bottom - top
            if width * ratio < needed { width = needed / ratio }
            let zoomed = width * CGFloat(edit.zoom)
            let height = zoomed * ratio
            return CGRect(
                x: (size.width - zoomed) / 2 + CGFloat(edit.offsetX) * size.width,
                y: top - (height - width * ratio) / 2 + CGFloat(edit.offsetY) * size.width,
                width: zoomed,
                height: height
            )
        }

        if style == .thumbnail {
            width = size.width * (art.trust == .failed ? 1 : 1.3)
            let top = stands ? size.height * 0.07 - headroom * width * ratio : 0
            return Layout(picture: frame(top: max(top, size.height - width * ratio), bottom: size.height))
        }

        if style == .banner {
            let margin: CGFloat = 16
            if stands {
                let lettering = CoverLettering(name, width: size.width - margin * 2, maxCapHeight: size.height * 0.76)
                width = size.width * 0.46
                let height = width * ratio
                let top = max(size.height - height, size.height * 0.13 - headroom * height)
                return Layout(
                    picture: frame(top: top, bottom: size.height),
                    lettering: lettering,
                    capTop: (size.height - lettering.font.capHeight) / 2,
                    isBehind: true
                )
            }
            // Side by side: nothing to put the name behind.
            let side = min(size.height * 0.95, size.width * 0.45)
            let height = side * ratio
            let lettering = CoverLettering(name, width: size.width - side - margin * 2, maxCapHeight: size.height * 0.6)
            return Layout(
                picture: CGRect(x: size.width - side, y: max(size.height - height, 0), width: side, height: height),
                lettering: lettering,
                capTop: (size.height - lettering.font.capHeight) / 2,
                isBehind: true
            )
        }

        let isPoster = style == .poster
        let margin: CGFloat = isPoster ? size.width * 0.05 : 14
        let lettering = CoverLettering(name, width: size.width - margin * 2, maxCapHeight: isPoster ? size.width * 0.36 : min(size.width * 0.23, size.height * 0.24))
        let capHeight = lettering.font.capHeight
        if isPoster, stands {
            let height = width * ratio
            let top = max(size.height - height, margin + capHeight * 0.5 - headroom * height)
            return Layout(picture: frame(top: top, bottom: size.height), lettering: lettering, capTop: margin, isBehind: true)
        }
        let band = capHeight + margin * 1.9
        var top: CGFloat = 0
        if case .hero(let barHeight) = style, stands { top = max(barHeight * 0.45 - headroom * width * ratio, 0) }
        return Layout(
            picture: frame(top: top, bottom: size.height - band),
            bandHeight: band,
            lettering: lettering,
            capTop: size.height - band + margin * 0.95
        )
    }

    var body: some View {
        let layout = self.layout
        let margin: CGFloat = style == .poster ? size.width * 0.05 : style == .banner ? 16 : 14
        let letters = layout.lettering?.view(color: Color(ink), capTop: layout.capTop, leading: margin)
        ZStack(alignment: .topLeading) {
            Color(field)
            if layout.isBehind { letters }
            Image(decorative: art.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: layout.picture.width, height: layout.picture.height)
                .offset(x: layout.picture.minX, y: layout.picture.minY)
            if !layout.isBehind {
                Color(field)
                    .frame(height: layout.bandHeight)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                letters
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}

/// Adjusts a cover: drag and pinch the drawing, change its color, keep the
/// whole picture or use another one.
struct CoverEditorSheet: View {
    let app: AppModel
    let character: TavernCharacter

    @Environment(\.dismiss) private var dismiss
    @State private var edit: CoverEdit
    @State private var showsPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var hasOwnPicture: Bool
    @State private var errorMessage: String?
    @GestureState private var drag: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1

    private static let size = CGSize(width: 250, height: 322)

    init(app: AppModel, character: TavernCharacter) {
        self.app = app
        self.character = character
        _edit = State(initialValue: app.coverEdit(for: character.avatar))
        _hasOwnPicture = State(initialValue: app.hasCustomCoverPicture(for: character.avatar))
    }

    /// The edit with the gesture in progress.
    private var live: CoverEdit {
        var copy = edit
        copy.zoom = min(max(edit.zoom * Double(pinch), 0.5), 4)
        copy.offsetX = edit.offsetX + Double(drag.width / Self.size.width)
        copy.offsetY = edit.offsetY + Double(drag.height / Self.size.width)
        return copy
    }

    private var color: Binding<Color> {
        Binding(
            get: {
                let request = CoverRequest(picture: app.coverPicture(for: character), revision: app.avatarRevisions[character.avatar, default: 0], usesCutout: edit.usesCutout ?? true)
                return Color(edit.field ?? CoverCache.shared.cached(request)?.field ?? CoverColor(red: 0.3, green: 0.3, blue: 0.33))
            },
            set: { picked in
                let theme = ThemeColor(picked)
                edit.field = CoverColor(red: theme.red, green: theme.green, blue: theme.blue)
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 26) {
                CoverView(
                    picture: app.coverPicture(for: character),
                    revision: app.avatarRevisions[character.avatar, default: 0],
                    name: character.name,
                    edit: live
                )
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            edit.offsetX += Double(value.translation.width / Self.size.width)
                            edit.offsetY += Double(value.translation.height / Self.size.width)
                        }
                        .simultaneously(
                            with: MagnifyGesture()
                                .updating($pinch) { value, state, _ in state = value.magnification }
                                .onEnded { edit.zoom = min(max(edit.zoom * Double($0.magnification), 0.5), 4) }
                        )
                )

                HStack(spacing: 34) {
                    ColorPicker("Color", selection: color, supportsOpacity: false)
                        .labelsHidden()
                        .scaleEffect(1.3)
                        .accessibilityLabel(Text("Color"))
                    tool("person.and.background.dotted", "Recortar", isOn: edit.usesCutout ?? true) {
                        edit.usesCutout = edit.usesCutout == false ? nil : false
                    }
                    tool("photo", "Otra imagen", isOn: hasOwnPicture) {
                        if hasOwnPicture { setPicture(nil) } else { showsPhotos = true }
                    }
                    tool("arrow.counterclockwise", "Restablecer", isOn: false) {
                        withAnimation(.snappy) { edit = CoverEdit() }
                    }
                    .disabled(edit == CoverEdit())
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cancelar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        app.setCoverEdit(edit, for: character.avatar)
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                        .accessibilityLabel(Text("Guardar"))
                }
            }
        }
        .presentationDetents([.height(520), .large])
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw DataStoreError.invalidFile("imagen") }
                    setPicture(data)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .alert(Text("Error"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func tool(_ icon: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isOn ? ObsidianTheme.onPrimaryAction : Color.primary)
                .frame(width: 48, height: 48)
                .background(isOn ? ObsidianTheme.primaryAction : ObsidianTheme.surfaceRaised, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func setPicture(_ data: Data?) {
        do {
            try app.setCoverPicture(data, for: character.avatar)
            hasOwnPicture = data != nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
