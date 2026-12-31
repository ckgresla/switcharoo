import AppKit
import WebKit

extension App {
    /// An opt-in smoke test. Only the explicit diagnostic makes a test request.
    func lookupCheck() {
        Task { @MainActor in
            let lookup = GoogleLookup.parse("weather in London")!
            let browser = LookupBrowser()
            let web = browser.makeView(lookup.url)
            let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 700, height: 548),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            panel.contentView = web
            for _ in 0..<240 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                // Google can briefly finish an interstitial before loading the actual results.
                if browser.failed || (!browser.loading && web.title?.lowercased().contains("london") == true) { break }
            }
            precondition(!panel.isVisible)
            print("Google lookup:", web.title ?? "no title", web.url?.host ?? "no host", web.url?.path ?? "")
            let ok = browser.current?.path == "/search" && web.title?.lowercased().contains("london") == true
            web.stopLoading()
            if !ok { exit(1) }
            NSApp.terminate(nil)
        }
    }
}
