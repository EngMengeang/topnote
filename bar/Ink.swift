// Writing and drawing by hand. The paper is web/pen.html, the same page a phone or an iPad gets.
import SwiftUI
import WebKit

final class Ink: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let id: String, web: WKWebView
    var count: Int?  // lines on the paper, when it is known
    var done: (Ink) -> Void = { _ in }
    private(set) var ended = false

    static let mark = try! NSRegularExpression(pattern: #"^\s*\[pen:([0-9a-f]{10})\]\s*$"#)
    static func id(_ line: String) -> String? {
        guard line.contains("[pen:"), let m = mark.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return nil }
        return (line as NSString).substring(with: m.range(at: 1))
    }
    static func named(_ text: String, _ word: String) -> String {
        text.replacingOccurrences(of: #"\[pen:[0-9a-f]{10}\]"#, with: word, options: .regularExpression)
    }

    init(id: String, fresh: Bool, base: String, token: String, zoom: CGFloat) {
        self.id = id
        count = fresh ? 0 : nil
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()  // leaves nothing on your Mac
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 500), configuration: settings)
        super.init()
        settings.userContentController.add(Weak(self), name: "pen")
        web.navigationDelegate = self
        web.pageZoom = zoom
        if let url = URL(string: base + "pen.html#\(token),\(id)") { web.load(URLRequest(url: url)) }
    }

    func run(_ script: String) { web.evaluateJavaScript(script) { _, _ in } }

    // What is written is already kept; this waits for the last line.
    func finish() {
        run("finish()")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.end() }
    }
    private func end() {
        guard !ended else { return }
        ended = true
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        done(self)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let said = message.body as? [String: Any] else { return }
        count = said["count"] as? Int ?? count
        if said["done"] != nil { end() }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.path == "/pen.html" ? .allow : .cancel)
    }

    private final class Weak: NSObject, WKScriptMessageHandler {  // else the page would keep itself alive
        weak var ink: Ink?
        init(_ ink: Ink) { self.ink = ink }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { ink?.userContentController(controller, didReceive: message) }
    }
}

struct InkPaper: NSViewRepresentable {
    let ink: Ink
    func makeNSView(context: Context) -> WKWebView { ink.web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

extension Model {
    // A new empty paper, below the line with the cursor.
    func startInk() {
        guard working == nil, page.isEditable else { return }
        endRename()
        endSketch()
        help = false
        if player.big { player.big = false }
        slash = []
        let id = (0..<5).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let whole = page.string as NSString, line = whole.lineRange(for: NSRange(location: min(page.selectedRange().location, whole.length), length: 0))
        let empty = whole.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let at = empty ? line.location : NSMaxRange(line), before = whole.substring(to: at)
        page.inks[id] = NSImage()
        page.put((before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + "[pen:\(id)]\n", NSRange(location: at, length: 0))
        page.restyle()
        save()
        openInk(id, fresh: true)
    }

    // Every way out of it goes through here: Done, Esc, Back, another note, closing the bar.
    func endInk() {
        guard let paper = ink else { return }
        show(nil)
        leaving.append(paper)
        if paper.count == 0 { removeInk(paper.id) }
        paper.finish()
        focusPage()
    }

    func openInk(_ id: String, fresh: Bool = false) {
        guard working == nil else { return }
        endSketch()
        let paper = makeInk(id, fresh)
        paper.done = { [weak self] paper in
            guard let self else { return }
            if ink === paper {  // you pressed Done on the paper itself
                show(nil)
                if paper.count == 0 { removeInk(paper.id) } else { status = "Your handwriting is in the note" }
                focusPage()
            }
            leaving.removeAll { $0 === paper }
            seeInk(paper.id)
        }
        show(paper)
        DispatchQueue.main.async { [weak self] in self?.page.window?.makeFirstResponder(paper.web) }
    }

    private func removeInk(_ id: String) {  // nothing is on it
        let whole = page.string as NSString, range = whole.range(of: "[pen:\(id)]")
        guard range.location != NSNotFound else { return }
        page.put("", NSRange(location: range.location, length: min(range.length + 1, whole.length - range.location)))
        page.restyle()
        save()
    }
}
