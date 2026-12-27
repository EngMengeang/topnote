// YouTube's own player, inside E&C Note. It goes on playing when you can't see it.
import SwiftUI
import WebKit

final class Screen: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    var heard: (String, Int) -> Void = { _, _ in }
    private(set) var web: WKWebView?
    private var awake: NSObjectProtocol?  // while a video is there, the Mac must not slow E&C Note down
    private var ready = false, first: (id: String, volume: Int)?
    #if UITEST
    var log: [String] = []  // tests ask YouTube nothing
    #endif

    private static let home = URL(string: "https://telenote.localhost/")!
    private static let html = """
    <!doctype html><meta name="referrer" content="strict-origin-when-cross-origin">
    <style>html,body,#p{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style><div id="p"></div>
    <script>
    const say = (what, number) => webkit.messageHandlers.telenote.postMessage([what, number]); let p;
    function onYouTubeIframeAPIReady() {
      p = new YT.Player("p", {width: "100%", height: "100%", playerVars: {autoplay: 1, playsinline: 1, rel: 0, fs: 0},
        events: {onReady: () => say("ready", 0), onStateChange: e => say("state", e.data), onError: e => say("error", e.data)}});
    }
    </script><script src="https://www.youtube.com/iframe_api" onerror="say('error', 0)"></script>
    """

    func load(_ id: String, volume: Int) {
        #if UITEST
        log.append(id)
        if web == nil { web = WKWebView() }
        #else
        guard id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return heard("error", 2) }
        if ready { return run("p.setVolume(\(volume)); p.loadVideoById('\(id)')") }
        first = (id, volume)
        guard web == nil else { return }
        let settings = WKWebViewConfiguration()
        settings.mediaTypesRequiringUserActionForPlayback = []
        settings.preferences.inactiveSchedulingPolicy = .none  // the next song starts on time, also when E&C Note is closed
        settings.websiteDataStore = .nonPersistent()  // leaves nothing on your Mac
        settings.userContentController.add(Ear(self), name: "telenote")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 180), configuration: settings)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.loadHTMLString(Screen.html, baseURL: Screen.home)
        self.web = web
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Playing music")
        #endif
    }

    func run(_ script: String) {
        #if UITEST
        log.append(script)
        #else
        if ready { web?.evaluateJavaScript(script) }
        #endif
    }

    func close() {
        web?.removeFromSuperview()
        web?.loadHTMLString("", baseURL: nil)
        web = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        ready = false
        first = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, let said = message.body as? [Any], said.count == 2, let what = said[0] as? String, let number = said[1] as? Int else { return }
        if what == "ready" {
            ready = true
            if let first { load(first.id, volume: first.volume) }
        } else {
            heard(what, number)
        }
    }

    // Links in the player open in your browser, never in here.
    private func outside(_ url: URL?) { if let url, url.scheme == "https" { NSWorkspace.shared.open(url) } }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, action.navigationType == .linkActivated else { return decisionHandler(.allow) }
        outside(action.request.url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        outside(action.request.url)
        return nil
    }

    private final class Ear: NSObject, WKScriptMessageHandler {  // the web view would hold on to Screen for ever
        weak var screen: Screen?
        init(_ screen: Screen) { self.screen = screen }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            screen?.userContentController(controller, didReceive: message)
        }
    }
}

// A place where the one video can be: small in the tab, or big on the page.
struct Stage: NSViewRepresentable {
    @ObservedObject var player: Player
    var big: Bool

    func makeNSView(context: Context) -> NSView {
        let view = Holder()
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard player.big == big, let web = player.screen.web, web.superview !== view else { return }
        view.addSubview(web)
        view.needsLayout = true
    }

    private final class Holder: NSView {  // the video always fills it
        override func layout() {
            super.layout()
            subviews.forEach { $0.frame = bounds }
        }
    }
}

struct BigVideo: View {
    @ObservedObject var model: Model
    @ObservedObject var player: Player
    var body: some View {
        let z = model.zoom
        ZStack {
            if player.big && player.video != nil {
                Stage(player: player, big: true)
                    .padding(EdgeInsets(top: 2 * z, leading: 24 * z, bottom: 12 * z, trailing: 24 * z))
                    .overlay(alignment: .topTrailing) {
                        Button { model.watch(false) } label: {
                            Image(systemName: "xmark").font(.system(size: 11 * z, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 26 * z, height: 26 * z).background(Circle().fill(.black.opacity(0.6))).contentShape(Circle())
                        }
                        .buttonStyle(.plain).help("Back to the page (Esc)").accessibilityLabel("Back to the page")
                        .padding(EdgeInsets(top: 10 * z, leading: 0, bottom: 0, trailing: 32 * z))
                    }
                    .background(Color(Theme.sheet)).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: player.big)
    }
}
