import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UniformTypeIdentifiers

/// Any pictures as covers, to see what the cutout makes of them before
/// giving them to a character.
struct CoverLabScreen: View {
    let app: AppModel

    private struct Sample: Identifiable, Equatable {
        let id: UUID
        let picture: URL
        var request: CoverRequest { CoverRequest(picture: picture, revision: 0, usesCutout: true) }
    }

    @State private var samples: [Sample] = []
    @State private var selected: UUID?
    @State private var results: [UUID: CoverArt] = [:]
    @State private var name = ""
    @State private var showsOriginal = false
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var errorMessage: String?

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CoverLab", isDirectory: true)

    private var showsError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private var current: Sample? { samples.first { $0.id == selected } ?? samples.first }
    private var shownName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Nombre" : clean
    }

    var body: some View {
        ScrollView {
            if let current { content(current) }
        }
        .scrollDismissesKeyboard(.interactively)
        .obsidianCanvas()
        .overlay { if samples.isEmpty { chooser } }
        .navigationTitle("Probar portada")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photos, maxSelectionCount: 20, matching: .images)
        .onChange(of: photos) { _, picked in
            if !picked.isEmpty { importPhotos(picked) }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        // One by one, in order, so each time shown is that picture's own.
        .task(id: samples) {
            for sample in samples where results[sample.id] == nil {
                let art = await CoverCache.shared.load(sample.request)
                guard !Task.isCancelled else { return }
                if let art {
                    results[sample.id] = art
                } else {
                    samples.removeAll { $0.id == sample.id }
                    errorMessage = "No se pudo abrir la imagen."
                }
            }
        }
        .onChange(of: selected) { _, _ in showsOriginal = false }
        .onAppear {
            // Left over from a session the system ended.
            if samples.isEmpty { try? FileManager.default.removeItem(at: Self.folder) }
        }
        .alert(Text("Error"), isPresented: showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Pieces

    private func content(_ sample: Sample) -> some View {
        VStack(spacing: 16) {
            hero(sample)
            verdict(sample)
            TextField("Nombre", text: $name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(ObsidianTheme.surface, in: Capsule())
            sizes(sample)
            if samples.count > 1 { strip }
        }
        .padding(16)
    }

    private var chooser: some View {
        VStack(spacing: 22) {
            Image(systemName: "person.and.background.dotted")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Color.secondary)
            HStack(spacing: 12) {
                Button("Fotos", systemImage: "photo.on.rectangle") { showsPhotos = true }
                Button("Archivos", systemImage: "folder") { showsFiles = true }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
        .disabled(isImporting)
    }

    @ViewBuilder
    private var addMenu: some View {
        if isImporting {
            ProgressView()
        } else {
            Menu {
                Button("Fotos", systemImage: "photo.on.rectangle") { showsPhotos = true }
                Button("Archivos", systemImage: "folder") { showsFiles = true }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("Añadir imágenes"))
        }
    }

    /// As at the top of the library. Tapping compares it with the picture.
    private func hero(_ sample: Sample) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { showsOriginal.toggle() }
        } label: {
            ZStack {
                cover(sample, .hero(barHeight: 0))
                if showsOriginal {
                    PortraitImage(url: sample.picture, pixels: 1200)
                        .transition(.opacity)
                }
            }
            .aspectRatio(1 / 0.9, contentMode: .fit)
            .clipShape(shape)
            .overlay { shape.strokeBorder(ObsidianTheme.posterHairline, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(showsOriginal ? "Original" : "Portada"))
        .accessibilityHint(Text("Alterna entre la portada y la imagen original"))
    }

    /// The same cover in the library, in the chat list and in a chat's bar.
    private func sizes(_ sample: Sample) -> some View {
        HStack(alignment: .top, spacing: 16) {
            cover(sample, .poster)
                .aspectRatio(0.775, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: 180)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    cover(sample, .thumbnail)
                        .frame(width: 64, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    Text(verbatim: shownName.uppercased())
                        .font(.system(size: 23, weight: .heavy).width(.compressed))
                        .lineLimit(2)
                }
                HStack(spacing: 9) {
                    cover(sample, .thumbnail)
                        .frame(width: 32, height: 32)
                        .clipShape(Circle())
                    Text(verbatim: shownName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.leading, 6)
                .padding(.trailing, 15)
                .padding(.vertical, 6)
                .background(ObsidianTheme.surfaceRaised, in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private func cover(_ sample: Sample, _ style: CoverView.Style) -> some View {
        CoverView(picture: sample.picture, revision: 0, name: shownName, style: style)
            .id(sample.id)
    }

    /// How the cutout went, and how long it took.
    @ViewBuilder
    private func verdict(_ sample: Sample) -> some View {
        if let art = results[sample.id] {
            HStack(spacing: 8) {
                switch art.trust {
                case .sure: Label("Recorte limpio", systemImage: "checkmark.circle.fill")
                case .unsure: Label("Recorte dudoso, disimulado", systemImage: "circle.lefthalf.filled")
                case .failed: Label("Sin recorte: imagen entera", systemImage: "photo")
                }
                if let seconds = art.seconds {
                    Text(verbatim: seconds.formatted(.number.precision(.fractionLength(1))) + " s")
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(samples) { sample in
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    let isOn = sample.id == current?.id
                    Button { selected = sample.id } label: {
                        cover(sample, .thumbnail)
                            .frame(width: 58, height: 72)
                            .clipShape(shape)
                            .overlay { shape.strokeBorder(Color.primary, lineWidth: 2.5).opacity(isOn ? 1 : 0) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    // MARK: Pictures

    private func importPhotos(_ picked: [PhotosPickerItem]) {
        photos = []
        isImporting = true
        Task {
            defer { isImporting = false }
            for item in picked {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw DataStoreError.invalidFile("imagen") }
                    try add(data)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func importFiles(_ urls: [URL]) {
        for url in urls {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                try add(data)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// A copy: the photo library lends its pictures only for a moment.
    private func add(_ data: Data) throws {
        let sample = Sample(id: UUID(), picture: Self.folder.appendingPathComponent(UUID().uuidString))
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try data.write(to: sample.picture)
        samples.append(sample)
        selected = sample.id
    }
}
