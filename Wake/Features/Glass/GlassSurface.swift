import SwiftUI

extension View {
    /// A floating island's surface, in the style Settings ▸ Appearance ▸ Islands picks:
    /// Liquid Glass (macOS 26+), a frosted material with a hairline rim, or solid.
    /// The Glass opacity slider sets how see-through the first two are.
    ///
    /// `vibrantContent`: Liquid Glass applies vibrancy to whatever is drawn inside it,
    /// which suits small controls but washes out large panels (their backgrounds and
    /// colours blend with what's behind). Panels pass `false` to keep the glass as a
    /// separate layer behind their content.
    func glassSurface<S: Shape>(_ shape: S, interactive: Bool = false, vibrantContent: Bool = true) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, vibrantContent: vibrantContent))
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    @Environment(AppearanceSettings.self) private var appearance
    let shape: S
    let interactive: Bool
    let vibrantContent: Bool

    func body(content: Content) -> some View {
        switch appearance.effectiveIslandStyle {
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                if vibrantContent {
                    content.glassEffect(liquidGlass, in: shape)
                } else {
                    content.background { Color.clear.glassEffect(liquidGlass, in: shape) }
                }
            } else {
                frosted(content)
            }
        case .frosted:
            frosted(content)
        case .solid:
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        }
    }

    private func frosted(_ content: Content) -> some View {
        let glass = appearance.glass
        return content
            .background {
                ZStack {
                    shape.fill(glass.frostedMaterial)
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(glass.frostedTint))
                }
            }
            .overlay(shape.stroke(.white.opacity(0.5), lineWidth: 0.5))
            .overlay(shape.stroke(.black.opacity(0.08), lineWidth: 0.5).padding(-0.5))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
    }

    @available(macOS 26.0, *)
    private var liquidGlass: Glass {
        let level = appearance.glass
        var glass: Glass = if level.usesClearLiquidGlass {
            .clear
        } else if level.liquidGlassTint > 0 {
            .regular.tint(Color(nsColor: .windowBackgroundColor).opacity(level.liquidGlassTint))
        } else {
            .regular
        }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
