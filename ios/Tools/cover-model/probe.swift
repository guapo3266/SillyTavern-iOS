// Runs the compiled model, and the system's own subject lifting, on one picture.
// Usage: probe <AnimeCutout.mlmodelc> <picture> <reference mask, 1024x1024 raw bytes> <cpu|all>
import CoreGraphics
import CoreML
import Foundation
import ImageIO
import Vision

let side = 1024
let args = CommandLine.arguments
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, nil)!
let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)!

/// The picture centered in a black square, as the model was trained.
func square(_ image: CGImage) -> (CVPixelBuffer, CGRect) {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer!, []) }
    let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: side, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let scale = CGFloat(side) / CGFloat(max(image.width, image.height))
    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    let rect = CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height)
    context.interpolationQuality = .high
    context.draw(image, in: rect)
    return (buffer!, rect)
}

func compare(_ name: String, _ mask: [UInt8], _ reference: [UInt8]) {
    var both = 0, any = 0, difference = 0, unsure = 0
    for index in mask.indices {
        let a = mask[index] > 127, b = reference[index] > 127
        both += a && b ? 1 : 0
        any += a || b ? 1 : 0
        difference += abs(Int(mask[index]) - Int(reference[index]))
        unsure += mask[index] > 12 && mask[index] < 243 ? 1 : 0
    }
    print(String(format: "%@: overlap %.2f %%, mean difference %.2f/255, unsure %.1f %%", name, 100 * Double(both) / Double(max(any, 1)), Double(difference) / Double(mask.count), 100 * Double(unsure) / Double(mask.count)))
}

func bytes(of buffer: CVPixelBuffer) -> [UInt8] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
    let base = CVPixelBufferGetBaseAddress(buffer)!
    var result = [UInt8](repeating: 0, count: width * height)
    let isFloat = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float
    for y in 0..<height {
        let line = base + y * row
        for x in 0..<width {
            result[y * width + x] = isFloat ? UInt8(max(0, min(255, line.assumingMemoryBound(to: Float.self)[x] * 255))) : line.assumingMemoryBound(to: UInt8.self)[x]
        }
    }
    return result
}

let reference = [UInt8](try Data(contentsOf: URL(fileURLWithPath: args[3])))
let configuration = MLModelConfiguration()
configuration.computeUnits = args[4] == "cpu" ? .cpuOnly : .all
let clock = ContinuousClock()
var model: MLModel!
let loading = try clock.measure { model = try MLModel(contentsOf: URL(fileURLWithPath: args[1]), configuration: configuration) }
let (input, rect) = square(picture)
var output: CVPixelBuffer!
var times: [Duration] = []
for _ in 0..<3 {
    times.append(try clock.measure {
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)]))
        output = result.featureValue(for: "mask")!.imageBufferValue!
    })
}
print("units \(args[4]), load \(loading), predictions \(times), picture \(picture.width)x\(picture.height) in \(rect)")
compare("anime-seg", bytes(of: output), reference)

let request = VNGenerateForegroundInstanceMaskRequest()
let handler = VNImageRequestHandler(cvPixelBuffer: input)
do {
    let took = try clock.measure { try handler.perform([request]) }
    if let found = request.results?.first {
        let mask = try found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        print("system: \(found.allInstances.count) subject(s) in \(took)")
        compare("system", bytes(of: mask), reference)
    } else {
        print("system: no subject found")
    }
} catch {
    print("system: \(error)")
}
