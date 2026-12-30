import SwiftUI

/// Rename, resolve or delete the current thread; switch to, resolve or delete another;
/// or start a new one.
struct ThreadSwitcher: View {
    @Environment(BrowserModel.self) private var browser
    @Binding var isPresented: Bool

    @State private var title = ""
    /// Which thread the resolve form is open for, if any.
    @State private var resolving: UUID?
    /// The row asking "delete?" right now.
    @State private var confirmingDelete: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            currentThread
                .padding(14)
            Divider()
            if resolving == browser.thread.id {
                ResolveThreadForm(
                    onResolve: { outcome in
                        isPresented = false
                        browser.resolveThread(outcome: outcome)
                    },
                    onCancel: { withAnimation(.snappy) { resolving = nil } }
                )
                .padding(14)
                .transition(.opacity)
            } else {
                otherThreads
                Divider()
                footer
            }
        }
        .frame(width: 340)
        .onAppear {
            title = browser.thread.customTitle ?? ""
            if browser.threadSwitcherResolves, canResolveCurrent { resolving = browser.thread.id }
            browser.threadSwitcherResolves = false
        }
    }

    private var canResolveCurrent: Bool { browser.thread.pageCount > 0 }

    private var currentThread: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(browser.thread.title, text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .onChange(of: title) { _, new in browser.renameThread(new) }
                .accessibilityLabel("Thread name")
            HStack(spacing: 6) {
                if !browser.trail.columns.isEmpty {
                    Button {
                        isPresented = false
                        Task { @MainActor in
                            if !browser.isColumnListOpen { browser.toggleColumnList() }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(pageCount(browser.thread.pageCount))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Show all columns (⇧⌘A)")
                } else {
                    Text(pageCount(browser.thread.pageCount))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if resolving != browser.thread.id {
                    if canResolveCurrent {
                        Button {
                            withAnimation(.snappy) { resolving = browser.thread.id }
                        } label: {
                            Label("Resolve…", systemImage: "checkmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Close this thread and keep what you found in Moments")
                    }
                    Button {
                        isPresented = false
                        browser.confirmDeleteCurrentThread()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Delete this thread")
                    .accessibilityLabel("Delete this thread")
                }
            }
        }
    }

    @ViewBuilder private var otherThreads: some View {
        let threads = browser.otherThreads
        if threads.isEmpty {
            Text("No other threads")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(14)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(threads) { record in
                        if resolving == record.id {
                            ResolveThreadForm(
                                threadName: record.customTitle ?? record.title,
                                onResolve: { outcome in
                                    withAnimation(.snappy) {
                                        resolving = nil
                                        browser.resolveThread(id: record.id, outcome: outcome)
                                    }
                                },
                                onCancel: { withAnimation(.snappy) { resolving = nil } }
                            )
                            .padding(8)
                            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
                            .transition(.opacity)
                        } else {
                            ThreadRow(
                                record: record,
                                isConfirmingDelete: confirmingDelete == record.id,
                                open: {
                                    isPresented = false
                                    browser.switchToThread(id: record.id)
                                },
                                resolve: { withAnimation(.snappy) { resolving = record.id } },
                                askDelete: { withAnimation(.snappy) { confirmingDelete = record.id } },
                                delete: {
                                    withAnimation(.snappy) {
                                        confirmingDelete = nil
                                        browser.deleteThread(id: record.id)
                                    }
                                },
                                cancelDelete: { withAnimation(.snappy) { confirmingDelete = nil } }
                            )
                            .contextMenu {
                                Button("Open") {
                                    isPresented = false
                                    browser.switchToThread(id: record.id)
                                }
                                Button("Resolve…") { withAnimation(.snappy) { resolving = record.id } }
                                Divider()
                                Button("Delete", role: .destructive) { browser.deleteThread(id: record.id) }
                            }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button {
                isPresented = false
                browser.newThread()
            } label: {
                Label("New Thread", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("New Thread (⇧⌘N)")
            Button {
                isPresented = false
                browser.showMoments()
            } label: {
                Text("Resolved in Moments")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Threads you resolved, with what you found out")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func pageCount(_ count: Int) -> String {
        count == 1 ? "1 page" : "\(count) pages"
    }
}

private struct ThreadRow: View {
    let record: ThreadRecord
    let isConfirmingDelete: Bool
    let open: () -> Void
    let resolve: () -> Void
    let askDelete: () -> Void
    let delete: () -> Void
    let cancelDelete: () -> Void

    @State private var isHovering = false

    private var subtitle: String {
        if isConfirmingDelete { return "Delete this thread?" }
        let count = record.columns.count
        let pages = count == 1 ? "1 page" : "\(count) pages"
        return "\(pages) · \(record.lastActiveAt.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.customTitle ?? record.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(isConfirmingDelete ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isConfirmingDelete {
                Button("Cancel", action: cancelDelete)
                    .controlSize(.small)
                Button("Delete", role: .destructive, action: delete)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            } else {
                HStack(spacing: 2) {
                    RowAction(symbol: "checkmark.circle", help: "Resolve…", action: resolve)
                    RowAction(symbol: "trash", help: "Delete", action: askDelete)
                }
                .opacity(isHovering ? 1 : 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isHovering || isConfirmingDelete ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 7, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { if !isConfirmingDelete { open() } }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open", open)
        .accessibilityAction(named: "Resolve", resolve)
        .accessibilityAction(named: "Delete", askDelete)
    }
}

private struct RowAction: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(isHovering ? Color.primary.opacity(0.1) : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// "Resolve thread": one line on what you found out.
private struct ResolveThreadForm: View {
    var threadName: String?
    let onResolve: (String) -> Void
    let onCancel: () -> Void

    @State private var outcome = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(threadName.map { "What did you find out in “\($0)”?" } ?? "What did you find out?")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
            TextField("Booked Kōtoen for May 3–5", text: $outcome)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(resolve)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Resolve", action: resolve)
                    .keyboardShortcut(.defaultAction)
                    .disabled(outcome.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .task {
            await Task.yield()
            isFocused = true
        }
    }

    private func resolve() {
        guard !outcome.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onResolve(outcome)
    }
}
