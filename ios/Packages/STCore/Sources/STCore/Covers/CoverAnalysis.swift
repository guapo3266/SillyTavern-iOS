import Foundation

/// How far a character's cutout can be relied on.
public enum CoverTrust: String, Codable, Sendable {
    /// A clean cutout: any color can go behind it.
    case sure
    /// Doubtful edges: it only goes over the drawing's own background color,
    /// where its mistakes have nothing to stand out against.
    case unsure
    /// Not a cutout: the whole picture is used.
    case failed
}

/// What a character's cover needs to know about its picture: the cleaned
/// cutout, how much to trust it, and two colors that come from the art.
public struct CoverAnalysis: Sendable {
    public var trust: CoverTrust
    /// Opacity of each pixel. All opaque when `trust` is `failed`.
    public var mask: [UInt8]
    public var field: CoverColor
    public var ink: CoverColor
    /// Empty share of the height above the head. 0 when the drawing touches the top edge.
    public var headroom: Double

    /// - Parameters:
    ///   - pixels: RGBA, 4 bytes per pixel, row by row.
    ///   - mask: the cutout's opacity, one byte per pixel; nil when there is none.
    public init(pixels: [UInt8], mask: [UInt8]?, width: Int, height: Int) {
        let count = width * height
        guard count > 0, pixels.count >= count * 4 else {
            self.init(trust: .failed, mask: [], field: CoverColor(red: 0.2, green: 0.2, blue: 0.22), ink: .white, headroom: 0)
            return
        }
        let opaque = [UInt8](repeating: 255, count: count)
        guard let mask, mask.count == count else {
            let field = Self.background(of: pixels, mask: opaque, width: width, height: height)
            self.init(trust: .failed, mask: opaque, field: field, ink: Self.accent(of: pixels, over: field), headroom: 0)
            return
        }

        let trust = Self.trust(in: mask)
        guard trust == .sure else {
            let field = Self.background(of: pixels, mask: mask, width: width, height: height)
            let kept = trust == .failed ? opaque : mask
            self.init(trust: trust, mask: kept, field: field, ink: Self.accent(of: pixels, over: field), headroom: 0)
            return
        }
        let cleaned = Self.largestFigure(in: mask, width: width, height: height)
        let field = Self.vividField(of: pixels, mask: cleaned)
        self.init(
            trust: .sure,
            mask: cleaned,
            field: field,
            ink: Self.ink(over: field),
            headroom: Self.headroom(of: cleaned, width: width, height: height)
        )
    }

    init(trust: CoverTrust, mask: [UInt8], field: CoverColor, ink: CoverColor, headroom: Double) {
        self.trust = trust
        self.mask = mask
        self.field = field
        self.ink = ink
        self.headroom = headroom
    }

    // MARK: Trust

    /// The model answers near 0 or 255 where it is sure. Good cutouts leave up
    /// to 14 % of the picture in between (hair, soft edges), bad ones half of it.
    static func trust(in mask: [UInt8]) -> CoverTrust {
        var between = 0
        var covered = 0
        for value in mask {
            if value > 12, value < 243 { between += 1 }
            if value > 127 { covered += 1 }
        }
        let doubt = Double(between) / Double(mask.count)
        let share = Double(covered) / Double(mask.count)
        // Nothing found, or a close-up with no background to remove.
        guard share > 0.04, share < 0.97 else { return .failed }
        if doubt < 0.25 { return .sure }
        return doubt < 0.6 ? .unsure : .failed
    }

    // MARK: Cutout

    /// Keeps the biggest figure, dropping bits of anyone else in the picture,
    /// and firms up its edge.
    static func largestFigure(in mask: [UInt8], width: Int, height: Int) -> [UInt8] {
        var labels = [Int32](repeating: 0, count: mask.count)
        var best: Int32 = 0
        var bestSize = 0
        var label: Int32 = 0
        var stack: [Int] = []
        for start in mask.indices where labels[start] == 0 && mask[start] > 127 {
            label += 1
            labels[start] = label
            stack.append(start)
            var size = 0
            while let index = stack.popLast() {
                size += 1
                let x = index % width
                func visit(_ next: Int) {
                    if labels[next] == 0, mask[next] > 40 {
                        labels[next] = label
                        stack.append(next)
                    }
                }
                if x > 0 { visit(index - 1) }
                if x < width - 1 { visit(index + 1) }
                if index >= width { visit(index - width) }
                if index + width < mask.count { visit(index + width) }
            }
            if size > bestSize {
                bestSize = size
                best = label
            }
        }
        return mask.indices.map { index in
            guard labels[index] == best, best != 0 else { return 0 }
            let firm = (Double(mask[index]) / 255 - 0.1) / 0.8
            return UInt8(min(max(firm, 0), 1) * 255)
        }
    }

    /// Looks at the middle of the picture, where the head is.
    static func headroom(of mask: [UInt8], width: Int, height: Int) -> Double {
        let columns = (width / 5)..<max(width - width / 5, width / 5 + 1)
        for y in 0..<height where columns.contains(where: { mask[y * width + $0] > 127 }) {
            return Double(y) / Double(height)
        }
        return 0
    }

    // MARK: Colors

    /// Hue histogram; the winner's neighbors count too, so a hue split between
    /// two bins does not lose to a lesser one.
    private struct HueVote {
        private var bins: [Double]
        private var samples = 0

        init(bins count: Int) { bins = [Double](repeating: 0, count: count) }

        mutating func add(_ hue: Double, weight: Double) {
            samples += 1
            bins[min(Int(hue * Double(bins.count)), bins.count - 1)] += weight
        }

        var winner: (hue: Double, strength: Double) {
            let count = bins.count
            let smooth = bins.indices.map { bins[$0] + 0.6 * (bins[($0 + 1) % count] + bins[($0 + count - 1) % count]) }
            let index = smooth.indices.max { smooth[$0] < smooth[$1] } ?? 0
            return ((Double(index) + 0.5) / Double(count), smooth[index] / Double(max(samples, 1)))
        }
    }

    private static func color(at index: Int, in pixels: [UInt8]) -> CoverColor {
        CoverColor(red: Double(pixels[index * 4]) / 255, green: Double(pixels[index * 4 + 1]) / 255, blue: Double(pixels[index * 4 + 2]) / 255)
    }

    /// The character's own main hue, skin aside, as a flat bright color.
    static func vividField(of pixels: [UInt8], mask: [UInt8]) -> CoverColor {
        var vote = HueVote(bins: 36)
        let step = max(1, mask.count / 60_000)
        for index in stride(from: 0, to: mask.count, by: step) where mask[index] > 230 {
            let (hue, saturation, value) = color(at: index, in: pixels).hsv
            var weight = value < 0.15 ? 0 : pow(saturation, 1.5) * value
            if hue > 0.01, hue < 0.12, saturation < 0.62, value > 0.55 { weight *= 0.05 }
            vote.add(hue, weight: weight)
        }
        let (hue, strength) = vote.winner
        let vivid = min(1, strength / 0.1)
        return CoverColor(hue: hue, saturation: 0.52 + 0.3 * vivid, value: 0.86 - 0.06 * vivid)
    }

    /// A light and a dark take on the field's hue: whichever reads better.
    public static func ink(over field: CoverColor) -> CoverColor {
        let hue = field.hsv.hue
        let saturated = field.hsv.saturation > 0.05
        let light = CoverColor(hue: hue, saturation: saturated ? 0.14 : 0, value: 1)
        let dark = CoverColor(hue: hue, saturation: saturated ? 0.8 : 0, value: 0.15)
        return light.contrast(with: field) >= dark.contrast(with: field) ? light : dark
    }

    /// The drawing's own background: the median of its border where the cutout sees least.
    static func background(of pixels: [UInt8], mask: [UInt8], width: Int, height: Int) -> CoverColor {
        let edge = max(1, min(width, height) / 40)
        var border: [Int] = []
        for y in 0..<max(height / 2, 1) {
            for x in 0..<width where y < edge || x < edge || x >= width - edge {
                border.append(y * width + x)
            }
        }
        border.sort { mask[$0] < mask[$1] }
        let sample = border.prefix(max(border.count / 2, 1))
        func median(_ channel: Int) -> Double {
            let values = sample.map { pixels[$0 * 4 + channel] }.sorted()
            return Double(values[values.count / 2]) / 255
        }
        return CoverColor(red: median(0), green: median(1), blue: median(2))
    }

    /// The drawing's most striking hue, light or dark enough to read over `field`.
    static func accent(of pixels: [UInt8], over field: CoverColor) -> CoverColor {
        var vote = HueVote(bins: 24)
        let count = pixels.count / 4
        for index in stride(from: 0, to: count, by: max(1, count / 40_000)) {
            let (hue, saturation, value) = color(at: index, in: pixels).hsv
            var weight = saturation > 0.42 && value > 0.45 ? saturation * saturation * value : 0
            if hue < 0.09, saturation < 0.62 { weight *= 0.1 }
            vote.add(hue, weight: weight)
        }
        let hue = vote.winner.hue
        // The most colorful light shade that reads well. Over a middling field
        // none does, and dark letters win.
        let shades = [0.75, 0.6, 0.45, 0.3, 0.15].map { CoverColor(hue: hue, saturation: $0, value: 1) }
        if let light = shades.first(where: { $0.contrast(with: field) >= 4.8 }) { return light }
        let dark = CoverColor(hue: hue, saturation: 0.8, value: 0.15)
        let lightest = shades[shades.count - 1]
        return dark.contrast(with: field) > lightest.contrast(with: field) ? dark : lightest
    }
}

/// The name as a cover shows it.
public enum CoverName {
    /// Long names keep their first word, so the lettering stays big:
    /// "Mai Sakurajima" is MAI, "New Jersey" stays whole.
    public static func display(_ name: String, limit: Int = 11) -> String {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.count > limit, let space = clean.firstIndex(of: " ") else { return clean.uppercased() }
        let first = clean[..<space]
        return (first.count >= 3 ? String(first) : clean).uppercased()
    }
}
