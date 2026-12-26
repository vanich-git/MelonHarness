import Foundation
import AppKit
import Network
import WebKit

@MainActor
final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var addressField: String = ""
    @Published var currentURL: String = ""
    @Published var pageTitle: String = "Новая вкладка"
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var progress: Double = 0
    @Published var errorMessage: String?
    @Published var isStartPage: Bool = true
    /// Path of the last file downloaded by the embedded browser.
    @Published var lastDownloadPath: String?
    /// Where automation screenshots are saved (the app store directory).
    var screenshotDirectory: URL?
    /// Proxy for the embedded browser (`host:port` or `socks5://host:port`),
    /// taken from `AppConfig.browserProxy`.
    var proxyAddress: String = ""

    private var loadedWebView: WKWebView?
    private var pendingDownloads: [ObjectIdentifier: URL] = [:]
    private var observations: [NSKeyValueObservation] = []
    private var didLoadStartPage = false

    /// Parses `host:port`, `http://host:port` (HTTP CONNECT) or
    /// `socks5://host:port` into WebKit proxy configurations for the default
    /// website data store. Empty or malformed values return no proxy.
    static func proxyConfigurations(_ raw: String) -> [ProxyConfiguration] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var useSOCKS = false
        if let schemeRange = text.range(of: "://") {
            let scheme = text[text.startIndex..<schemeRange.lowerBound].lowercased()
            useSOCKS = scheme.hasPrefix("socks")
            text = String(text[schemeRange.upperBound...])
        }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        let host: String
        let portText: String
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            guard rest.hasPrefix(":") else { return [] }
            portText = String(rest.dropFirst())
        } else if let colon = text.lastIndex(of: ":") {
            host = String(text[..<colon])
            portText = String(text[text.index(after: colon)...])
        } else {
            host = text
            portText = useSOCKS ? "1080" : "8080"
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        guard !trimmedHost.isEmpty, let portValue = UInt16(portText), let port = NWEndpoint.Port(rawValue: portValue) else { return [] }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(trimmedHost), port: port)
        if useSOCKS { return [ProxyConfiguration(socksv5Proxy: endpoint)] }
        return [ProxyConfiguration(httpCONNECTProxy: endpoint)]
    }

    /// Created lazily so headless self-tests can construct AppModel without
    /// initializing WebKit/AppKit screen services.
    var webView: WKWebView {
        if let loadedWebView { return loadedWebView }
        let configuration = WKWebViewConfiguration()
        let store = WKWebsiteDataStore.default()
        let proxies = Self.proxyConfigurations(proxyAddress)
        if !proxies.isEmpty { store.proxyConfigurations = proxies }
        configuration.websiteDataStore = store
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let created = WKWebView(frame: .zero, configuration: configuration)
        loadedWebView = created
        created.navigationDelegate = self
        created.uiDelegate = self
        created.allowsBackForwardNavigationGestures = true
        created.allowsMagnification = true
        created.underPageBackgroundColor = GlassTheme.windowBackground

        observations = [
            created.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                let value = webView.estimatedProgress
                DispatchQueue.main.async { self?.progress = value }
            },
            created.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
                let value = webView.canGoBack
                DispatchQueue.main.async { self?.canGoBack = value }
            },
            created.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
                let value = webView.canGoForward
                DispatchQueue.main.async { self?.canGoForward = value }
            },
            created.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
                let value = webView.isLoading
                DispatchQueue.main.async { self?.isLoading = value }
            }
        ]

        if isStartPage && !didLoadStartPage {
            didLoadStartPage = true
            created.loadHTMLString(Self.glassStartPageHTML(), baseURL: URL(string: "https://melon.su"))
        }
        return created
    }

    override init() {
        super.init()
        pageTitle = "Melon Harness"
    }

    // MARK: - Loading

    func loadStartPage() {
        errorMessage = nil
        isStartPage = true
        currentURL = ""
        addressField = ""
        pageTitle = "Melon Harness"
        isLoading = false
        progress = 0
        didLoadStartPage = true
        if let loadedWebView {
            loadedWebView.loadHTMLString(Self.glassStartPageHTML(), baseURL: URL(string: "https://melon.su"))
        }
    }

    func load(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            loadStartPage()
            return
        }
        guard let url = Self.normalize(text) else {
            errorMessage = "Не удалось разобрать адрес: \(text)"
            return
        }
        load(url: url)
    }

    func load(url: URL) {
        errorMessage = nil
        isStartPage = false
        currentURL = url.absoluteString
        addressField = url.absoluteString
        pageTitle = url.host ?? "Загрузка…"
        isLoading = true
        progress = 0.08
        if url.isFileURL {
            // Resolve /var -> /private/var consistently, otherwise WebKit may
            // reject the read-access scope and never commit the navigation.
            let target = url.standardizedFileURL.resolvingSymlinksInPath()
            let parent = target.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            webView.loadFileURL(target, allowingReadAccessTo: parent)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        webView.load(request)
    }

    func submitAddress() {
        load(addressField)
    }

    /// Replaces the page with raw HTML; used by the browser automation
    /// self-test so the whole Stagehand path runs on the real WKWebView.
    func loadHTMLForAutomation(_ html: String) {
        errorMessage = nil
        isStartPage = false
        currentURL = "about:blank"
        addressField = ""
        pageTitle = "Проверка автоматизации"
        isLoading = true
        progress = 0.1
        didLoadStartPage = true
        webView.loadHTMLString(html, baseURL: URL(string: "https://melon.test"))
    }

    func goBack() {
        webView.goBack()
    }

    func goForward() {
        webView.goForward()
    }

    func reload() {
        errorMessage = nil
        if isStartPage {
            loadStartPage()
        } else {
            webView.reload()
        }
    }

    func retry() {
        if isStartPage {
            loadStartPage()
        } else if let url = URL(string: currentURL) {
            load(url: url)
        } else {
            load(addressField)
        }
    }

    func stopLoading() {
        webView.stopLoading()
        isLoading = false
    }

    func goHome() {
        loadStartPage()
    }

    func openCurrentInExternalBrowser() {
        if isStartPage {
            if let url = URL(string: "https://melon.su") {
                NSWorkspace.shared.open(url)
            }
        } else if let url = URL(string: currentURL) {
            NSWorkspace.shared.open(url)
        }
    }

    static func normalize(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://")
            || lower.hasPrefix("about:") || lower.hasPrefix("data:") {
            return URL(string: text)
        }
        if lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") || lower.hasPrefix("0.0.0.0") {
            return URL(string: "http://" + text)
        }
        if lower.contains(" ") || (!text.contains(".") && !text.contains(":")) {
            let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            return URL(string: "https://www.google.com/search?q=" + query)
        }
        return URL(string: "https://" + text)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "file" {
            if navigationAction.navigationType == .linkActivated {
                isStartPage = false
            }
            if navigationAction.targetFrame?.isMainFrame == true, scheme == "http" || scheme == "https", !isStartPage {
                currentURL = url.absoluteString
                addressField = url.absoluteString
            }
            decisionHandler(.allow)
        } else {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        errorMessage = nil
        isLoading = true
        if !isStartPage, let url = webView.url, url.scheme == "http" || url.scheme == "https" {
            currentURL = url.absoluteString
            addressField = url.absoluteString
        }
        if isStartPage {
            pageTitle = "Melon Harness"
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard !isStartPage else { return }
        if let url = webView.url, url.scheme == "http" || url.scheme == "https" {
            currentURL = url.absoluteString
            addressField = url.absoluteString
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        progress = 1
        if isStartPage {
            currentURL = ""
            addressField = ""
            pageTitle = "Melon Harness"
            errorMessage = nil
            return
        }
        if let url = webView.url {
            currentURL = url.absoluteString
            addressField = url.absoluteString
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
        errorMessage = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        errorMessage = "Процесс страницы был остановлен. Перезагрузите её."
        isLoading = false
    }

    // MARK: Downloads

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let destination = BrowserDownloads.destination(for: suggestedFilename, in: directory)
        pendingDownloads[ObjectIdentifier(download)] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let destination = pendingDownloads.removeValue(forKey: ObjectIdentifier(download)) {
            lastDownloadPath = destination.path
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        pendingDownloads[ObjectIdentifier(download)] = nil
        errorMessage = "Не удалось скачать файл: \(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            isStartPage = false
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        isLoading = false
        progress = 0
        if isStartPage { return }
        switch ns.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            errorMessage = "Нет подключения к интернету."
        case NSURLErrorTimedOut:
            errorMessage = "Страница не ответила вовремя."
        case NSURLErrorCannotFindHost:
            errorMessage = "Не удалось найти сервер. Проверьте адрес."
        case NSURLErrorCannotConnectToHost:
            errorMessage = "Не удалось подключиться к серверу. Если это локальный сервер, запустите проект кнопкой ▶."
        case NSURLErrorServerCertificateUntrusted, NSURLErrorSecureConnectionFailed:
            errorMessage = "Не удалось установить защищённое соединение."
        case NSURLErrorAppTransportSecurityRequiresSecureConnection:
            errorMessage = "Соединение заблокировано политикой ATS."
        default:
            errorMessage = ns.localizedDescription
        }
    }

}


/// Destination names for browser downloads: an existing file gets a numeric
/// suffix instead of being overwritten.
enum BrowserDownloads {
    static func destination(for suggested: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let cleaned = suggested.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleaned.isEmpty ? "download" : cleaned
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}
