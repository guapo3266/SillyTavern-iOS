import Foundation

/// An opaque sRGB color, components in 0...1.
public struct CoverColor: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    /// Hue in turns; it wraps around.
    public init(hue: Double, saturation: Double, value: Double) {
        let turn = hue - hue.rounded(.down)
        let sector = turn * 6
        let index = Int(sector) % 6
        let fraction = sector - sector.rounded(.down)
        let p = value * (1 - saturation)
        let q = value * (1 - saturation * fraction)
        let t = value * (1 - saturation * (1 - fraction))
        switch index {
        case 0: self.init(red: value, green: t, blue: p)
        case 1: self.init(red: q, green: value, blue: p)
        case 2: self.init(red: p, green: value, blue: t)
        case 3: self.init(red: p, green: q, blue: value)
        case 4: self.init(red: t, green: p, blue: value)
        default: self.init(red: value, green: p, blue: q)
        }
    }

    /// `#rrggbb`, with or without the number sign.
    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, let number = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double(number >> 16 & 255) / 255, green: Double(number >> 8 & 255) / 255, blue: Double(number & 255) / 255)
    }

    public var hex: String {
        let bytes = [red, green, blue].map { Int(($0 * 255).rounded()) }
        return "#" + bytes.map { byte in
            let text = String(byte, radix: 16)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }

    var hsv: (hue: Double, saturation: Double, value: Double) {
        let high = max(red, green, blue)
        let spread = high - min(red, green, blue)
        guard spread > 0 else { return (0, 0, high) }
        let sector: Double = if high == red {
            ((green - blue) / spread).truncatingRemainder(dividingBy: 6)
        } else if high == green {
            (blue - red) / spread + 2
        } else {
            (red - green) / spread + 4
        }
        let hue = sector / 6
        return (hue < 0 ? hue + 1 : hue, spread / high, high)
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, from 1 to 21.
    public func contrast(with other: CoverColor) -> Double {
        let (high, low) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (high + 0.05) / (low + 0.05)
    }

    public static let white = CoverColor(red: 1, green: 1, blue: 1)

    /// The same hue, dark enough for white text on top.
    public var underWhiteText: CoverColor {
        var color = self
        while color.contrast(with: .white) < 4.5 {
            color = CoverColor(red: color.red * 0.94, green: color.green * 0.94, blue: color.blue * 0.94)
        }
        return color
    }
}
