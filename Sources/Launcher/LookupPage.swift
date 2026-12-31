import SwiftUI
import WebKit

struct LookupPage: View {
    let lookup: GoogleLookup
    let back: () -> Void
    @StateObject private var browser = LookupBrowser()
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(lookup.service + " · " + lookup.category.rawValue, back: back) {
                if browser.loading { ProgressView().controlSize(.small) }
                Button {
                    open(browser.current ?? lookup.url)
                } label: {
                    Label("Open in browser", systemImage: "arrow.up.right")
                }.buttonStyle(ToolButton()).keyboardShortcut(.return, modifiers: .command)
            }
            if let link = browser.external {
                HStack {
                    Text(link.host ?? "External link").lineLimit(1)
                    Spacer()
                    Button("Dismiss") { browser.external = nil }.buttonStyle(.plain)
                    Button("Open link") { open(link) }.buttonStyle(ToolButton())
                }.padding(.horizontal, 20).padding(.bottom, 10)
            }
            if browser.failed {
                Spacer()
                Text("Couldn't load results from Google.").foregroundStyle(.secondary)
                Button("Try again") { browser.failed = false }.buttonStyle(ToolButton())
                Spacer()
            } else {
                LookupSurface(url: lookup.url, browser: browser)
            }
        }
    }
    private func open(_ url: URL) {
        if NSWorkspace.shared.open(url) { LauncherController.shared.dismiss() }
    }
}

@MainActor final class LookupBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var loading = true
    @Published var failed = false
    @Published var external: URL?
    @Published var current: URL?

    func makeView(_ url: URL) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.load(URLRequest(url: url, timeoutInterval: 20))
        return web
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.scheme == "https", url.user == nil, url.password == nil,
            !action.shouldPerformDownload else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if GoogleLookup.isResultsURL(url), action.targetFrame != nil { decisionHandler(.allow); return }
        if action.navigationType == .linkActivated { external = url }
        else if current == nil { failed = true; loading = false }
        decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        external = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        if let url = webView.url, GoogleLookup.isResultsURL(url) { current = url }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed = true; loading = false }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true; loading = false }
}

private struct LookupSurface: NSViewRepresentable {
    let url: URL
    let browser: LookupBrowser
    func makeNSView(context: Context) -> WKWebView { browser.makeView(url) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
        view.navigationDelegate = nil
        view.stopLoading()
    }
}
