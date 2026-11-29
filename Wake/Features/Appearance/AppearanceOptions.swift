import AppKit
import SwiftUI

enum ThemePreference: String, CaseIterable, Identifiable {
    case light, dark, auto

    var id: Self { self }

    var label: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Auto"
        }
    }

    /// `nil` follows the system.
    var appearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .auto: nil
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case blue, purple, pink, orange, green, teal, graphite

    var id: Self { self }

    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .blue: Color(nsColor: .systemBlue)
        case .purple: Color(nsColor: .systemPurple)
        case .pink: Color(nsColor: .systemPink)
        case .orange: Color(nsColor: .systemOrange)
        case .green: Color(nsColor: .systemGreen)
        case .teal: Color(nsColor: .systemTeal)
        case .graphite: Color(nsColor: .systemGray)
        }
    }
}

/// Named stops on the glass opacity slider. The six looks pick one of these.
enum GlassStrength: String, CaseIterable, Identifiable {
    case subtle, balanced, clear

    var id: Self { self }

    var label: String { rawValue.capitalized }

    /// Where this preset sits on the opacity slider (0 = clearest, 1 = most opaque).
    var opacity: Double {
        switch self {
        case .subtle: 0.7
        case .balanced: 0.4
        case .clear: 0.1
        }
    }

    /// The preset at `opacity`, or nil when the slider sits between presets.
    static func matching(_ opacity: Double) -> GlassStrength? {
        allCases.first { abs($0.opacity - opacity) < 0.005 }
    }
}

/// What the glass opacity slider means for each kind of surface. The preset stops
/// reproduce the old three-step Glass setting exactly; values between them blend.
struct GlassLevel: Equatable {
    /// 0 = clearest, 1 = most opaque.
    var opacity: Double

    /// Material behind the whole window. AppKit has no "window glass" API, so the
    /// window itself stays a visual effect view on every macOS.
    var windowMaterial: NSVisualEffectView.Material {
        switch opacity {
        case 0.55...: .underWindowBackground
        case 0.25...: .sidebar
        default: .fullScreenUI
        }
    }

    /// Opacity of the window-background tint laid over the window blur.
    var windowTint: Double {
        Self.interpolate(opacity, [(0.1, 0), (0.4, 0.1), (0.7, 0.4), (1, 0.85)])
    }

    /// Material for frosted islands (and for every island before macOS 26).
    var frostedMaterial: Material {
        switch opacity {
        case 0.55...: .regularMaterial
        case 0.25...: .thinMaterial
        default: .ultraThinMaterial
        }
    }

    /// Extra window-colour tint over frosted islands, so the top of the slider
    /// reaches nearly opaque.
    var frostedTint: Double {
        Self.interpolate(opacity, [(0.7, 0), (1, 0.75)])
    }

    /// Liquid Glass uses the `.clear` variant below this.
    var usesClearLiquidGlass: Bool { opacity < 0.25 }

    /// Window-colour tint on `.regular` Liquid Glass.
    var liquidGlassTint: Double {
        Self.interpolate(opacity, [(0.4, 0), (0.7, 0.45), (1, 0.9)])
    }

    /// Piecewise-linear through `points` (sorted by x), flat beyond the ends.
    private static func interpolate(_ x: Double, _ points: [(Double, Double)]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.0 { return first.1 }
        if x >= last.0 { return last.1 }
        for (a, b) in zip(points, points.dropFirst()) where x <= b.0 {
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        return last.1
    }
}

/// What the floating islands (toolbar, palette, panels) are made of.
enum IslandStyle: String, CaseIterable, Identifiable {
    /// macOS 26 Liquid Glass: refracts what's behind and reacts to the pointer.
    case liquidGlass
    /// A plain blur with a hairline rim, as Wake looks before macOS 26.
    case frosted
    /// Opaque, no blur.
    case solid

    var id: Self { self }

    var label: String {
        switch self {
        case .liquidGlass: "Liquid Glass"
        case .frosted: "Frosted"
        case .solid: "Solid"
        }
    }

    var detail: String {
        switch self {
        case .liquidGlass: "Refracts what's behind it and reacts to the pointer."
        case .frosted: "A plain blur, without Liquid Glass."
        case .solid: "No transparency: easiest to read, lightest on the GPU."
        }
    }

    /// Liquid Glass needs macOS 26; before that the choice falls back to Frosted.
    static var available: [IslandStyle] {
        if #available(macOS 26.0, *) { allCases } else { [.frosted, .solid] }
    }
}

enum PageWidth: String, CaseIterable, Identifiable {
    case narrow, balanced, wide

    var id: Self { self }

    var label: String { rawValue.capitalized }

    /// How many columns share the window once several are open. A single column
    /// always fills the window; beyond this many, the trail scrolls.
    var columnsPerScreen: CGFloat {
        switch self {
        case .narrow: 3
        case .balanced: 2
        case .wide: 1.5
        }
    }
}

enum GapPreset: CGFloat, CaseIterable, Identifiable {
    case none = 0, tight = 8, balanced = 14, roomy = 24

    var id: Self { self }

    var label: String {
        switch self {
        case .none: "None"
        case .tight: "Tight"
        case .balanced: "Balanced"
        case .roomy: "Roomy"
        }
    }
}

enum CornerRadiusOption: CGFloat, CaseIterable, Identifiable {
    case square = 0, soft = 8, round = 12, pill = 18

    var id: Self { self }

    var label: String {
        switch self {
        case .square: "Square"
        case .soft: "Soft"
        case .round: "Round"
        case .pill: "Pill"
        }
    }
}

/// What fills the window behind and between the pages.
enum BackdropStyle: String, CaseIterable, Identifiable {
    /// The desktop, blurred (the Glass setting picks how much).
    case glass
    /// Glass tinted with the accent colour.
    case tinted
    /// Glass under a soft wash of the accent colour.
    case gradient
    /// No blur at all: an opaque window background. Cheapest for the GPU, since
    /// macOS doesn't re-blur the desktop behind the window.
    case solid

    var id: Self { self }

    var label: String {
        switch self {
        case .glass: "Glass"
        case .tinted: "Tinted"
        case .gradient: "Gradient"
        case .solid: "Solid"
        }
    }
}

/// How page cards sit on the backdrop and show focus.
enum CardStyle: String, CaseIterable, Identifiable {
    /// A soft shadow; the focused page's is deeper.
    case floating
    /// A hairline edge; the focused page gets an accent outline.
    case outlined
    /// No shadow or edge; the focused page gets an accent ring. Quietest, and
    /// suits a small gap.
    case flat

    var id: Self { self }

    var label: String {
        switch self {
        case .floating: "Floating"
        case .outlined: "Outlined"
        case .flat: "Flat"
        }
    }
}

/// A complete look in one choice. Picking one sets the pieces below it; changing a
/// piece afterwards makes it "Custom".
enum ThemePreset: String, CaseIterable, Identifiable {
    /// Wake's defaults.
    case wake, tide, graphite, paper, midnight, meadow

    var id: Self { self }

    var label: String { rawValue.capitalized }

    var theme: ThemePreference {
        switch self {
        case .wake, .tide, .meadow: .auto
        case .graphite, .midnight: .dark
        case .paper: .light
        }
    }

    var accent: AccentChoice {
        switch self {
        case .wake: .blue
        case .tide: .teal
        case .graphite: .graphite
        case .paper: .orange
        case .midnight: .purple
        case .meadow: .green
        }
    }

    var glass: GlassStrength {
        switch self {
        case .wake, .tide, .meadow: .balanced
        case .graphite, .paper: .subtle
        case .midnight: .clear
        }
    }

    var backdrop: BackdropStyle {
        switch self {
        case .wake: .glass
        case .tide: .gradient
        case .graphite: .solid
        case .paper: .solid
        case .midnight: .tinted
        case .meadow: .gradient
        }
    }

    var cardStyle: CardStyle {
        switch self {
        case .wake, .tide, .midnight, .meadow: .floating
        case .graphite: .flat
        case .paper: .outlined
        }
    }

    var gap: CGFloat {
        switch self {
        case .graphite: GapPreset.tight.rawValue
        case .paper: GapPreset.roomy.rawValue
        default: GapPreset.balanced.rawValue
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .graphite: CornerRadiusOption.soft.rawValue
        case .paper: CornerRadiusOption.soft.rawValue
        case .midnight: CornerRadiusOption.pill.rawValue
        default: CornerRadiusOption.round.rawValue
        }
    }
}

/// Buttons the toolbar's actions island can show, in their order there.
enum ToolbarButton: String, CaseIterable, Identifiable, Codable {
    case back, forward, reload, newColumn, find, saveMoment, popOut, history, share, zen

    var id: Self { self }

    var label: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .reload: "Reload"
        case .newColumn: "New Column"
        case .find: "Find"
        case .saveMoment: "Save Moment"
        case .popOut: "Pop Out"
        case .history: "History"
        case .share: "Share"
        case .zen: "Zen"
        }
    }

    var symbol: String {
        switch self {
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .reload: "arrow.clockwise"
        case .newColumn: "plus"
        case .find: "text.magnifyingglass"
        case .saveMoment: "bookmark"
        case .popOut: "square.on.square"
        case .history: "clock"
        case .share: "square.and.arrow.up"
        case .zen: "arrow.up.left.and.arrow.down.right"
        }
    }

    static let defaults: [ToolbarButton] = [.newColumn, .saveMoment, .popOut, .share, .zen]
}
