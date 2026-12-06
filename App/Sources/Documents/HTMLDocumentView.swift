import HiCore
import SwiftUI
import WebKit

/// The sandbox an HTML document runs in (doc ux-v4/34 section 3). JavaScript on; nothing persists (non-persistent data store);
/// no script message handlers, so a page can never call into Hi; every network load blocked unless the owner allowed remote content for
/// this document. Blocking is layered: a `WKContentRuleList` that blocks every URL except about: / data: / blob: (documents, sub-frames,
/// images, style sheets incl. CSS url(), fonts, scripts, fetch / XHR, WebSocket, media, pings and redirects), a Content-Security-Policy
/// `<meta>` placed first in the page, and a document-start script that removes WebRTC and sendBeacon. Navigation away from the document
/// is cancelled; a tapped link opens outside the web view.
nonisolated enum HTMLSandbox {
    static let ruleListID = "chat.anet.hi.docs.block-remote.v1"

    /// WebKit's content-blocker regex has no alternation: one ignore rule per allowed scheme.
    static let ruleListJSON = """
    [
      {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^about:"}, "action": {"type": "ignore-previous-rules"}},
      {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}},
      {"trigger": {"url-filter": "^blob:"}, "action": {"type": "ignore-previous-rules"}}
    ]
    """

    static let csp = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' data: blob:; style-src 'unsafe-inline' data:; img-src data: blob:; "
        + "font-src data:; media-src data: blob:; connect-src 'none'; frame-src data: blob: about:; child-src data: blob: about:; worker-src blob: data:; "
        + "form-action 'none'; base-uri 'none'"

    /// Runs before any page script, in every frame: no peer connections (they reach the network outside the content blocker), no beacons.
    static let hardening = """
    (function(){
      var names = ['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel','RTCRtpSender','RTCRtpReceiver','RTCIceCandidate','RTCSessionDescription'];
      for (var i = 0; i < names.length; i++) { try { Object.defineProperty(window, names[i], { value: undefined, writable: false, configurable: false }); } catch (e) {} }
      try { Object.defineProperty(Navigator.prototype, 'sendBeacon', { value: function(){ return false; }, writable: false, configurable: false }); } catch (e) {}
    })();
    """

    /// The page with the CSP `<meta>` as the first thing in `<head>` (a policy cannot be loosened by a later one: all must pass).
    static func prepare(_ html: String, blockRemote: Bool) -> String {
        guard blockRemote else { return html }
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(csp)\">"
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let r = try? NSRegularExpression(pattern: "<head\\b[^>]*>", options: .caseInsensitive), let m = r.firstMatch(in: html, range: full) {
            return ns.replacingCharacters(in: NSRange(location: m.range.upperBound, length: 0), with: meta)
        }
        if let r = try? NSRegularExpression(pattern: "<html\\b[^>]*>", options: .caseInsensitive), let m = r.firstMatch(in: html, range: full) {
            return ns.replacingCharacters(in: NSRange(location: m.range.upperBound, length: 0), with: "<head>" + meta + "</head>")
        }
        if let r = try? NSRegularExpression(pattern: "^\\s*<!doctype[^>]*>", options: .caseInsensitive), let m = r.firstMatch(in: html, range: full) {
            return ns.replacingCharacters(in: NSRange(location: m.range.upperBound, length: 0), with: meta)
        }
        return meta + html
    }

    /// May this navigation load inside the web view? The document itself (about:blank), in-page anchors and data:/blob:/about: sub-frames.
    /// With remote content allowed, sub-frames may also load http(s). Never a top-level navigation away from the document.
    static func allowsInPlace(_ url: URL?, mainFrame: Bool, remoteAllowed: Bool) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "about" { return true }
        if !mainFrame { return scheme == "data" || scheme == "blob" || (remoteAllowed && (scheme == "http" || scheme == "https")) }
        return false
    }
}

/// Compiles the blocking rule list once per launch (WebKit caches the compiled form on disk).
@MainActor
enum HTMLRuleList {
    private static var cached: Task<WKContentRuleList?, Never>?
    static func get() async -> WKContentRuleList? {
        if let cached { return await cached.value }
        let t = Task { @MainActor () -> WKContentRuleList? in
            try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: HTMLSandbox.ruleListID, encodedContentRuleList: HTMLSandbox.ruleListJSON)
        }
        cached = t
        let v = await t.value
        if v == nil { cached = nil }      // try again next time; until then nothing loads (fail closed)
        return v
    }
}

/// Lets the screen reach the live web view (print).
@MainActor
final class WebHandle {
    weak var web: WKWebView?
}

struct HTMLDocumentView: UIViewRepresentable {
    let html: String
    let allowRemote: Bool
    let topInset: CGFloat
    let handle: WebHandle
    /// Distance scrolled from the top (negative while pulled down) and the direction of the last move.
    var onScroll: (CGFloat, CGFloat) -> Void = { _, _ in }
    var onPullDown: () -> Void = {}
    var onFailure: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        config.allowsPictureInPictureMediaPlayback = false
        config.dataDetectorTypes = []
        config.ignoresViewportScaleLimits = true          // pinch zoom even when the page sets user-scalable=no
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        // WKScrollView forwards to an outside delegate and keeps its own (zoom keeps working).
        web.scrollView.delegate = context.coordinator
        web.scrollView.contentInset.top = topInset
        web.scrollView.verticalScrollIndicatorInsets.top = topInset
        web.accessibilityIdentifier = "doc.web"
        #if DEBUG
        web.isInspectable = true
        #endif
        handle.web = web
        context.coordinator.load(into: web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if web.scrollView.contentInset.top != topInset {
            web.scrollView.contentInset.top = topInset
            web.scrollView.verticalScrollIndicatorInsets.top = topInset
        }
        if context.coordinator.loadedRemote != allowRemote || context.coordinator.loadedHTML != html { context.coordinator.load(into: web) }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.scrollView.delegate = nil
        web.navigationDelegate = nil
        web.uiDelegate = nil
        coordinator.loadTask?.cancel()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIScrollViewDelegate {
        var parent: HTMLDocumentView
        var loadedRemote: Bool?
        var loadedHTML: String?
        var loadTask: Task<Void, Never>?
        private var lastY: CGFloat = 0

        init(_ parent: HTMLDocumentView) { self.parent = parent }

        func load(into web: WKWebView) {
            let html = parent.html, remote = parent.allowRemote
            loadedRemote = remote; loadedHTML = html
            loadTask?.cancel()
            loadTask = Task { @MainActor [weak self, weak web] in
                guard let web else { return }
                let ucc = web.configuration.userContentController
                ucc.removeAllContentRuleLists()
                ucc.removeAllUserScripts()
                if !remote {
                    guard let rules = await HTMLRuleList.get() else { self?.parent.onFailure(); return }
                    guard !Task.isCancelled else { return }
                    ucc.add(rules)
                    ucc.addUserScript(WKUserScript(source: HTMLSandbox.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
                }
                guard !Task.isCancelled else { return }
                web.loadHTMLString(HTMLSandbox.prepare(html, blockRemote: !remote), baseURL: nil)
            }
        }

        // MARK: navigation

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let main = action.targetFrame?.isMainFrame ?? true
            if HTMLSandbox.allowsInPlace(action.request.url, mainFrame: main, remoteAllowed: parent.allowRemote) { decisionHandler(.allow); return }
            // A link the owner tapped opens outside; anything a script started (location changes, redirects, forms) goes nowhere.
            if action.navigationType == .linkActivated, let url = action.request.url { DocumentActions.open(url) }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            // target=_blank / window.open: no new web views. A tapped link still opens outside.
            if action.navigationType == .linkActivated, let url = action.request.url { DocumentActions.open(url) }
            return nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load(into: webView) }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { parent.onFailure() }
        }

        // MARK: scroll (chrome hides on scroll; pull down at the top closes)

        func scrollViewDidScroll(_ sv: UIScrollView) {
            let y = sv.contentOffset.y + sv.adjustedContentInset.top
            parent.onScroll(y, y - lastY)
            lastY = y
        }

        func scrollViewWillEndDragging(_ sv: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            let y = sv.contentOffset.y + sv.adjustedContentInset.top
            if y < -84 || (y < -40 && velocity.y < -1.2) { parent.onPullDown() }
        }
    }
}
