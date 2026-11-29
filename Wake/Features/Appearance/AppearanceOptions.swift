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

enum GlassStrength: String, CaseIterable, Identifiable {
    case subtle, balanced, clear

    var id: Self { self }

    var label: String { rawValue.capitalized }

    /// Material behind the whole window (pre-Liquid Glass and Liquid Glass alike;
    /// AppKit has no "window glass" API, so the window itself stays a visual effect view).
    var windowMaterial: NSVisualEffectView.Material {
        switch self {
        case .subtle: .underWindowBackground
        case .balanced: .sidebar
        case .clear: .fullScreenUI
        }
    }

    /// Opacity of the window-background tint laid over the blur.
    var windowTint: Double {
        switch self {
        case .subtle: 0.4
        case .balanced: 0.1
        case .clear: 0.0
        }
    }

    /// Material for capsules when Liquid Glass (macOS 26) is unavailable.
    var fallbackMaterial: Material {
        switch self {
        case .subtle: .regularMaterial
        case .balanced: .thinMaterial
        case .clear: .ultraThinMaterial
        }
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
