import AppKit
import SwiftUI
import WebKit
import Network

/// Immich inside the window: its own pages, with everything it can do
/// (timeline, people, albums, search, sharing, uploading by dragging photos in). The page
/// is kept alive between visits, so coming back to 照片 is instant and in the same place.
struct ImmichPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ImmichWeb(web: model.immichWeb)
    }
}

private struct ImmichWeb: NSViewRepresentable {
    let web: ImmichWebView

    func makeNSView(context: Context) -> WKWebView { web.view }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

/// One web view for Immich for the life of the app. Its sign-in is kept by WebKit, so the
/// user signs in to Immich once.
@MainActor
final class ImmichWebView: NSObject, ObservableObject, WKUIDelegate, WKNavigationDelegate, WKDownloadDelegate {
    let view: WKWebView
    /// Immich's page colour, so the window's bar above it matches (black in its dark theme).
    @Published var pageColor = Color.black
    private var loaded: URL?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Go to the Mac mini directly, as HeirloomClient does: a proxy set on this Mac answers
        // 502 for Tailscale names. WebKit has no "no proxy" switch; a proxy that matches no
        // address does the same, since any proxy list given here replaces the system's.
        var none = ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: "127.0.0.1", port: 9))
        none.matchDomains = ["heirloom.invalid"]
        configuration.websiteDataStore.proxyConfigurations = [none]

        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.uiDelegate = self
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.underPageBackgroundColor = .black
    }

    /// Loads Immich the first time, or when the Mac mini's address changed.
    func open(_ url: URL) {
        guard loaded?.host() != url.host() || view.url == nil else { return }
        loaded = url
        view.load(URLRequest(url: url))
    }

    /// Opens one photo there.
    func show(_ photo: LibraryPhoto, at library: URL) {
        loaded = library
        view.load(URLRequest(url: library.appending(path: "photos/\(photo.id)")))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        readPageColor()
    }

    /// Reads the page's background, from the body or the html element when the body has none.
    func readPageColor() {
        let js = """
        (function(){var c=getComputedStyle(document.body).backgroundColor;
        if(!c||c==='rgba(0, 0, 0, 0)'||c==='transparent'){c=getComputedStyle(document.documentElement).backgroundColor;}
        return c;})()
        """
        view.evaluateJavaScript(js) { [weak self] result, _ in
            guard let text = result as? String else { return }
            let numbers = text.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
            guard numbers.count >= 3, numbers.count < 4 || numbers[3] > 0 else { return }
            MainActor.assumeIsolated {
                self?.pageColor = Color(red: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255)
            }
        }
    }

    // Immich's upload button asks for files.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.begin { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    // Links Immich opens in a new window (sharing, help) go to the browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    // Downloads (a photo, an album as a zip) go to the Downloads folder, never over a file.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let taken = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        return folder.appending(path: ConflictRule.freeName(suggestedFilename, taken: taken))
    }

    func downloadDidFinish(_ download: WKDownload) {
        NSSound(named: "Glass")?.play()
    }
}
