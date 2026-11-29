import SwiftUI

/// The practice thread's first step: everything dims except the address bar, and a
/// card says what to press. It waits for you (no Next button); it goes away when the
/// palette opens and comes back if you close it without opening anything.
struct Spotlight: View {
    nonisolated static let space = "wakeWindow"

    @Environment(BrowserModel.self) private var browser
    @State private var guide = LearnGuide.shared

    var body: some View {
        ZStack {
            if isShowing {
                let hole = browser.addressFrame.insetBy(dx: -8, dy: -7)
                GeometryReader { proxy in
                    let shape = SpotlightShape(hole: hole, radius: hole.height / 2)
                    shape
                        .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                        .contentShape(shape, eoFill: true)
                        .onTapGesture {}
                    Capsule()
                        .stroke(.white, lineWidth: 2)
                        .frame(width: hole.width, height: hole.height)
                        .position(x: hole.midX, y: hole.midY)
                        .shadow(color: .white.opacity(0.5), radius: 8)
                        .allowsHitTesting(false)
                    SpotlightCard(onSkip: { withAnimation(.chrome) { guide.isSpotlightDismissed = true } })
                        .frame(width: 340)
                        .position(x: min(max(hole.midX, 186), proxy.size.width - 186), y: hole.maxY + 96)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: isShowing)
    }

    private var isShowing: Bool {
        guide.isActive && !guide.isSpotlightDismissed && !guide.done.contains(.openPage)
            && browser.isOnPracticeThread && browser.addressFrame != .zero
            && !browser.isPaletteOpen && !browser.isDeckOpen && !browser.isSettingsOpen
            && !browser.isThemeEditorOpen && !browser.isMomentsOpen && !browser.isZen
    }
}

private struct SpotlightShape: Shape {
    let hole: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}

private struct SpotlightCard: View {
    let onSkip: () -> Void
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var paletteKeys: String { ShortcutStore.shared.combo(for: .commandPalette)?.display ?? "⌘K" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("STEP 1")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Text("Go anywhere from here")
                .font(.system(size: 17, weight: .semibold))
            (Text("Press ") + Text(paletteKeys).bold().foregroundStyle(.primary)
                + Text(" or click the address bar, type a site or a question, then ") + Text("↩").bold().foregroundStyle(.primary)
                + Text("."))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.tint)
                        .frame(width: 7, height: 7)
                        .scaleEffect(pulse ? 1.4 : 0.8)
                        .opacity(pulse ? 0.5 : 1)
                    Text("Waiting for you…")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tint)
                }
                Spacer()
                Button("Skip", action: onSkip)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .top) {
            // Points up at the address bar.
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(45))
                .offset(y: -6)
        }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step 1: press Command K or click the address bar, type a site, then Return")
    }
}
