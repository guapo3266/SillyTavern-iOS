import ImageIO
import SwiftUI
import UIKit

/// Downsampled images, decoded off the main thread and cached.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    /// Weighed by decoded bytes: without a limit, scrolling hundreds of
    /// avatars and library cards keeps them all in memory until iOS stops the app.
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    func cached(_ url: URL, pixels: Int, revision: Int) -> UIImage? {
        cache.object(forKey: key(url, pixels, revision))
    }

    func load(_ url: URL, pixels: Int, revision: Int) async -> UIImage? {
        if let image = cached(url, pixels: pixels, revision: revision) {
            return image
        }
        let image = await Task.detached(priority: .userInitiated) { () -> Handoff<UIImage?> in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return Handoff(value: nil) }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return Handoff(value: nil) }
            return Handoff(value: UIImage(cgImage: image))
        }.value.value
        if let image {
            cache.setObject(image, forKey: key(url, pixels, revision), cost: image.decodedByteCount)
        }
        return image
    }

    private func key(_ url: URL, _ pixels: Int, _ revision: Int) -> NSString {
        "\(url.path)#\(pixels)#\(revision)" as NSString
    }
}

/// A character or persona picture, cropped to fill.
struct Avatar: View {
    let url: URL?
    var size: CGFloat = 40
    var cornerRadius: CGFloat?
    var revision = 0

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? size / 2, style: .continuous)
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .task(id: "\(url?.path ?? "")#\(size)#\(scale)#\(revision)") {
            image = nil
            guard let url else { return }
            let pixels = Int(size * scale * 1.5)
            image = ThumbnailCache.shared.cached(url, pixels: pixels, revision: revision)
            if image == nil {
                let loaded = await ThumbnailCache.shared.load(url, pixels: pixels, revision: revision)
                guard !Task.isCancelled else { return }
                image = loaded
            }
        }
        .accessibilityHidden(true)
    }
}

/// A character's card picture filling its frame, cropped from the top so the
/// face stays in view (the library's portrait tiles).
struct PortraitImage: View {
    let url: URL?
    /// Longest side decoded: a card is at most ~200 pt tall, 600 px at 3x.
    var pixels = 600
    var revision = 0

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay(alignment: .top) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: "\(url?.path ?? "")#\(pixels)#\(revision)") {
                image = nil
                guard let url else { return }
                image = ThumbnailCache.shared.cached(url, pixels: pixels, revision: revision)
                if image == nil {
                    let loaded = await ThumbnailCache.shared.load(url, pixels: pixels, revision: revision)
                    guard !Task.isCancelled else { return }
                    image = loaded
                }
            }
            .accessibilityHidden(true)
    }
}

extension UIImage {
    /// Decoded size in bytes: what an image costs in an image cache.
    var decodedByteCount: Int {
        guard let cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }
}
