import AppKit
import SwiftUI

/// The translucent glass the whole window is made of: a behind-window blur plus
/// a tint whose strength comes from the Glass setting, faded by Window transparency
/// so the desktop shows through.
struct WindowBackdrop: View {
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        ZStack {
            if appearance.backdrop == .solid {
                Color(nsColor: .windowBackgroundColor)
            } else {
                BehindWindowBlur(material: appearance.glass.windowMaterial)
                Color(nsColor: .windowBackgroundColor).opacity(appearance.glass.windowTint)
                switch appearance.backdrop {
                case .tinted:
                    (appearance.seaColors?.first ?? appearance.accentColor).opacity(appearance.seaColors == nil ? 0.16 : 0.3)
                case .gradient:
                    if let sea = appearance.seaColors {
                        // The theme editor's sea: a stronger wash in its own colours.
                        LinearGradient(colors: sea.count == 1 ? [sea[0], sea[0].opacity(0.55)] : sea,
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .opacity(0.62)
                    } else {
                        LinearGradient(
                            colors: [appearance.accentColor.opacity(0.28), appearance.accentColor.opacity(0.04), .clear],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    }
                case .glass, .solid:
                    EmptyView()
                }
            }
            if appearance.grain > 0 {
                Rectangle()
                    .fill(ImagePaint(image: GrainTile.image, scale: 1))
                    .blendMode(.overlay)
                    .opacity(appearance.grain * 0.35)
                    .allowsHitTesting(false)
            }
        }
        .opacity(1 - appearance.windowTransparency)
        .ignoresSafeArea()
        .animation(.smooth, value: appearance.glassOpacity)
        .animation(.smooth, value: appearance.windowTransparency)
        .animation(.smooth, value: appearance.backdrop)
        .animation(.smooth, value: appearance.accent)
        .animation(.smooth, value: appearance.customAccentHex)
        .animation(.smooth, value: appearance.seaHex)
        .animation(.smooth, value: appearance.grain)
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
