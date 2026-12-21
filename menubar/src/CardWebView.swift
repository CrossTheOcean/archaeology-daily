import AppKit
import WebKit

final class CardWebView: NSView, WKNavigationDelegate, WKUIDelegate {

    private let webView: WKWebView
    var onCommand: ((String) -> Void)?
    var onExternalOpen: ((URL) -> Void)?

    private var requestedHTML = ""
    private var attempts = 0

    override init(frame frameRect: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        // 顶栏固定深色：无论系统是深是浅，弹窗都用定稿的深色液态玻璃。
        // 与 HTML 里的 color-scheme: dark 一起，让 prefers-color-scheme: light 不生效。
        if #available(macOS 10.14, *) {
            webView.appearance = NSAppearance(named: .darkAqua)
        }
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        addSubview(webView)

        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func layout() {
        super.layout()
        tryLoad()
    }

    func update(html: String) {
        guard html != requestedHTML else { return }
        requestedHTML = html
        attempts = 0
        tryLoad()
    }

    /// 视图还没有尺寸时先不载入，否则 WebKit 会按 0 高排版，之后滚动位置错乱
    private func tryLoad() {
        guard !requestedHTML.isEmpty else { return }
        guard bounds.width >= 10, bounds.height >= 10 else {
            attempts += 1
            if attempts < 60 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.tryLoad() }
            }
            return
        }
        attempts = 0
        Log.shared.info("WebView 载入 HTML，长度 \(requestedHTML.count)，尺寸 \(Int(bounds.width))x\(Int(bounds.height))")
        webView.loadHTMLString(requestedHTML, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 载入完成后强制回到顶部，避免残留滚动位置
        webView.evaluateJavaScript("window.scrollTo(0,0);") { _, _ in }
        Log.shared.info("WebView 渲染完成，可见尺寸 \(Int(webView.bounds.width))x\(Int(webView.bounds.height))")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        Log.shared.error("WebView 载入失败：\(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // -999 是「上一次载入被新的载入取代」，属于正常现象，不记为错误
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        Log.shared.error("WebView 预载失败：\(error.localizedDescription)")
    }

    /// 把键盘焦点交给网页，方向键和空格滚动才跟手
    func focus() {
        window?.makeFirstResponder(webView)
    }

    func clear() {
        requestedHTML = ""
        attempts = 0
    }

    // MARK: - 导航拦截

    /// app://open-pdf/3 → "open-pdf/3"；app://open-report → "open-report"；
    /// app:menu / app:collapse（无 host）→ "menu" / "collapse"。
    static func command(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "app" else { return nil }
        if let host = url.host, !host.isEmpty {
            let path = url.path
            return (path.isEmpty || path == "/") ? host : host + path
        }
        let path = url.path
        if !path.isEmpty {
            return path.hasPrefix("/") ? String(path.dropFirst()) : path
        }
        // Older Foundation versions parse app:collapse as an opaque URL with
        // an empty host/path. Keep the command instead of dispatching "".
        let opaque = (url as NSURL).resourceSpecifier ?? ""
        let command = opaque
            .split(whereSeparator: { $0 == "?" || $0 == "#" })
            .first
            .map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        guard !command.isEmpty else { return nil }
        return command.removingPercentEncoding ?? command
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.navigationType == .other && url.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "app" {
            let command = Self.command(from: url) ?? ""
            DispatchQueue.main.async { self.onCommand?(command) }
            decisionHandler(.cancel)
            return
        }
        if url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" {
            DispatchQueue.main.async { self.onExternalOpen?(url) }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            DispatchQueue.main.async { self.onExternalOpen?(url) }
        }
        return nil
    }
}
