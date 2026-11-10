import Foundation
import ImageIO
import STCore
import UniformTypeIdentifiers

/// Decodes photos off the main actor, at the size needed for a character card.
public enum AvatarImage {
    public static func png(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1024,
              ] as CFDictionary) else {
            throw DataStoreError.invalidFile("imagen")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw DataStoreError.invalidFile("imagen")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw DataStoreError.invalidFile("imagen")
        }
        return output as Data
    }
}
