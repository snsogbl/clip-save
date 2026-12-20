import AppKit
import Foundation

struct ColorValues: Equatable {
    var r: Int
    var g: Int
    var b: Int
    var a: Double?
    var hasExplicitAlpha: Bool = false

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r) / 255.0, green: CGFloat(g) / 255.0,
                blue: CGFloat(b) / 255.0, alpha: CGFloat(a ?? 1.0))
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }

    var rgbString: String {
        "rgb(\(r), \(g), \(b))"
    }
}

enum ColorUtils {
    static func parse(_ input: String) -> ColorValues? {
        let color = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if color.isEmpty { return nil }

        if color.hasPrefix("#") {
            var hex = String(color.dropFirst())
            if hex.count == 3 {
                hex = hex.map { "\($0)\($0)" }.joined()
            }
            if hex.count == 8 {
                guard let value = UInt64(hex, radix: 16) else { return nil }
                let r = Int((value >> 24) & 0xFF)
                let g = Int((value >> 16) & 0xFF)
                let b = Int((value >> 8) & 0xFF)
                let a = Double(value & 0xFF) / 255.0
                return ColorValues(r: r, g: g, b: b, a: a, hasExplicitAlpha: true)
            }
            if hex.count == 6, let value = UInt64(hex, radix: 16) {
                return ColorValues(r: Int((value >> 16) & 0xFF), g: Int((value >> 8) & 0xFF), b: Int(value & 0xFF), a: nil)
            }
            return nil
        }

        if let match = firstMatch(color, pattern: #"rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*([\d.]+))?\s*\)"#), match.count >= 3 {
            let r = Int(match[0] ?? "") ?? 0
            let g = Int(match[1] ?? "") ?? 0
            let b = Int(match[2] ?? "") ?? 0
            var a: Double? = nil
            if match.count >= 4, let alphaStr = match[3] {
                a = Double(alphaStr)
            }
            return ColorValues(r: r, g: g, b: b, a: a, hasExplicitAlpha: a != nil)
        }

        if let match = firstMatch(color, pattern: #"hsla?\(\s*(\d{1,3})\s*,\s*(\d{1,3})%\s*,\s*(\d{1,3})%(?:\s*,\s*([\d.]+))?\s*\)"#), match.count >= 3 {
            let h = (Double(match[0] ?? "") ?? 0) / 360.0
            let s = (Double(match[1] ?? "") ?? 0) / 100.0
            let l = (Double(match[2] ?? "") ?? 0) / 100.0
            var a: Double? = nil
            if match.count >= 4, let alphaStr = match[3] { a = Double(alphaStr) }
            let (r, g, b) = hslToRgb(h: h, s: s, l: l)
            return ColorValues(r: Int(round(r * 255)), g: Int(round(g * 255)), b: Int(round(b * 255)), a: a, hasExplicitAlpha: a != nil)
        }

        if let named = namedColors[color] {
            return ColorValues(r: named.0, g: named.1, b: named.2, a: named.3)
        }
        return nil
    }

    private static func firstMatch(_ text: String, pattern: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        var groups: [String?] = []
        for i in 1..<result.numberOfRanges {
            if let r = Range(result.range(at: i), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append(nil)
            }
        }
        return groups
    }

    private static func hslToRgb(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        if s == 0 { return (l, l, l) }
        func hue2rgb(_ p: Double, _ q: Double, _ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6 }
            return p
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        return (hue2rgb(p, q, h + 1.0 / 3.0), hue2rgb(p, q, h), hue2rgb(p, q, h - 1.0 / 3.0))
    }

    private static let namedColors: [String: (Int, Int, Int, Double)] = [
        "black": (0, 0, 0, 1), "white": (255, 255, 255, 1), "red": (255, 0, 0, 1),
        "green": (0, 128, 0, 1), "blue": (0, 0, 255, 1), "yellow": (255, 255, 0, 1),
        "orange": (255, 165, 0, 1), "purple": (128, 0, 128, 1), "pink": (255, 192, 203, 1),
        "gray": (128, 128, 128, 1), "grey": (128, 128, 128, 1), "cyan": (0, 255, 255, 1),
        "magenta": (255, 0, 255, 1), "brown": (165, 42, 42, 1), "teal": (0, 128, 128, 1),
        "navy": (0, 0, 128, 1), "lime": (0, 255, 0, 1), "maroon": (128, 0, 0, 1),
        "olive": (128, 128, 0, 1), "silver": (192, 192, 192, 1), "aqua": (0, 255, 255, 1),
        "fuchsia": (255, 0, 255, 1), "transparent": (0, 0, 0, 0)
    ]
}
