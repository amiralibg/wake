import AppKit
import WebKit

/// The practice thread's pages, served from `wake-learn://start/<n>`. Each page is a
/// short lesson with a few things to try; they tick off live (Wake calls
/// `wakeLearn(done)` in the page) as `LearnGuide` sees you do them.
@MainActor
final class LearnPages: NSObject, WKURLSchemeHandler {
    static let shared = LearnPages()
    static let scheme = "wake-learn"

    struct Page {
        let number: Int
        let kicker: String
        let title: String
        let intro: String
        let lessons: [LearnGuide.Lesson]
        let extra: String
    }

    static let pages: [Page] = [
        Page(number: 1, kicker: "Columns", title: "Go anywhere, keep everything in view",
             intro: "Wake has no tabs. Pages open beside each other in a trail, so what you were reading stays in sight.",
             lessons: [.openPage, .secondColumn, .moveFocus],
             extra: """
             <div class="links"><span>Try these:</span>
             <a href="https://en.wikipedia.org/wiki/Wake_(physics)">Wakes, in physics</a>
             <a href="https://en.wikipedia.org/wiki/Kelvin_wake_pattern">The Kelvin wake pattern</a></div>
             """),
        Page(number: 2, kicker: "The Deck", title: "Find it again without hunting",
             intro: "Every page you open lands in the Deck. The ones you use float up; the ones you forget slowly sink below the waterline, still searchable.",
             lessons: [.deck, .saveMoment],
             extra: ""),
        Page(number: 3, kicker: "Threads", title: "One thread per task",
             intro: "A thread is a trail for one job: planning a trip, fixing a bug, choosing a laptop. Switch between them at the top left; resolve one when you're done and keep the answer.",
             lessons: [.newThread, .theme, .resolveThread],
             extra: ""),
    ]

    static func url(_ number: Int) -> URL { URL(string: "\(scheme)://start/\(number)")! }

    static func isLearnPage(_ url: URL?) -> Bool { url?.scheme == scheme }

    // MARK: WKURLSchemeHandler

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let number = Int(url.lastPathComponent) ?? 1
        let page = Self.pages.first { $0.number == number } ?? Self.pages[0]
        let data = Data(html(page).utf8)
        task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    // MARK: Live updates

    /// Ticks lessons in every open lesson page.
    func refresh(in browser: BrowserModel) {
        let done = LearnGuide.shared.done.map { "'\($0.rawValue)'" }.joined(separator: ",")
        for page in browser.trail.columns where Self.isLearnPage(page.url) {
            page.webView.evaluateJavaScript("window.wakeLearn && wakeLearn([\(done)])")
        }
    }

    // MARK: Page

    private func html(_ page: Page) -> String {
        let accent = AppearanceSettings.current?.accentColor.hex ?? "#3b82f6"
        let done = LearnGuide.shared.done
        let lessons = page.lessons.enumerated().map { index, lesson in
            """
            <li class="lesson\(done.contains(lesson) ? " done" : "")" data-id="\(lesson.rawValue)">
              <div class="mark"><span class="n">\(index + 1)</span><span class="tick">✓</span></div>
              <div><h3>\(escape(lesson.title))</h3><p>\(keycaps(escape(lesson.how)))</p>
              <div class="state"><span class="todo">Try it now</span><span class="yes">Done</span></div></div>
            </li>
            """
        }.joined()
        let next = page.number < Self.pages.count
            ? "<p class=\"next\">Next lesson is in the column to the right →</p>"
            : "<p class=\"next\">Finished? Resolve this thread from the thread island, top left. That's the last lesson.</p>"
        let total = Self.pages.flatMap(\.lessons)
        let doneCount = total.filter(done.contains).count
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <title>\(page.number). \(escape(page.kicker)) · Getting started</title>
        <style>
        :root{--accent:\(accent);--bg:#f7f6f3;--ink:#1c1c1f;--dim:#6b6b72;--card:#fff;--line:rgba(0,0,0,.08)}
        @media (prefers-color-scheme:dark){:root{--bg:#17171a;--ink:#f1f0ed;--dim:#a2a2a8;--card:#202024;--line:rgba(255,255,255,.09)}}
        *{box-sizing:border-box}
        body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.55 -apple-system,BlinkMacSystemFont,sans-serif;-webkit-font-smoothing:antialiased}
        main{max-width:620px;margin:0 auto;padding:44px 28px 60px}
        .kicker{font:600 11px/1 ui-monospace,SFMono-Regular,monospace;letter-spacing:.1em;text-transform:uppercase;color:var(--accent)}
        h1{font-size:34px;line-height:1.1;letter-spacing:-.025em;margin:12px 0 12px;text-wrap:balance}
        .intro{color:var(--dim);font-size:16px;margin:0 0 26px;text-wrap:pretty}
        .bar{display:flex;gap:4px;margin:0 0 30px}.bar i{flex:1;height:4px;border-radius:2px;background:var(--line)}.bar i.on{background:var(--accent)}
        ol{list-style:none;margin:0;padding:0;display:grid;gap:12px}
        .lesson{display:grid;grid-template-columns:36px 1fr;gap:14px;padding:18px;border-radius:14px;background:var(--card);border:1px solid var(--line);transition:border-color .3s,transform .3s}
        .lesson h3{margin:2px 0 4px;font-size:16px;letter-spacing:-.01em}
        .lesson p{margin:0;color:var(--dim);font-size:14px}
        .mark{width:32px;height:32px;border-radius:50%;display:grid;place-items:center;border:1.5px solid var(--line);font-weight:700;font-size:13px;position:relative}
        .tick{display:none;color:#fff}
        .state{margin-top:10px;font-size:12.5px;font-weight:600}.state .yes{display:none;color:#1f9d55}.state .todo{color:var(--accent)}
        .done{border-color:color-mix(in srgb,#1f9d55 45%,transparent)}
        .done .mark{background:#1f9d55;border-color:#1f9d55}.done .n{display:none}.done .tick{display:block}
        .done .state .yes{display:inline}.done .state .todo{display:none}
        .lesson.pop{animation:pop .5s cubic-bezier(.2,0,0,1)}
        @keyframes pop{0%{transform:scale(1)}40%{transform:scale(1.02)}100%{transform:scale(1)}}
        @media (prefers-reduced-motion:reduce){.lesson.pop{animation:none}}
        kbd{font:600 12px -apple-system;border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:1px 6px;background:var(--bg);color:var(--ink);white-space:nowrap}
        .links{margin-top:18px;display:flex;flex-wrap:wrap;gap:10px;align-items:center;font-size:14px;color:var(--dim)}
        .links a{color:var(--accent);font-weight:600}
        .next{margin-top:28px;color:var(--dim);font-size:13.5px}
        .count{float:right;font:500 12px -apple-system;color:var(--dim);font-variant-numeric:tabular-nums}
        </style></head><body><main>
        <div class="kicker">Lesson \(page.number) of \(Self.pages.count) · \(escape(page.kicker))<span class="count" id="count">\(doneCount) of \(total.count) done</span></div>
        <h1>\(escape(page.title))</h1>
        <p class="intro">\(escape(page.intro))</p>
        <div class="bar" id="bar">\(total.map { "<i data-id=\"\($0.rawValue)\" class=\"\(done.contains($0) ? "on" : "")\"></i>" }.joined())</div>
        <ol>\(lessons)</ol>
        \(page.extra)
        \(next)
        </main><script>
        window.wakeLearn = function (done) {
          const set = new Set(done);
          document.querySelectorAll('.lesson').forEach(function (el) {
            const was = el.classList.contains('done'), now = set.has(el.dataset.id);
            el.classList.toggle('done', now);
            if (now && !was) { el.classList.add('pop'); setTimeout(function () { el.classList.remove('pop'); }, 600); }
          });
          document.querySelectorAll('#bar i').forEach(function (el) { el.classList.toggle('on', set.has(el.dataset.id)); });
          document.getElementById('count').textContent = set.size + ' of \(total.count) done';
        };
        </script></body></html>
        """
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Wraps shortcut runs (⌘K, ⇧⌘N, ↩) in keycaps.
    private func keycaps(_ text: String) -> String {
        let pattern = "[⌃⌥⇧⌘]+[^\\s,.;:)]+|↩"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "<kbd>$0</kbd>")
    }
}
