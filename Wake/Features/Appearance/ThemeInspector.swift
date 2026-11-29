import AppKit
import SwiftUI

/// The right side of the theme editor: every part of the window as a row with what
/// it's set to now. Click a row (or the part in the picture) and its controls open
/// in place. Each value has a control shaped like what it changes (a colour disc, a
/// tube of water, glass chips over a pattern), and every change lands on the real
/// window at once.
struct PartList: View {
    @Binding var part: ThemePart
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(ThemePart.allCases) { item in
                        row(item).id(item)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: part) { _, new in
                withAnimation(.snappy) { proxy.scrollTo(new, anchor: .top) }
            }
        }
    }

    private func row(_ item: ThemePart) -> some View {
        let isOpen = part == item
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.3)) { part = item }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isOpen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(summary(item))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 6)
                    if item == .accent {
                        Circle().fill(appearance.accentColor).frame(width: 12, height: 12)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(item.paints)
            .accessibilityValue(summary(item))
            .accessibilityAddTraits(isOpen ? .isSelected : [])

            if isOpen {
                controls(item)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(isOpen ? Color.primary.opacity(0.05) : .clear, in: .rect(cornerRadius: 12, style: .continuous))
        .clipped()
    }

    @ViewBuilder private func controls(_ item: ThemePart) -> some View {
        switch item {
        case .accent: AccentControls()
        case .background: BackgroundControls()
        case .islands: IslandControls()
        case .pages: PageControls()
        case .motion: MotionControls()
        }
    }

    /// What the part is set to, in a few words.
    private func summary(_ item: ThemePart) -> String {
        switch item {
        case .accent:
            return appearance.customAccentHex == nil ? appearance.accent.label : "Your own colour"
        case .background:
            var parts = [appearance.backdrop.label]
            if appearance.windowTransparency > 0.01 { parts.append("\(Int((appearance.windowTransparency * 100).rounded()))% see-through") }
            if appearance.grain > 0.01 { parts.append("grain") }
            return parts.joined(separator: " · ")
        case .islands:
            return "\(appearance.effectiveIslandStyle.label) · \(appearance.glassOpacity < 0.25 ? "light frost" : appearance.glassOpacity < 0.55 ? "medium frost" : "heavy frost")"
        case .pages:
            return "\(appearance.cardStyle.label) · corners \(Int(appearance.cornerRadius)) · gap \(Int(appearance.gap))"
        case .motion:
            return appearance.motion.label
        }
    }
}

private struct ControlLabel: View {
    let title: String
    var value: String?

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
    }
}

// MARK: - Accent

private struct AccentControls: View {
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ColorDisc()
                .frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 4), spacing: 6) {
                    ForEach(AccentChoice.allCases) { accent in
                        Swatch(fill: AnyShapeStyle(accent.color), isSelected: appearance.isCurrent(accent), help: accent.label) {
                            withAnimation(.smooth) { appearance.choose(accent) }
                        }
                    }
                }
            }
        }
    }
}

/// Hue around the edge, softer towards the middle. Drag anywhere on it.
private struct ColorDisc: View {
    @Environment(AppearanceSettings.self) private var appearance
    @State private var isDragging = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = side / 2
            let (h, s, _) = RGB(NSColor(appearance.accentColor)).hsb
            let angle = h * 2 * .pi
            let knob = CGPoint(x: radius + cos(angle) * s * radius, y: radius + sin(angle) * s * radius)
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: (0...12).map { RGB(h: Double($0) / 12, s: 0.85, v: 0.92).color }, center: .center))
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(0.95), .white.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                Circle().stroke(.primary.opacity(0.12), lineWidth: 0.5)
                Circle()
                    .fill(appearance.accentColor)
                    .frame(width: isDragging ? 30 : 22, height: isDragging ? 30 : 22)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .position(knob)
                    .animation(.snappy(duration: 0.2), value: isDragging)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDragging = true
                        let dx = value.location.x - radius, dy = value.location.y - radius
                        var hue = atan2(dy, dx) / (2 * .pi)
                        if hue < 0 { hue += 1 }
                        let saturation = min(max(sqrt(dx * dx + dy * dy) / radius, 0.12), 1)
                        appearance.customAccentHex = RGB(h: hue, s: saturation * 0.9, v: 0.92).hex
                    }
                    .onEnded { _ in isDragging = false }
            )
            .onHover { inside in inside ? NSCursor.crosshair.push() : NSCursor.pop() }
        }
        .accessibilityElement()
        .accessibilityLabel("Accent colour")
        .accessibilityAdjustableAction { direction in
            let (h, s, v) = RGB(NSColor(appearance.accentColor)).hsb
            appearance.customAccentHex = RGB(h: h + (direction == .increment ? 0.04 : -0.04), s: max(s, 0.4), v: v).hex
        }
    }
}

// MARK: - Background

private struct BackgroundControls: View {
    @Environment(AppearanceSettings.self) private var appearance

    /// Ready-made colours; "From accent" is worked out from the accent.
    private static let seas: [(name: String, hex: [String])] = [
        ("Deep", ["#2c3466", "#151a36"]),
        ("Forest", ["#1d4a3a", "#0d1f1a"]),
        ("Ink", ["#26262c", "#111114"]),
        ("Sand", ["#eadcc0", "#c9a36a"]),
        ("Rose", ["#e9a2a0", "#7c6aa8"]),
    ]

    var body: some View {
        @Bindable var appearance = appearance
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(BackdropStyle.allCases) { style in
                    StyleTile(style: style, isSelected: appearance.backdrop == style) {
                        withAnimation(.smooth) { appearance.backdrop = style }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ControlLabel(title: "Colour")
                HStack(spacing: 5) {
                    Swatch(fill: AnyShapeStyle(appearance.accentColor.opacity(0.5)), isSelected: appearance.seaHex.isEmpty, help: "From the accent") {
                        withAnimation(.smooth) { appearance.seaHex = [] }
                    }
                    ForEach(Self.seas, id: \.name) { sea in
                        Swatch(fill: AnyShapeStyle(.linearGradient(colors: sea.hex.compactMap(Color.init(hex:)), startPoint: .top, endPoint: .bottom)),
                               isSelected: appearance.seaHex == sea.hex, help: sea.name) { setSea(sea.hex) }
                    }
                    ColorPicker("", selection: customSea, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 30)
                        .help("Any colour")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ControlLabel(title: "See-through", value: appearance.windowTransparency < 0.01 ? "Solid" : "\(Int((appearance.windowTransparency * 100).rounded()))%")
                WaterTube(value: $appearance.windowTransparency, maximum: AppearanceSettings.maxWindowTransparency)
                    .frame(height: 22)
            }
            VStack(alignment: .leading, spacing: 6) {
                ControlLabel(title: "Grain", value: appearance.grain < 0.01 ? "None" : "\(Int(appearance.grain * 100))%")
                WaveSlider(value: $appearance.grain)
                    .frame(height: 22)
            }
        }
    }

    private func setSea(_ hex: [String]) {
        withAnimation(.smooth) {
            appearance.seaHex = hex
            if appearance.backdrop == .glass || appearance.backdrop == .solid { appearance.backdrop = .gradient }
        }
    }

    private var customSea: Binding<Color> {
        Binding(
            get: { appearance.seaColors?.first ?? appearance.accentColor },
            set: { color in
                guard let top = color.hex else { return }
                setSea([top, RGB(hex: top)?.adjusted(brightness: -0.35).hex ?? top])
            }
        )
    }
}

private struct StyleTile: View {
    let style: BackdropStyle
    let isSelected: Bool
    let action: () -> Void
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.4, green: 0.5, blue: 0.68), Color(red: 0.72, green: 0.52, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    switch style {
                    case .glass: Rectangle().fill(.ultraThinMaterial)
                    case .tinted: Rectangle().fill(.ultraThinMaterial).overlay((appearance.seaColors?.first ?? appearance.accentColor).opacity(0.4))
                    case .gradient:
                        Rectangle().fill(.ultraThinMaterial)
                            .overlay(LinearGradient(colors: appearance.seaColors ?? [appearance.accentColor.opacity(0.6), .clear], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.75))
                    case .solid: Color(nsColor: .windowBackgroundColor)
                    }
                }
                .frame(height: 34)
                .clipShape(.rect(cornerRadius: 7, style: .continuous))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)), lineWidth: isSelected ? 2 : 0.5))
                Text(style.label)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A tube that fills with water as the window lets more desktop through; its surface
/// ripples while you drag.
private struct WaterTube: View {
    @Binding var value: Double
    let maximum: Double
    @State private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let level = CGFloat(value / maximum) * (w - 12) + 6
            TimelineView(.animation(paused: !isDragging || reduceMotion)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate * 6
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.07))
                    // Dots: the desktop, showing more as the water rises.
                    DotGrid().clipShape(Capsule()).opacity(0.5)
                    WaterShape(level: level, phase: phase, amplitude: isDragging ? 2.5 : 1)
                        .fill(.linearGradient(colors: [Color(red: 0.45, green: 0.75, blue: 0.95), Color(red: 0.2, green: 0.5, blue: 0.85)], startPoint: .top, endPoint: .bottom))
                        .clipShape(Capsule())
                    Capsule().stroke(.primary.opacity(0.15), lineWidth: 0.5)
                }
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        let f = min(max((drag.location.x - 6) / (w - 12), 0), 1)
                        value = (Double(f) * maximum / 0.05).rounded() * 0.05
                    }
                    .onEnded { _ in isDragging = false }
            )
            .frame(width: w, height: h)
        }
        .accessibilityElement()
        .accessibilityLabel("See-through")
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.05 : -0.05), 0), maximum)
        }
        .help("How much of the desktop shows through behind the pages")
    }
}

private struct WaterShape: Shape {
    let level: CGFloat
    let phase: Double
    let amplitude: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        // A wavy right edge: the water's surface, seen from the side.
        var y: CGFloat = 0
        while y <= rect.height {
            path.addLine(to: CGPoint(x: level + amplitude * sin(y / 3 + phase), y: y))
            y += 1
        }
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }
}

// MARK: - Islands

private struct IslandControls: View {
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        @Bindable var appearance = appearance
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(IslandStyle.available) { style in
                    MaterialChip(style: style, isSelected: appearance.islandStyle == style) {
                        withAnimation(.smooth) { appearance.islandStyle = style }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ControlLabel(title: "Frost", value: frostLabel)
                FrostSlider(value: $appearance.glassOpacity)
                    .frame(height: 22)
                    .disabled(appearance.effectiveIslandStyle == .solid && appearance.backdrop == .solid)
            }
        }
    }

    private var frostLabel: String {
        switch appearance.glassOpacity {
        case ..<0.25: "Clear"
        case ..<0.55: "Balanced"
        case ..<0.85: "Frosted"
        default: "Nearly solid"
        }
    }
}

/// Each island style drawn over the same busy pattern, so the difference in blur and
/// rim shows rather than being described.
private struct MaterialChip: View {
    let style: IslandStyle
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Stripes()
                    Group {
                        switch style {
                        case .liquidGlass:
                            Capsule().fill(.ultraThinMaterial.opacity(0.7))
                                .overlay(Capsule().stroke(.linearGradient(colors: [.white.opacity(0.9), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                        case .frosted:
                            Capsule().fill(.regularMaterial)
                                .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 0.5))
                        case .solid:
                            Capsule().fill(Color(nsColor: .windowBackgroundColor))
                        }
                    }
                    .frame(width: 58, height: 22)
                }
                .frame(height: 44)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)), lineWidth: isSelected ? 2 : 0.5))
                Text(style.label)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct Stripes: View {
    var body: some View {
        Canvas { context, size in
            let colors: [Color] = [.orange, .pink, .purple, .blue, .teal]
            var x: CGFloat = -size.height
            var index = 0
            while x < size.width {
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(path, with: .color(colors[index % colors.count]), lineWidth: 5)
                x += 9
                index += 1
            }
        }
    }
}

/// From clear glass to frosted: the track itself shows the range.
private struct FrostSlider: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack(alignment: .leading) {
                Stripes().clipShape(Capsule()).opacity(0.7)
                Capsule().fill(.linearGradient(colors: [.white.opacity(0), Color(nsColor: .windowBackgroundColor).opacity(0.95)], startPoint: .leading, endPoint: .trailing))
                Capsule().stroke(.primary.opacity(0.15), lineWidth: 0.5)
                Circle()
                    .fill(.white)
                    .frame(width: h + 2, height: h + 2)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: CGFloat(value) * (w - h) - 1)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value = Double(min(max((drag.location.x - h / 2) / (w - h), 0), 1))
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Frost")
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.1 : -0.1), 0), 1)
        }
    }
}

// MARK: - Pages

private struct PageControls: View {
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        @Bindable var appearance = appearance
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(CardStyle.allCases) { style in
                    CardTile(style: style, isSelected: appearance.cardStyle == style) {
                        withAnimation(.smooth) { appearance.cardStyle = style }
                    }
                }
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ControlLabel(title: "Corners", value: "\(Int(appearance.cornerRadius))")
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: appearance.cornerRadius * 0.6, style: .continuous)
                            .stroke(.tint, lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                        Slider(value: $appearance.cornerRadius, in: 0...24, step: 1)
                            .controlSize(.small)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ControlLabel(title: "Gap", value: "\(Int(appearance.gap))")
                    HStack(spacing: 8) {
                        HStack(spacing: appearance.gap * 0.3) {
                            RoundedRectangle(cornerRadius: 2).fill(.tint).frame(width: 7, height: 20)
                            RoundedRectangle(cornerRadius: 2).fill(.tint).frame(width: 7, height: 20)
                        }
                        .frame(width: 26)
                        Slider(value: $appearance.gap, in: 0...32, step: 1)
                            .controlSize(.small)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ControlLabel(title: "Pages per screen")
                HStack(spacing: 6) {
                    ForEach(PageWidth.allCases) { width in
                        WidthTile(width: width, isSelected: appearance.pageWidth == width) {
                            withAnimation(.smooth) { appearance.pageWidth = width }
                        }
                    }
                }
            }
        }
    }
}

private struct CardTile: View {
    let style: CardStyle
    let isSelected: Bool
    let action: () -> Void
    @Environment(AppearanceSettings.self) private var appearance

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Color.primary.opacity(0.06)
                    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
                    shape.fill(Color(nsColor: .textBackgroundColor))
                        .frame(width: 44, height: 26)
                        .overlay {
                            switch style {
                            case .floating: EmptyView()
                            case .outlined: shape.stroke(appearance.accentColor, lineWidth: 1.2)
                            case .flat: shape.stroke(appearance.accentColor, lineWidth: 2)
                            }
                        }
                        .shadow(color: .black.opacity(style == .floating ? 0.35 : 0), radius: 5, y: 3)
                }
                .frame(height: 40)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)), lineWidth: isSelected ? 2 : 0.5))
                Text(style.label)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct WidthTile: View {
    let width: PageWidth
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2) {
                // As many bars as columns share the screen.
                ForEach(0..<count, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.3)))
                        .frame(width: index == count - 1 && width == .wide ? 6 : 11, height: 16)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(.primary.opacity(isSelected ? 0.1 : 0.04), in: .rect(cornerRadius: 7, style: .continuous))
            .overlay(alignment: .bottom) {
                Text(width.label).font(.system(size: 9.5)).foregroundStyle(.secondary).offset(y: 14)
            }
            .padding(.bottom, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(width.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var count: Int {
        switch width {
        case .narrow: 3
        case .balanced: 2
        case .wide: 2
        }
    }
}

// MARK: - Motion

private struct MotionControls: View {
    @Environment(AppearanceSettings.self) private var appearance
    @State private var isAtEnd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A ball crossing a track with the chosen motion, again and again.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.06))
                    Circle()
                        .fill(.tint)
                        .frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .offset(x: isAtEnd ? proxy.size.width - 26 : 4)
                }
            }
            .frame(height: 30)
            .task(id: appearance.motion) {
                while !Task.isCancelled {
                    withAnimation(appearance.motion.spring(response: 0.45, damping: 0.72)) { isAtEnd.toggle() }
                    try? await Task.sleep(for: .seconds(1.3))
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(MotionStyle.allCases) { style in
                    Button { appearance.motion = style } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(style.label)
                                .font(.system(size: 12, weight: .semibold))
                            Text(detail(style))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.primary.opacity(appearance.motion == style ? 0.1 : 0.04), in: .rect(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(appearance.motion == style ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 1.5))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(appearance.motion == style ? .isSelected : [])
                }
            }
        }
    }

    private func detail(_ style: MotionStyle) -> String {
        switch style {
        case .snappy: "Quick, crisp"
        case .standard: "Wake's default"
        case .gentle: "Slower, softer"
        case .minimal: "Fades, no travel"
        }
    }
}
