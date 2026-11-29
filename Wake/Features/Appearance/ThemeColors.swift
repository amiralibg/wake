import AppKit
import SwiftUI

extension Color {
    /// `#rrggbb` (the `#` is optional); nil for anything else.
    init?(hex: String) {
        guard let rgb = RGB(hex: hex) else { return nil }
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    /// `#rrggbb` in sRGB, for storing a colour someone picked.
    var hex: String? {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return RGB(r: color.redComponent, g: color.greenComponent, b: color.blueComponent).hex
    }
}

/// A colour as plain numbers, for sampling images and mixing theme colours.
struct RGB: Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(r: Double((value >> 16) & 0xFF) / 255, g: Double((value >> 8) & 0xFF) / 255, b: Double(value & 0xFF) / 255)
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? color
        self.init(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
    }

    var hex: String {
        String(format: "#%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }

    /// Relative luminance (WCAG), 0 black to 1 white.
    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    var hsb: (h: Double, s: Double, v: Double) {
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            if maxC == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    init(h: Double, s: Double, v: Double) {
        let h6 = (h - floor(h)) * 6, i = floor(h6), f = h6 - i
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch Int(i) % 6 {
        case 0: self.init(r: v, g: t, b: p)
        case 1: self.init(r: q, g: v, b: p)
        case 2: self.init(r: p, g: v, b: t)
        case 3: self.init(r: p, g: q, b: v)
        case 4: self.init(r: t, g: p, b: v)
        default: self.init(r: v, g: p, b: q)
        }
    }

    /// The same hue with saturation and brightness moved (each clamped to 0…1).
    func adjusted(saturation: Double = 0, brightness: Double = 0) -> RGB {
        let (h, s, v) = hsb
        return RGB(h: h, s: min(max(s + saturation, 0), 1), v: min(max(v + brightness, 0), 1))
    }

    func distance(to other: RGB) -> Double {
        let dr = r - other.r, dg = g - other.g, db = b - other.b
        return (dr * dr * 2 + dg * dg * 4 + db * db * 3).squareRoot()
    }
}

/// A theme the editor's "Catch" row proposes: a sky (accent), a sea (backdrop) and
/// light or dark.
struct ThemeSuggestion: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var theme: ThemePreference
    var sky: RGB
    /// Empty: clear glass, no wash.
    var sea: [RGB]

    @MainActor func apply(to appearance: AppearanceSettings) {
        appearance.theme = theme
        appearance.customAccentHex = sky.hex
        appearance.seaHex = sea.map(\.hex)
        if sea.isEmpty {
            if appearance.backdrop == .gradient || appearance.backdrop == .tinted { appearance.backdrop = .glass }
        } else if appearance.backdrop != .tinted {
            appearance.backdrop = .gradient
        }
    }

    @MainActor func matches(_ appearance: AppearanceSettings) -> Bool {
        appearance.theme == theme && appearance.customAccentHex == sky.hex && appearance.seaHex == sea.map(\.hex)
    }
}

/// Pulls a few strong colours out of an image and turns them into themes.
enum ThemeCatcher {
    /// The image's main colours, most prominent first, merged when close.
    static func palette(of image: NSImage, count: Int = 6) -> [RGB] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let side = 40
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Bucket by 4 bits per channel, weighting colourful pixels up so a small bright
        // subject isn't drowned by a large grey sky. Sums stay unclamped (RGB clamps).
        var sums: [Int: (r: Double, g: Double, b: Double, w: Double)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 200 {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let key = (Int(pixels[i]) >> 4) << 8 | (Int(pixels[i + 1]) >> 4) << 4 | Int(pixels[i + 2]) >> 4
            let w = 1 + RGB(r: r, g: g, b: b).hsb.s * 2
            let old = sums[key] ?? (0, 0, 0, 0)
            sums[key] = (old.r + r * w, old.g + g * w, old.b + b * w, old.w + w)
        }
        let ranked = sums.values
            .map { (color: RGB(r: $0.r / $0.w, g: $0.g / $0.w, b: $0.b / $0.w), weight: $0.w) }
            .sorted { $0.weight > $1.weight }
        var picked: [RGB] = []
        for entry in ranked where picked.count < count {
            if picked.allSatisfy({ $0.distance(to: entry.color) > 0.28 }) { picked.append(entry.color) }
        }
        return picked
    }

    /// Four themes from a palette. `seed` rotates which colour leads, for Shuffle.
    static func suggestions(from palette: [RGB], seed: Int = 0) -> [ThemeSuggestion] {
        guard !palette.isEmpty else { return [] }
        let byColour = palette.sorted { $0.hsb.s * $0.hsb.v > $1.hsb.s * $1.hsb.v }
        let lead = byColour[seed % byColour.count]
        let second = byColour.count > 1 ? byColour[(seed + 1) % byColour.count] : lead.adjusted(brightness: -0.25)
        let darkest = palette.min { $0.luminance < $1.luminance } ?? lead
        let lightest = palette.max { $0.luminance < $1.luminance } ?? lead
        // An accent has to read as one on buttons: lift dull colours.
        let sky = lead.hsb.s < 0.35 ? lead.adjusted(saturation: 0.3, brightness: 0.1) : lead.adjusted(brightness: max(0, 0.55 - lead.hsb.v))
        let name = hueName(lead)
        return [
            ThemeSuggestion(name: name, theme: .auto, sky: sky, sea: [lead.adjusted(brightness: -0.15), second.adjusted(brightness: -0.3)]),
            ThemeSuggestion(name: "\(name) day", theme: .light, sky: sky.adjusted(brightness: -0.1),
                            sea: [lightest.adjusted(saturation: -0.1, brightness: 0.15), lead.adjusted(saturation: -0.2, brightness: 0.25)]),
            ThemeSuggestion(name: "\(name) night", theme: .dark, sky: sky.adjusted(saturation: 0.1, brightness: 0.1),
                            sea: [darkest.adjusted(brightness: -0.1), lead.adjusted(brightness: -0.55)]),
            ThemeSuggestion(name: "\(name) glass", theme: .auto, sky: second.hsb.s > 0.3 ? second : sky, sea: []),
        ]
    }

    /// A short, friendly name for a colour's hue.
    static func hueName(_ color: RGB) -> String {
        let (h, s, v) = color.hsb
        if s < 0.18 { return v > 0.7 ? "Mist" : v > 0.35 ? "Slate" : "Ink" }
        switch h * 360 {
        case ..<15, 345...: return "Ember"
        case ..<40: return v > 0.75 ? "Apricot" : "Rust"
        case ..<62: return s < 0.5 ? "Sand" : "Sun"
        case ..<95: return "Moss"
        case ..<160: return "Meadow"
        case ..<195: return "Lagoon"
        case ..<235: return "Tide"
        case ..<275: return "Dusk"
        case ..<315: return "Orchid"
        default: return "Rose"
        }
    }

    /// The desktop picture behind `screen`. Dynamic and folder wallpapers have no
    /// single file; then this is nil.
    static func wallpaper(for screen: NSScreen?) -> NSImage? {
        guard let screen = screen ?? NSScreen.main,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// A tile of fine noise for the backdrop's grain, made once.
enum GrainTile {
    static let image: Image = {
        let side = 96
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in stride(from: 0, to: bytes.count, by: 4) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8(truncatingIfNeeded: seed >> 56)
            bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v; bytes[i + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return Image(decorative: cg, scale: 2)
    }()
}
