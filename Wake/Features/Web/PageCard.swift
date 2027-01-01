import SwiftUI

/// A page floating on the window glass: just the live web view in a rounded card.
/// No header: a thin accent line shows loading, and a glass close button appears
/// only when the pointer reaches the card's top-right corner.
struct PageCard: View {
    @Environment(AppearanceSettings.self) private var appearance
    let page: BrowserPage
    var isFocused = true
    var onClose: (() -> Void)?

    @State private var showsClose = false

    var body: some View {
        let radius = appearance.cornerRadius
        PageWebView(page: page, cornerRadius: radius) { inCorner in
            withAnimation(.hover) { showsClose = inCorner }
        }
            .overlay { if let failure = page.failure { PageFailureView(failure: failure, page: page).clipShape(.rect(cornerRadius: radius, style: .continuous)) } }
            .overlay(alignment: .top) {
                LoadingLine(progress: page.progress, isLoading: page.isLoading)
                    .padding(.horizontal, radius)
            }
            .overlay(alignment: .topTrailing) {
                if let onClose, showsClose {
                    CloseColumnButton(action: onClose)
                        .padding(8)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomLeading) { LinkAddress(url: page.hoveredLink).padding(max(8, radius * 0.5)) }
            // The shadow is cast by a plain shape behind the card, not by the card:
            // shadowing the live web view makes Core Animation re-render the shadow
            // offscreen every time the page's pixels change (every scroll frame).
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowRadius * 0.65)
            }
            .overlay { edge(radius: radius) }
    }

    private var shadowOpacity: Double {
        switch appearance.cardStyle {
        case .floating: isFocused ? 0.24 : 0.08
        case .outlined: 0.06
        case .flat: 0
        }
    }

    private var shadowRadius: CGFloat {
        switch appearance.cardStyle {
        case .floating: isFocused ? 26 : 8
        case .outlined: 4
        case .flat: 0
        }
    }

    /// Outlined and flat cards show focus with the accent colour instead of a shadow.
    @ViewBuilder private func edge(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch appearance.cardStyle {
        case .floating:
            shape.stroke(.black.opacity(0.12), lineWidth: 0.5)
        case .outlined:
            shape.stroke(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.18)), lineWidth: isFocused ? 1.5 : 0.75)
        case .flat:
            if isFocused {
                shape.stroke(.tint.opacity(0.85), lineWidth: 2)
            }
        }
    }
}

private struct CloseColumnButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(Circle(), interactive: true)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .help("Close Column (⌘W)")
        .accessibilityLabel("Close column")
    }
}

/// A hairline of accent colour along the top edge while the page loads.
private struct LoadingLine: View {
    let progress: Double
    let isLoading: Bool

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.tint)
                .frame(width: max(8, proxy.size.width * progress))
                .shadow(color: .accentColor.opacity(0.6), radius: 3)
                .opacity(isLoading ? 1 : 0)
                .animation(.spring(duration: 0.35), value: progress)
                .animation(.easeOut(duration: 0.4).delay(isLoading ? 0 : 0.2), value: isLoading)
        }
        .frame(height: 2.5)
        .allowsHitTesting(false)
    }
}

/// Where the link under the pointer goes, in the page's bottom corner. It waits a
/// moment first, so crossing a page full of links shows nothing.
private struct LinkAddress: View {
    let url: URL?
    @State private var shown: URL?

    var body: some View {
        ZStack {
            if let shown {
                text(for: shown)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.6), in: Capsule())
                    .glassSurface(Capsule(), vibrantContent: false)
                    .frame(maxWidth: 480, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeOut(duration: 0.12), value: shown == nil)
        .task(id: url) {
            guard let url else {
                // Moving between two links close together keeps it up.
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { shown = nil }
                return
            }
            if shown == nil { try? await Task.sleep(for: .milliseconds(350)) }
            if !Task.isCancelled { shown = url }
        }
    }

    /// The site stands out from the rest: it's the part that says where you'd end up.
    private func text(for url: URL) -> Text {
        guard url.scheme?.hasPrefix("http") == true, let host = url.host() else {
            return Text(url.absoluteString.removingPercentEncoding ?? url.absoluteString).foregroundStyle(.secondary)
        }
        let place = PageFailure.place(url)
        let whole = url.absoluteString
        let rest = whole.range(of: host).map { String(whole[$0.upperBound...]) } ?? ""
        let port = url.port.map { ":\($0)" } ?? ""
        let path = rest.hasPrefix(port) ? String(rest.dropFirst(port.count)) : rest
        let readable = path == "/" ? "" : path.removingPercentEncoding ?? path
        return Text(place).fontWeight(.medium) + Text(readable).foregroundStyle(.secondary)
    }
}

private struct PageFailureView: View {
    let failure: PageFailure
    let page: BrowserPage

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: failure.symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            Text(failure.title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(failure.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            HStack(spacing: 8) {
                if page.canDismissFailure {
                    Button("Back to Page", action: page.dismissFailure)
                }
                Button("Try Again", action: page.reload)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding(.top, 6)
            if case .certificate(let host) = failure.kind {
                Button("Continue anyway") { page.trustCertificate(of: host) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .underline()
                    .help("Trusts this one certificate until you quit Wake")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: failure.kind) {
            guard failure.kind == .offline else { return }
            await Connection.backOnline(patience: .seconds(5 * pow(2, Double(min(page.offlineRetries, 6)))))
            if !Task.isCancelled { page.retryAfterOffline() }
        }
    }
}
