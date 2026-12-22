import CoreGraphics
import CoreML
import Foundation
import ImageIO
import STCore
import Vision

/// A character's picture ready for its cover.
public struct CoverArt: @unchecked Sendable {
    // Immutable, so it is safe to hand between threads.
    /// The cutout over transparency, or the whole picture.
    public let image: CGImage
    public let trust: CoverTrust
    public let field: CoverColor
    public let ink: CoverColor
    public let headroom: Double
    /// How long it took to make, when it was just made.
    public var seconds: Double?
}

/// Cuts characters out of their pictures on the device. One at a time: the
/// model needs several hundred megabytes while it runs, and it is let go
/// a few seconds after the last one.
public actor CharacterCutout {
    public static let shared = CharacterCutout()

    /// The side the model was trained at.
    private static let side = 1024
    private var model: MLModel?
    private var modelIsUnavailable = false
    private var waiting = 0
    private var release: Task<Void, Never>?

    /// A cover to have ready.
    public struct Job: Sendable {
        let picture: URL
        let usesCutout: Bool

        public init(picture: URL, usesCutout: Bool) {
            self.picture = picture
            self.usesCutout = usesCutout
        }
    }

    // MARK: Without the model

    /// The finished cover, if it was made before. Not on the actor, so it never
    /// waits behind a cutout.
    public static func saved(for job: Job, cache: URL?) -> CoverArt? {
        cache.flatMap { Entry(job, folder: $0) }?.load()
    }

    /// The whole picture with its colors, in an instant: what a cover shows
    /// while the character is being cut out.
    public static func draft(for picture: URL) -> CoverArt? {
        autoreleasepool { load(picture, side: 640).flatMap { compose($0, mask: nil) } }
    }

    /// Deletes the covers of pictures that changed or are gone.
    public static func prune(_ cache: URL, keeping jobs: [Job]) {
        let names = Set(jobs.compactMap { Entry($0, folder: cache) }.flatMap { [$0.image.lastPathComponent, $0.record.lastPathComponent] })
        let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? []
        for file in files where !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: With it

    /// Makes the cover if it is not on disk yet.
    public func prepare(_ job: Job, cache: URL) async {
        guard Entry(job, folder: cache)?.isFinished == false else { return }
        _ = await art(for: job, cache: cache)
    }

    /// - Parameter cache: folder for finished covers; emptied by the system when it needs room.
    public func art(for job: Job, cache: URL?) async -> CoverArt? {
        let entry = cache.flatMap { Entry(job, folder: $0) }
        if let saved = entry?.load() { return saved }
        waiting += 1
        release?.cancel()
        defer {
            waiting -= 1
            if waiting == 0 { releaseSoon() }
        }
        // Lets a burst of requests line up, so they share one loaded model.
        await Task.yield()
        guard !Task.isCancelled else { return nil }
        // Someone else may have asked for the same one and finished it meanwhile.
        if let saved = entry?.load() { return saved }
        let started = ContinuousClock.now
        var made = autoreleasepool { () -> CoverArt? in
            guard let image = Self.load(job.picture, side: Self.side) else { return nil }
            let found = job.usesCutout ? self.mask(of: image) : nil
            guard let art = Self.compose(image, mask: found?.pixels) else { return nil }
            // A cutout can fail for the moment (the app left the screen, memory
            // ran short): that one is tried again next time.
            if !job.usesCutout || found?.isFinal == true { entry?.save(art) }
            return art
        }
        made?.seconds = started.duration(to: .now) / .seconds(1)
        return made
    }

    /// Loading takes seconds, so the model outlives the gap between two covers.
    private func releaseSoon() {
        release = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, waiting == 0 { model = nil }
        }
    }

    // MARK: Mask

    private func mask(of image: CGImage) -> (pixels: [UInt8], isFinal: Bool)? {
        guard let (input, rect) = Self.square(image) else { return nil }
        let model = loadedModel()
        if let model,
           let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)]),
           let output = try? model.prediction(from: provider).featureValue(for: "mask")?.imageBufferValue,
           let pixels = Self.crop(output, to: rect, width: image.width, height: image.height) {
            return (pixels, true)
        }
        // iOS's own subject lifting: made for photos, but better than nothing.
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: input)
        guard (try? handler.perform([request])) != nil,
              let found = request.results?.first,
              let output = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler),
              let pixels = Self.crop(output, to: rect, width: image.width, height: image.height) else { return nil }
        return (pixels, model == nil)
    }

    private func loadedModel() -> MLModel? {
        if let model { return model }
        guard !modelIsUnavailable else { return nil }
        guard let url = Bundle.main.url(forResource: "AnimeCutout", withExtension: "mlmodelc"),
              let loaded = try? MLModel(contentsOf: url) else {
            modelIsUnavailable = true
            return nil
        }
        model = loaded
        return loaded
    }

    // MARK: Pixels

    /// The picture at up to `side` pixels, upright.
    private static func load(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture centered in a black square, as in training, and where it landed.
    private static func square(_ image: CGImage) -> (buffer: CVPixelBuffer, rect: CGRect)? {
        var created: CVPixelBuffer?
        let options = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, options, &created)
        guard let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let scale = CGFloat(side) / CGFloat(max(image.width, image.height, 1))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let rect = CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return (buffer, rect)
    }

    /// The mask over the picture's own area, at the picture's size. It is
    /// centered, so its top and bottom margins are the same either way up.
    private static func crop(_ mask: CVPixelBuffer, to rect: CGRect, width: Int, height: Int) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let maskWidth = CVPixelBufferGetWidth(mask)
        let maskHeight = CVPixelBufferGetHeight(mask)
        let rowBytes = CVPixelBufferGetBytesPerRow(mask)
        let format = CVPixelBufferGetPixelFormatType(mask)
        guard format == kCVPixelFormatType_OneComponent8 || format == kCVPixelFormatType_OneComponent32Float else { return nil }
        let isFloat = format == kCVPixelFormatType_OneComponent32Float
        func value(_ x: Int, _ y: Int) -> Double {
            let row = base + min(max(y, 0), maskHeight - 1) * rowBytes
            let column = min(max(x, 0), maskWidth - 1)
            return isFloat
                ? Double(row.assumingMemoryBound(to: Float.self)[column]) * 255
                : Double(row.assumingMemoryBound(to: UInt8.self)[column])
        }
        var result = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let sourceY = rect.minY + (Double(y) + 0.5) / Double(height) * rect.height - 0.5
            let y0 = Int(sourceY.rounded(.down))
            let fy = sourceY - Double(y0)
            for x in 0..<width {
                let sourceX = rect.minX + (Double(x) + 0.5) / Double(width) * rect.width - 0.5
                let x0 = Int(sourceX.rounded(.down))
                let fx = sourceX - Double(x0)
                let top = value(x0, y0) * (1 - fx) + value(x0 + 1, y0) * fx
                let bottom = value(x0, y0 + 1) * (1 - fx) + value(x0 + 1, y0 + 1) * fx
                result[y * width + x] = UInt8(min(max(top * (1 - fy) + bottom * fy, 0), 255))
            }
        }
        return result
    }

    private static func compose(_ image: CGImage, mask: [UInt8]?) -> CoverArt? {
        let width = image.width
        let height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            let area = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(area)
            context.draw(image, in: area)
            return true
        }
        guard isDrawn else { return nil }

        let analysis = CoverAnalysis(pixels: pixels, mask: mask, width: width, height: height)
        if analysis.trust != .failed {
            for index in analysis.mask.indices {
                let alpha = Int(analysis.mask[index])
                for channel in 0..<3 {
                    pixels[index * 4 + channel] = UInt8(Int(pixels[index * 4 + channel]) * alpha / 255)
                }
                pixels[index * 4 + 3] = UInt8(alpha)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let result = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else { return nil }
        return CoverArt(image: result, trust: analysis.trust, field: analysis.field, ink: analysis.ink, headroom: analysis.headroom)
    }

    // MARK: Cache

    /// A finished cover on disk. The name holds the picture's size and date, so
    /// a new picture gets a new cover.
    private struct Entry {
        private struct Record: Codable {
            var trust: CoverTrust
            var field: String
            var ink: String
            var headroom: Double
            var version: Int?
        }

        /// Raise it when the letters' color changes for doubtful cutouts.
        private static let version = 2

        let image: URL
        let record: URL

        init?(_ job: Job, folder: URL) {
            let picture = job.picture
            guard let values = try? picture.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { return nil }
            let date = Int(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
            // Raise the version when the analysis changes, to redo saved covers.
            let name = "v1-\(STFormat.sanitizeFileName(picture.lastPathComponent))-\(size)-\(date)\(job.usesCutout ? "" : "-whole")"
            image = folder.appendingPathComponent(name + ".png")
            record = folder.appendingPathComponent(name + ".json")
        }

        private var finished: Record? {
            guard let data = try? Data(contentsOf: record),
                  let saved = try? JSONDecoder().decode(Record.self, from: data),
                  saved.trust == .sure || saved.version == Self.version else { return nil }
            return saved
        }

        var isFinished: Bool { finished != nil && FileManager.default.fileExists(atPath: image.path) }

        func load() -> CoverArt? {
            guard let saved = finished,
                  let field = CoverColor(hex: saved.field), let ink = CoverColor(hex: saved.ink),
                  let source = CGImageSourceCreateWithURL(image as CFURL, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            return CoverArt(image: picture, trust: saved.trust, field: field, ink: ink, headroom: saved.headroom)
        }

        func save(_ art: CoverArt) {
            let folder = image.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, art.image, nil)
            guard CGImageDestinationFinalize(destination) else { return }
            let saved = Record(trust: art.trust, field: art.field.hex, ink: art.ink.hex, headroom: art.headroom, version: Self.version)
            try? JSONEncoder().encode(saved).write(to: record, options: .atomic)
        }
    }
}
