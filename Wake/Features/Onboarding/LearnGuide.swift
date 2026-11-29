import Observation
import SwiftUI

/// "Learn Wake": after the welcome tour, a small island walks you through Wake by
/// doing it on the real window. Each lesson ticks itself off when you do the thing,
/// however you do it (shortcut, menu, mouse), so it teaches rather than quizzes.
@MainActor
@Observable
final class LearnGuide {
    static let shared = LearnGuide()

    enum Lesson: String, CaseIterable, Identifiable {
        case openPage, secondColumn, moveFocus, deck, newThread, saveMoment, resolveThread, theme

        var id: Self { self }

        var title: String {
            switch self {
            case .openPage: "Open a page"
            case .secondColumn: "Open a second column"
            case .moveFocus: "Move between columns"
            case .deck: "Find everything in the Deck"
            case .newThread: "Start a new thread"
            case .saveMoment: "Keep a page as a Moment"
            case .resolveThread: "Resolve a thread"
            case .theme: "Make Wake yours"
            }
        }

        var symbol: String {
            switch self {
            case .openPage: "magnifyingglass"
            case .secondColumn: "rectangle.split.2x1"
            case .moveFocus: "arrow.left.arrow.right"
            case .deck: "square.stack.3d.down.right"
            case .newThread: "square.stack"
            case .saveMoment: "bookmark"
            case .resolveThread: "checkmark.circle"
            case .theme: "paintpalette"
            }
        }

        /// How to do it, with the person's own shortcuts.
        @MainActor var how: String {
            func keys(_ command: WakeCommand) -> String {
                ShortcutStore.shared.combo(for: command)?.display ?? "⌘K, then “\(command.title)”"
            }
            switch self {
            case .openPage:
                return "Press \(keys(.commandPalette)), type a site or a question, then ↩. It opens in a new column beside this one."
            case .secondColumn:
                return "Click a link: it opens in the next column instead of replacing the page you're on. Try one of the links below."
            case .moveFocus:
                return "Press \(keys(.previousColumn)) and \(keys(.nextColumn)), click a column, or swipe sideways with two fingers."
            case .deck:
                return "Press \(keys(.commandPalette)) with nothing typed, or move the pointer to the bottom edge of the window."
            case .newThread:
                return "Press \(keys(.newThread)) to start a fresh thread. Come back to this one from the thread island at the top left."
            case .saveMoment:
                return "On any page, press \(keys(.saveMoment)) or the bookmark button. A Moment keeps why you saved it and brings it back when it's relevant."
            case .resolveThread:
                return "Open the thread island at the top left and choose Resolve…. Write one line about what you found; the thread moves to Moments."
            case .theme:
                return "Right-click the space around the pages and choose Edit Theme…, or press \(keys(.commandPalette)) and type “theme”."
            }
        }
    }

    /// Lessons done, in any order.
    private(set) var done: Set<Lesson> {
        didSet { UserDefaults.standard.set(done.map(\.rawValue), forKey: Self.doneKey) }
    }

    /// Showing in windows. Off once every lesson is done or you close it.
    private(set) var isActive: Bool {
        didSet { UserDefaults.standard.set(isActive, forKey: Self.activeKey) }
    }

    /// Folded down to a small pill so it stays out of the way.
    var isCollapsed = false

    /// The "Getting started with Wake" thread, once made.
    var practiceThreadID: UUID? {
        didSet { UserDefaults.standard.set(practiceThreadID?.uuidString, forKey: Self.practiceKey) }
    }

    /// The ⌘K spotlight was waved away.
    var isSpotlightDismissed = false

    private static let doneKey = "learnGuide.done"
    private static let activeKey = "learnGuide.active"
    private static let practiceKey = "learnGuide.practiceThread"

    private init() {
        done = Set((UserDefaults.standard.stringArray(forKey: Self.doneKey) ?? []).compactMap(Lesson.init(rawValue:)))
        // On by default, for new people and for everyone who used Wake before it existed.
        isActive = UserDefaults.standard.object(forKey: Self.activeKey) as? Bool ?? true
        practiceThreadID = UserDefaults.standard.string(forKey: Self.practiceKey).flatMap(UUID.init(uuidString:))
    }

    /// The first lesson not done yet.
    var current: Lesson? { Lesson.allCases.first { !done.contains($0) } }

    var progress: Double { Double(done.count) / Double(Lesson.allCases.count) }

    func complete(_ lesson: Lesson) {
        guard isActive, !done.contains(lesson) else { return }
        withAnimation(.snappy) { _ = done.insert(lesson) }
    }

    func skip(_ lesson: Lesson) { complete(lesson) }

    func close() {
        withAnimation(.chrome) { isActive = false }
    }

    /// From Settings or ⌘K: start over.
    func restart() {
        done = []
        isCollapsed = true
        isSpotlightDismissed = false
        practiceThreadID = nil
        withAnimation(.chrome) { isActive = true }
        BrowserModel.active?.startPracticeThread()
    }
}

/// The guide's island, bottom right: progress and the next thing to try, a button
/// back to the lesson pages, and the watcher that ticks lessons off.
struct LearnGuideIsland: View {
    @Environment(BrowserModel.self) private var browser
    @State private var guide = LearnGuide.shared
    /// Ticked lessons flash before the next one slides in.
    @State private var justDone: LearnGuide.Lesson?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if guide.isActive, !browser.isZen {
                Group {
                    if guide.isCollapsed, justDone == nil { pill } else { card }
                }
                .padding(.trailing, 16)
                .padding(.bottom, 16)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.chrome, value: guide.isActive)
        .animation(.chrome, value: guide.isCollapsed)
        .animation(.snappy, value: justDone)
        .onAppear(perform: check)
        .modifier(LessonWatcher(browser: browser, check: check, finish: finish))
        .onChange(of: guide.done) { old, new in
            LearnPages.shared.refresh(in: browser)
            guard let added = new.subtracting(old).first else { return }
            justDone = added
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                if justDone == added { justDone = nil }
            }
        }
        .allowsHitTesting(guide.isActive)
    }

    /// Web pages only: the lesson pages themselves don't count.
    private var webColumns: Int {
        browser.trail.columns.filter { ["http", "https", "file"].contains($0.url?.scheme ?? "") }.count
    }

    private func check() {
        if webColumns >= 1 { finish(.openPage) }
        if webColumns >= 2 { finish(.secondColumn) }
    }

    private func finish(_ lesson: LearnGuide.Lesson) {
        guide.complete(lesson)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressRing(progress: guide.progress)
                    .frame(width: 18, height: 18)
                Text("Getting started")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(guide.done.count) of \(LearnGuide.Lesson.allCases.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                IconButton(symbol: "chevron.down", help: "Fold away") { guide.isCollapsed = true }
                IconButton(symbol: "xmark", help: "Close the guide (restart it from Settings ▸ General)") { guide.close() }
            }
            if let justDone {
                Label("\(justDone.title): done", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.green)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if let lesson = guide.current {
                VStack(alignment: .leading, spacing: 6) {
                    Label(lesson.title, systemImage: lesson.symbol)
                        .font(.system(size: 14, weight: .semibold))
                    Text(lesson.how)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        if !browser.isOnPracticeThread {
                            Button("Open Lessons") { browser.startPracticeThread() }
                                .controlSize(.small)
                        }
                        Spacer()
                        Button("Skip") { guide.skip(lesson) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .id(lesson)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("You know Wake now", systemImage: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Everything else is in ⌘K: type what you want to do.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Close") { guide.close() }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            LessonDots(guide: guide)
        }
        .padding(14)
        .frame(width: 300)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), vibrantContent: false)
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Getting started guide")
    }

    private var pill: some View {
        Button { guide.isCollapsed = false } label: {
            HStack(spacing: 7) {
                ProgressRing(progress: guide.progress)
                    .frame(width: 14, height: 14)
                Text(guide.current.map { "Next: \($0.title)" } ?? "Getting started")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(Capsule(), interactive: true)
        .help("Show the guide")
    }
}

/// Each lesson's action, however it was done. (New threads, links opened as columns,
/// Moments and resolving report themselves from the model.)
private struct LessonWatcher: ViewModifier {
    let browser: BrowserModel
    let check: () -> Void
    let finish: (LearnGuide.Lesson) -> Void
    /// Opening a column focuses it too; that isn't moving between columns.
    @State private var countAtFocus = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: browser.trail.columns.count) { _, _ in check() }
            .onChange(of: browser.page?.url) { _, _ in check() }
            .onChange(of: browser.page?.id) { old, new in
                let count = browser.trail.columns.count
                if old != nil, new != nil, old != new, count > 1, count == countAtFocus { finish(.moveFocus) }
                countAtFocus = count
            }
            .onAppear { countAtFocus = browser.trail.columns.count }
            .onChange(of: browser.isDeckOpen || browser.isDeckPeeking) { _, open in if open { finish(.deck) } }
            .onChange(of: browser.savedMoment != nil) { _, saved in if saved { finish(.saveMoment) } }
            .onChange(of: browser.isThemeEditorOpen) { _, open in if open { finish(.theme) } }
    }
}

private struct LessonDots: View {
    let guide: LearnGuide

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LearnGuide.Lesson.allCases) { lesson in
                Capsule()
                    .fill(guide.done.contains(lesson) ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(lesson == guide.current ? 0.35 : 0.12)))
                    .frame(height: 3)
                    .help(lesson.title)
            }
        }
    }
}

private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.15), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.snappy, value: progress)
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(isHovered ? Color.primary.opacity(0.1) : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
