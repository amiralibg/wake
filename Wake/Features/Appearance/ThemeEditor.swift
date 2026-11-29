import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Floats the theme editor at the bottom of the window, over the live trail, so every
/// change shows on the real window as you make it.
struct ThemeEditorOverlay: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        ZStack(alignment: .bottom) {
            if browser.isThemeEditorOpen {
                ThemeEditor()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.chrome, value: browser.isThemeEditorOpen)
    }
}

/// The parts of the window you can point at, each with its own controls.
enum ThemePart: String, CaseIterable, Identifiable {
    case accent, background, islands, pages, motion
    var id: Self { self }

    var title: String {
        switch self {
        case .accent: "Accent"
        case .background: "Background"
        case .islands: "Islands"
        case .pages: "Pages"
        case .motion: "Motion"
        }
    }

    var paints: String {
        switch self {
        case .accent: "Buttons, links, the focused page, the progress bar"
        case .background: "The window behind and between the pages"
        case .islands: "The toolbar, the palette, menus and panels"
        case .pages: "How each page sits in the trail"
        case .motion: "How columns, the Deck and panels move"
        }
    }

    var symbol: String {
        switch self {
        case .accent: "paintbrush.pointed"
        case .background: "square.3.layers.3d.bottom.filled"
        case .islands: "capsule.on.rectangle"
        case .pages: "rectangle.split.2x1"
        case .motion: "wind"
        }
    }
}

/// "Point at it": a miniature of your own window. Hover a part to see its name, click
/// it to edit it on the right, or drag its handles right in the picture (page corners,
/// the gap between pages). Light, dark or matching the Mac sits above; themes caught
/// from your wallpaper, a page or a photo sit below.
struct ThemeEditor: View {
    @Environment(AppearanceSettings.self) private var appearance
    @Environment(BrowserModel.self) private var browser
    @State private var part: ThemePart = .accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 10) {
                    ThemeMiniWindow(part: $part)
                        .frame(height: 316)
                    ModeSwitch()
                }
                .frame(minWidth: 340, maxWidth: 430)
                PartList(part: $part)
                    .frame(width: 320, height: 368)
            }
            CatchRow()
        }
        .padding(18)
        .frame(maxWidth: 800)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6), in: .rect(cornerRadius: 24, style: .continuous))
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous), vibrantContent: false)
        .shadow(color: .black.opacity(0.3), radius: 34, y: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme editor")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "paintpalette")
                .foregroundStyle(.tint)
            Text("Theme")
                .font(.system(size: 16, weight: .semibold))
            Text(appearance.preset?.label ?? "Your own")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            Spacer()
            Menu("Start From") {
                ForEach(ThemePreset.allCases) { preset in
                    Button(preset.label) { withAnimation(.smooth) { appearance.apply(preset) } }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .controlSize(.small)
            Button("Done") { browser.hideThemeEditor() }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// "Surprise me": a random but good-looking combination. Light/dark stays yours.
@MainActor
enum ThemeDice {
    static func roll(_ appearance: AppearanceSettings) {
        let hue = Double.random(in: 0..<1)
        let sky = RGB(h: hue, s: .random(in: 0.5...0.8), v: .random(in: 0.78...0.95))
        appearance.customAccentHex = sky.hex
        switch Int.random(in: 0..<4) {
        case 0:
            appearance.seaHex = []
            appearance.backdrop = .glass
        case 1:
            appearance.seaHex = [RGB(h: hue + 0.05, s: 0.55, v: 0.42).hex, RGB(h: hue - 0.06, s: 0.6, v: 0.2).hex]
            appearance.backdrop = .gradient
        case 2:
            appearance.seaHex = [RGB(h: hue + 0.5, s: 0.35, v: 0.5).hex, RGB(h: hue, s: 0.5, v: 0.25).hex]
            appearance.backdrop = .gradient
        default:
            appearance.seaHex = [RGB(h: hue, s: 0.4, v: 0.5).hex]
            appearance.backdrop = .tinted
        }
        appearance.islandStyle = IslandStyle.available.randomElement() ?? .frosted
        appearance.glassOpacity = .random(in: 0.2...0.75)
        appearance.cornerRadius = [0, 8, 12, 18].randomElement()!
        appearance.gap = [0, 8, 14, 24].randomElement()!
        appearance.cardStyle = CardStyle.allCases.randomElement()!
        appearance.grain = [0, 0, 0.25, 0.45].randomElement()!
    }
}

// MARK: - Catch

private enum CatchSource: String, CaseIterable, Identifiable {
    case wallpaper, page, photo, eyedropper
    var id: Self { self }

    var label: String {
        switch self {
        case .wallpaper: "Your wallpaper"
        case .page: "This page"
        case .photo: "A photo…"
        case .eyedropper: "A colour on screen…"
        }
    }

    var symbol: String {
        switch self {
        case .wallpaper: "photo.on.rectangle"
        case .page: "doc.richtext"
        case .photo: "photo"
        case .eyedropper: "eyedropper"
        }
    }
}

private struct CatchRow: View {
    @Environment(AppearanceSettings.self) private var appearance
    @Environment(BrowserModel.self) private var browser
    @State private var source: CatchSource?
    @State private var palette: [RGB] = []
    @State private var seed = 0
    @State private var suggestions: [ThemeSuggestion] = []
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(CatchSource.allCases) { option in
                    Button { Task { await catchFrom(option) } } label: {
                        Label(option.label, systemImage: option.symbol)
                    }
                    .disabled(option == .page && browser.webPage == nil)
                }
            } label: {
                Label("Ideas from \((source ?? .wallpaper).label.lowercased())", systemImage: (source ?? .wallpaper).symbol)
                    .font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Where to take colours from: your wallpaper, the page you're on, a photo or any colour on screen")
            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 6) {
                    ForEach(suggestions) { suggestion in
                        SuggestionCard(suggestion: suggestion, isSelected: suggestion.matches(appearance)) {
                            withAnimation(.smooth) { suggestion.apply(to: appearance) }
                        }
                    }
                }
                .transition(.opacity)
            }
            Button {
                seed += 1
                withAnimation(.snappy) { suggestions = ThemeCatcher.suggestions(from: palette, seed: seed) }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .controlSize(.small)
            .disabled(palette.count < 2)
            .help("More ideas from the same colours")
            Divider().frame(height: 28)
            Button {
                withAnimation(.smooth(duration: 0.6)) { ThemeDice.roll(appearance) }
            } label: {
                Label("Surprise Me", systemImage: "dice")
            }
            .controlSize(.small)
            .help("A whole new look; press again for another")
        }
        .padding(10)
        .background(.primary.opacity(0.04), in: .rect(cornerRadius: 14, style: .continuous))
        .task { await catchFrom(.wallpaper) }
    }

    private func catchFrom(_ option: CatchSource) async {
        problem = nil
        let image: NSImage?
        switch option {
        case .wallpaper:
            image = ThemeCatcher.wallpaper(for: browser.window?.screen)
            if image == nil { problem = "Your wallpaper changes by itself or comes from a folder, so there's no one picture to catch from. Try a photo or the eyedropper." }
        case .page:
            image = try? await browser.webPage?.webView.takeSnapshot(configuration: nil)
            if image == nil { problem = "Couldn't take a picture of this page." }
        case .photo:
            image = await pickPhoto()
            if image == nil { return }
        case .eyedropper:
            guard let picked = await sampleColour() else { return }
            source = option
            // One colour: build neighbours around it so there's something to choose.
            palette = [picked, picked.adjusted(saturation: -0.15, brightness: -0.3), RGB(h: picked.hsb.h + 0.08, s: picked.hsb.s, v: picked.hsb.v), picked.adjusted(saturation: -0.3, brightness: 0.25)]
            seed = 0
            withAnimation(.snappy) { suggestions = ThemeCatcher.suggestions(from: palette) }
            return
        }
        source = option
        guard let image else { return }
        let found = ThemeCatcher.palette(of: image)
        palette = found
        seed = 0
        withAnimation(.snappy) { suggestions = ThemeCatcher.suggestions(from: found) }
        if found.isEmpty { problem = "No colours found in that picture." }
    }

    private func pickPhoto() async -> NSImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Catch Colours"
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        return NSImage(contentsOf: url)
    }

    private func sampleColour() async -> RGB? {
        await withCheckedContinuation { done in
            NSColorSampler().show { color in done.resume(returning: color.map(RGB.init)) }
        }
    }
}

private struct SuggestionCard: View {
    let suggestion: ThemeSuggestion
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: backdrop, startPoint: .topLeading, endPoint: .bottomTrailing)
                // A tiny window: two pages on the sea.
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3).fill(page.opacity(0.92))
                    RoundedRectangle(cornerRadius: 3).fill(page.opacity(0.5))
                }
                .frame(height: 10)
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 5)
                HStack(spacing: 5) {
                    Circle().fill(suggestion.sky.color).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                    Text(suggestion.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isLight ? Color.black.opacity(0.8) : .white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.top, 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 0.5))
            .padding(2)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isSelected ? Color.primary : .clear, lineWidth: 2))
            .scaleEffect(isHovered ? 1.03 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.hover, value: isHovered)
        .help(help)
        .accessibilityLabel(suggestion.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var backdrop: [Color] {
        if suggestion.sea.isEmpty { return [suggestion.sky.color.opacity(0.5), Color.gray.opacity(0.35)] }
        return suggestion.sea.count == 1 ? [suggestion.sea[0].color, suggestion.sea[0].color.opacity(0.6)] : suggestion.sea.map(\.color)
    }

    private var isLight: Bool {
        switch suggestion.theme {
        case .light: true
        case .dark: false
        case .auto: (suggestion.sea.first?.luminance ?? 0.3) > 0.45
        }
    }

    private var page: Color { suggestion.theme == .dark ? Color(white: 0.16) : .white }

    private var help: String {
        switch suggestion.theme {
        case .light: "\(suggestion.name): light"
        case .dark: "\(suggestion.name): dark"
        case .auto: "\(suggestion.name): follows your Mac"
        }
    }
}


// MARK: - Shared controls

struct Swatch: View {
    let fill: AnyShapeStyle
    let isSelected: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(fill)
                .frame(width: 20, height: 20)
                .overlay(Circle().stroke(.primary.opacity(0.15), lineWidth: 0.5))
                .padding(3)
                .overlay(Circle().stroke(isSelected ? Color.primary : .clear, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A slider drawn as a wave that gets rougher as the value rises (for grain).
struct WaveSlider: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let knob = 10 + (w - 20) * value
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08)).frame(height: 8)
                Path { path in
                    let amplitude = 1 + 6 * value
                    let wavelength = 14 - 7 * value
                    path.move(to: CGPoint(x: 4, y: h / 2))
                    var x: CGFloat = 4
                    while x <= knob {
                        path.addLine(to: CGPoint(x: x, y: h / 2 + amplitude * sin(x / wavelength * 2 * .pi)))
                        x += 1
                    }
                }
                .stroke(.primary.opacity(0.5), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                Capsule()
                    .fill(.white)
                    .frame(width: 10, height: h)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                    .offset(x: knob - 5)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value = min(max((drag.location.x - 10) / (w - 20), 0), 1)
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Grain")
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.1 : -0.1), 0), 1)
        }
    }
}

struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.12)))
            var y: CGFloat = 4
            while y < size.height {
                var x: CGFloat = 4
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.18)))
                    x += 9
                }
                y += 9
            }
        }
        .allowsHitTesting(false)
    }
}

