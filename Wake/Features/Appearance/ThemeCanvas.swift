import SwiftUI

// MARK: - Light, dark, match

/// Light, dark or following the Mac, under the preview it changes.
struct ModeSwitch: View {
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        HStack(spacing: 3) {
            ForEach([ThemePreference.light, .dark, .auto]) { theme in
                let isOn = appearance.theme == theme
                Button {
                    withAnimation(.smooth(duration: 0.5)) { appearance.theme = theme }
                } label: {
                    Label(title(theme), systemImage: symbol(theme))
                        .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? .primary : .secondary)
                        .symbolEffect(.bounce, value: isOn)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(isOn ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 11, style: .continuous))
    }

    private func title(_ theme: ThemePreference) -> String {
        switch theme {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Match Mac"
        }
    }

    private func symbol(_ theme: ThemePreference) -> String {
        switch theme {
        case .light: "sun.max.fill"
        case .dark: "moon.stars.fill"
        case .auto: "circle.lefthalf.filled"
        }
    }
}

// MARK: - The miniature window

/// Your window in small, drawn from the real settings. Each part is a target: hover
/// for its name, click to edit it. Pages have handles: drag a corner to round it,
/// drag between them to change the gap.
struct ThemeMiniWindow: View {
    @Binding var part: ThemePart
    @Environment(AppearanceSettings.self) private var appearance
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: ThemePart?
    /// What a handle drag is changing, shown in a bubble while it lasts.
    @State private var dragNote: String?
    @State private var radiusAtStart: CGFloat?
    @State private var gapAtStart: CGFloat?

    /// Settings are drawn at this scale.
    private let scale: CGFloat = 0.75
    private let inset: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let gap = appearance.gap * scale
            let top = inset + 26 + 10
            let pageHeight = size.height - top - inset
            let usable = size.width - inset * 2 - gap
            let first = usable * 0.58
            let radius = appearance.cornerRadius * scale

            ZStack(alignment: .topLeading) {
                backdrop
                    .target(.background, part: $part, hovered: $hovered)

                islands(width: size.width)
                    .offset(x: inset, y: inset)

                page(focused: true, radius: radius)
                    .frame(width: first, height: pageHeight)
                    .overlay(alignment: .topLeading) { accentBits.padding(14) }
                    .offset(x: inset, y: top)

                page(focused: false, radius: radius)
                    .frame(width: usable - first, height: pageHeight)
                    .offset(x: inset + first + gap, y: top)

                cornerHandle(radius: radius)
                    .position(x: inset + first - max(radius * 0.3, 3), y: top + pageHeight - max(radius * 0.3, 3))

                gapHandle
                    .frame(width: max(gap, 10), height: pageHeight * 0.5)
                    .position(x: inset + first + gap / 2, y: top + pageHeight / 2)

                labels(size: size, first: first, top: top)

                if let dragNote {
                    Text(dragNote)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(.white, in: Capsule())
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        .position(x: size.width / 2, y: size.height - 26)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.primary.opacity(0.14), lineWidth: 0.5))
        .animation(.smooth(duration: 0.35), value: appearance.backdrop)
        .animation(.smooth(duration: 0.35), value: appearance.seaHex)
        .animation(.smooth(duration: 0.35), value: appearance.cardStyle)
        .animation(.snappy, value: dragNote)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of your window")
    }

    // MARK: Parts

    private var dark: Bool { scheme == .dark }

    @ViewBuilder private var backdrop: some View {
        ZStack {
            // The desktop, where the window lets it through.
            LinearGradient(colors: [Color(red: 0.35, green: 0.45, blue: 0.62), Color(red: 0.7, green: 0.5, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
            DotGrid().opacity(0.6)
            Group {
                if appearance.backdrop == .solid {
                    dark ? Color(white: 0.12) : Color(white: 0.94)
                } else {
                    ZStack {
                        (dark ? Color(white: 0.12) : Color(white: 0.92)).opacity(0.55 + appearance.glassOpacity * 0.4)
                        switch appearance.backdrop {
                        case .tinted:
                            (appearance.seaColors?.first ?? appearance.accentColor).opacity(appearance.seaColors == nil ? 0.2 : 0.4)
                        case .gradient:
                            if let sea = appearance.seaColors {
                                LinearGradient(colors: sea.count == 1 ? [sea[0], sea[0].opacity(0.55)] : sea, startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .opacity(0.7)
                            } else {
                                LinearGradient(colors: [appearance.accentColor.opacity(0.35), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                            }
                        case .glass, .solid:
                            EmptyView()
                        }
                    }
                }
            }
            .opacity(1 - appearance.windowTransparency)
            if appearance.grain > 0 {
                Rectangle()
                    .fill(ImagePaint(image: GrainTile.image, scale: 0.5))
                    .blendMode(.overlay)
                    .opacity(appearance.grain * 0.5)
            }
        }
    }

    private func islands(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            island.frame(width: 64)
            Spacer(minLength: 18)
            island.frame(width: width * 0.34)
            Spacer(minLength: 18)
            island.frame(width: 50)
        }
        .frame(width: width - inset * 2, height: 26)
        .target(.islands, part: $part, hovered: $hovered)
    }

    @ViewBuilder private var island: some View {
        let shape = Capsule()
        switch appearance.effectiveIslandStyle {
        case .solid:
            shape.fill(dark ? Color(white: 0.2) : .white)
                .overlay(shape.stroke(.primary.opacity(0.12), lineWidth: 0.5))
        case .frosted, .liquidGlass:
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill((dark ? Color(white: 0.2) : .white).opacity(appearance.glassOpacity * 0.7)))
                .overlay(shape.stroke(.white.opacity(appearance.effectiveIslandStyle == .liquidGlass ? 0.55 : 0.3), lineWidth: 0.7))
                .overlay(alignment: .top) {
                    // Liquid Glass's bright rim.
                    if appearance.effectiveIslandStyle == .liquidGlass {
                        shape.stroke(.linearGradient(colors: [.white.opacity(0.8), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                    }
                }
        }
    }

    private func page(focused: Bool, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape
            .fill(dark ? Color(white: focused ? 0.18 : 0.16) : Color(white: focused ? 1 : 0.98))
            .overlay {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(0..<5, id: \.self) { line in
                        Capsule().fill(.primary.opacity(0.08)).frame(width: line == 0 ? 60 : nil, height: 5)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, focused ? 48 : 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .overlay {
                switch appearance.cardStyle {
                case .floating: EmptyView()
                case .outlined: shape.stroke(focused ? AnyShapeStyle(appearance.accentColor) : AnyShapeStyle(.primary.opacity(0.15)), lineWidth: focused ? 1.5 : 0.7)
                case .flat: if focused { shape.stroke(appearance.accentColor, lineWidth: 2) }
                }
            }
            .shadow(color: .black.opacity(appearance.cardStyle == .floating ? (focused ? 0.3 : 0.15) : 0), radius: focused ? 10 : 5, y: 4)
            .target(.pages, part: $part, hovered: $hovered)
    }

    /// A button and a link, in the accent: the things it paints.
    private var accentBits: some View {
        HStack(spacing: 6) {
            Capsule().fill(appearance.accentColor).frame(width: 46, height: 14)
                .overlay(Text("Aa").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
            Capsule().fill(appearance.accentColor.opacity(0.7)).frame(width: 40, height: 3)
        }
        .padding(4)
        .contentShape(.rect)
        .target(.accent, part: $part, hovered: $hovered)
    }

    // MARK: Handles

    private func cornerHandle(radius: CGFloat) -> some View {
        Circle()
            .fill(.white)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(appearance.accentColor, lineWidth: 2))
            .shadow(color: .black.opacity(0.3), radius: 2)
            .frame(width: 26, height: 26)
            .contentShape(Circle())
            .opacity(part == .pages || hovered == .pages || radiusAtStart != nil ? 1 : 0.0001)
            .onHover { inside in inside ? NSCursor.crosshair.push() : NSCursor.pop() }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = radiusAtStart ?? appearance.cornerRadius
                        if radiusAtStart == nil { radiusAtStart = start; part = .pages }
                        // Dragging in towards the page rounds it.
                        let pull = -(value.translation.width + value.translation.height) / 2 / scale
                        appearance.cornerRadius = min(max((start + pull).rounded(), 0), 24)
                        dragNote = "Corners \(Int(appearance.cornerRadius))"
                    }
                    .onEnded { _ in
                        radiusAtStart = nil
                        dragNote = nil
                    }
            )
            .help("Drag to round the page corners")
            .accessibilityLabel("Page corners")
            .accessibilityValue("\(Int(appearance.cornerRadius))")
    }

    private var gapHandle: some View {
        Capsule()
            .fill(.white)
            .frame(width: 4, height: 30)
            .shadow(color: .black.opacity(0.3), radius: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .opacity(part == .pages || hovered == .pages || gapAtStart != nil ? 1 : 0.0001)
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = gapAtStart ?? appearance.gap
                        if gapAtStart == nil { gapAtStart = start; part = .pages }
                        appearance.gap = min(max((start + value.translation.width / scale).rounded(), 0), 32)
                        dragNote = appearance.gap == 0 ? "No gap" : "Gap \(Int(appearance.gap))"
                    }
                    .onEnded { _ in
                        gapAtStart = nil
                        dragNote = nil
                    }
            )
            .help("Drag to change the space between pages")
            .accessibilityLabel("Gap between pages")
            .accessibilityValue("\(Int(appearance.gap))")
    }

    // MARK: Labels

    /// Names on hover, so the picture explains itself.
    private func labels(size: CGSize, first: CGFloat, top: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let shown = hovered, dragNote == nil {
                PartChip(part: shown)
                    .position(position(of: shown, size: size, first: first, top: top))
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.snappy(duration: 0.2), value: hovered)
    }

    private func position(of part: ThemePart, size: CGSize, first: CGFloat, top: CGFloat) -> CGPoint {
        switch part {
        case .islands: CGPoint(x: size.width / 2, y: inset + 46)
        case .accent: CGPoint(x: inset + 70, y: top + 48)
        case .pages: CGPoint(x: inset + first / 2, y: size.height - 30)
        case .background, .motion: CGPoint(x: size.width - 60, y: size.height - 14)
        }
    }
}

private struct PartChip: View {
    let part: ThemePart

    var body: some View {
        Text(part.title)
            .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.black)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.white, in: .rect(cornerRadius: 7, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }
}

private extension View {
    /// Makes a piece of the miniature point at a part: hover names it, click picks it,
    /// and the picked part wears a dashed accent outline.
    func target(_ target: ThemePart, part: Binding<ThemePart>, hovered: Binding<ThemePart?>) -> some View {
        modifier(TargetModifier(target: target, part: part, hovered: hovered))
    }
}

private struct TargetModifier: ViewModifier {
    let target: ThemePart
    @Binding var part: ThemePart
    @Binding var hovered: ThemePart?

    func body(content: Content) -> some View {
        content
            .overlay {
                if part == target || hovered == target {
                    RoundedRectangle(cornerRadius: target == .islands ? 14 : 8, style: .continuous)
                        .strokeBorder(
                            part == target ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.8)),
                            style: StrokeStyle(lineWidth: 1.5, dash: part == target ? [] : [4, 3])
                        )
                        .padding(target == .background ? 3 : -3)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
            .onHover { inside in
                if inside { hovered = target } else if hovered == target { hovered = nil }
            }
            .onTapGesture { withAnimation(.snappy) { part = target } }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Edit \(target.title)") { part = target }
    }
}
