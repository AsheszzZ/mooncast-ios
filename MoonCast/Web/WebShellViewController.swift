import SwiftUI
import UIKit
import WebKit

/// Hosts the MoonCast responsive web frontend in a WKWebView and bridges it to native features.
final class WebShellViewController: UIViewController {
    private(set) var origin: String

    private var webView: WKWebView!
    private var progressView: UIProgressView!
    private var progressObservation: NSKeyValueObservation?

    private var errorView: UIView!
    private var errorMessageLabel: UILabel!

    private var lastLightBackground = false
    private var toastLabel: UILabel?
    private var toastWorkItem: DispatchWorkItem?

    init(origin: String) {
        self.origin = origin
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        lastLightBackground ? .darkContent : .lightContent
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.darkBackgroundUIColor
        setupWebView()
        setupProgressView()
        setupErrorView()
        loadHome()
    }

    // MARK: - Setup

    private func setupWebView() {
        let versionName = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let versionCode = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.applicationNameForUserAgent = "MoonCastIOS/\(versionName)"

        let controller = WKUserContentController()
        controller.add(self, name: "mooncast")
        let script = WKUserScript(
            source: BridgeScript.source(versionName: versionName, versionCode: versionCode),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        controller.addUserScript(script)
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.backgroundColor = Theme.darkBackgroundUIColor
        webView.backgroundColor = Theme.darkBackgroundUIColor
        webView.isOpaque = true
        self.webView = webView
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            let value = Float(change.newValue ?? 0)
            DispatchQueue.main.async {
                self?.updateProgress(value)
            }
        }
    }

    private func setupProgressView() {
        let progress = UIProgressView(progressViewStyle: .bar)
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.progressTintColor = Theme.accentUIColor
        progress.trackTintColor = .clear
        progress.isHidden = true
        progressView = progress
        view.addSubview(progress)
        NSLayoutConstraint.activate([
            progress.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2),
        ])
    }

    private func setupErrorView() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = Theme.darkBackgroundUIColor
        container.isHidden = true
        errorView = container
        view.addSubview(container)

        let icon = UIImageView(image: UIImage(systemName: "wifi.exclamationmark"))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = Theme.accentUIColor
        icon.contentMode = .scaleAspectFit
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 52),
            icon.heightAnchor.constraint(equalToConstant: 52),
        ])

        let title = UILabel()
        title.text = "页面加载失败"
        title.textColor = .white
        title.font = .systemFont(ofSize: 19, weight: .bold)
        title.textAlignment = .center

        let message = UILabel()
        message.textColor = UIColor(hex: 0x94A3B8)
        message.font = .systemFont(ofSize: 13, weight: .regular)
        message.numberOfLines = 0
        message.textAlignment = .center
        errorMessageLabel = message

        let retry = makeErrorButton(title: "重试", filled: true)
        retry.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)

        let changeServer = makeErrorButton(title: "切换服务器", filled: false)
        changeServer.addTarget(self, action: #selector(handleChangeServerTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [icon, title, message, retry, changeServer])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.setCustomSpacing(6, after: title)
        stack.setCustomSpacing(22, after: message)
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -32),
            message.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
    }

    private func makeErrorButton(title: String, filled: Bool) -> UIButton {
        var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.title = title
        config.baseBackgroundColor = filled ? Theme.accentUIColor : UIColor(hex: 0x1E293B)
        config.baseForegroundColor = .white
        config.cornerStyle = .large
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)
        return UIButton(configuration: config)
    }

    // MARK: - Loading

    private func loadHome() {
        hideError()
        guard let url = URL(string: origin + "/") else {
            showError("服务器地址无效")
            return
        }
        DiagnosticLog.shared.info("web", "load \(origin)")
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 25)
        request.setValue("MoonCastIOS", forHTTPHeaderField: "X-MoonCast-Client")
        webView.load(request)
    }

    private func reloadWeb() {
        hideError()
        DiagnosticLog.shared.info("web", "reload \(origin)")
        if webView.url == nil, let url = URL(string: origin + "/") {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    private func updateProgress(_ value: Float) {
        if value > 0.05 && value < 1.0 {
            progressView.isHidden = false
            progressView.setProgress(value, animated: true)
        } else if value >= 1.0 {
            progressView.setProgress(1.0, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.progressView.isHidden = true
            }
        }
    }

    private func showError(_ message: String) {
        progressView?.isHidden = true
        errorMessageLabel?.text = message
        errorView?.isHidden = false
        DiagnosticLog.shared.error("web", "load failed: \(message)")
    }

    private func hideError() {
        errorView?.isHidden = true
    }

    // MARK: - Theme

    private func updateTheme(lightBackground: Bool) {
        lastLightBackground = lightBackground
        let background = lightBackground ? Theme.lightBackgroundUIColor : Theme.darkBackgroundUIColor
        view.backgroundColor = background
        webView?.backgroundColor = background
        webView?.scrollView.backgroundColor = background
        errorView?.backgroundColor = background
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - Actions

    @objc private func handleRetryTapped() {
        hideError()
        loadHome()
    }

    @objc private func handleChangeServerTapped() {
        presentSettings()
    }

    private func presentSettings() {
        let view = SettingsView(
            initialOrigin: origin,
            onClose: { [weak self] in
                self?.dismiss(animated: true, completion: nil)
            },
            onApplyServer: { [weak self] newOrigin in
                self?.applyServerChange(newOrigin)
            },
            onReload: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.reloadWeb()
                }
            },
            onLogout: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.performLogout()
                }
            },
            onCopyLogs: { [weak self] in
                self?.copyLogs()
            }
        )
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true, completion: nil)
    }

    private func applyServerChange(_ newOrigin: String) {
        guard let normalized = AppSettings.normalizeServerURL(newOrigin) else {
            showToast("服务器地址格式不正确")
            return
        }
        AppSettings.shared.serverURL = normalized
        AppSettings.shared.rememberServer(normalized)
        AppSettings.shared.authToken = nil
        origin = normalized
        dismiss(animated: true) { [weak self] in
            self?.clearWebsiteData {
                self?.reloadWeb()
            }
        }
    }

    private func clearWebsiteData(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        store.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: Date(timeIntervalSince1970: 0)
        ) {
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func performLogout() {
        AppSettings.shared.authToken = nil
        let store = webView.configuration.websiteDataStore.httpCookieStore
        store.getAllCookies { cookies in
            let group = DispatchGroup()
            for cookie in cookies {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) { [weak self] in
                self?.reloadWeb()
            }
        }
    }

    private func copyLogs() {
        UIPasteboard.general.string = DiagnosticLog.shared.snapshot()
        showToast("诊断日志已复制到剪贴板")
    }

    private func showToast(_ text: String) {
        toastWorkItem?.cancel()
        toastLabel?.removeFromSuperview()

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.textColor = .white
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.backgroundColor = UIColor(hex: 0x0F172A, alpha: 0.92)
        label.layer.cornerRadius = 12
        label.layer.masksToBounds = true
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -86),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),
        ])
        toastLabel = label

        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.25, animations: {
                self?.toastLabel?.alpha = 0
            }, completion: { _ in
                self?.toastLabel?.removeFromSuperview()
                self?.toastLabel = nil
            })
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    // MARK: - Player bridge

    private func handleOpenPlayer(json: String) {
        guard let payload = PlayerPayload.parse(jsonString: json) else {
            presentSimpleAlert(title: "播放失败", message: "播放参数无效")
            return
        }
        let hasFid = payload.fid.nonEmpty != nil
        let current = payload.episodes.indices.contains(payload.currentIndex) ? payload.episodes[payload.currentIndex] : nil
        let hasEpisodeTarget = current.map { $0.fid.nonEmpty != nil || $0.shareFid.nonEmpty != nil || payload.shareUrl.nonEmpty != nil } ?? false
        guard hasFid || hasEpisodeTarget else {
            presentSimpleAlert(title: "播放失败", message: "缺少播放文件")
            return
        }

        // Read fresh cookies from the web view so the native player's API calls are authenticated.
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        cookieStore.getAllCookies { [weak self] cookies in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let host = URL(string: self.origin)?.host?.lowercased() ?? ""
                var cookieParts: [String] = []
                var token = AppSettings.shared.authToken
                for cookie in cookies {
                    let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    let matches = !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
                    if matches {
                        cookieParts.append("\(cookie.name)=\(cookie.value)")
                        if cookie.name == "mooncast_token" {
                            token = cookie.value
                        }
                    }
                }
                if let payloadToken = payload.authToken.nonEmpty {
                    token = payloadToken
                    AppSettings.shared.authToken = payloadToken
                }
                let api = MoonCastAPI(
                    origin: self.origin,
                    token: token,
                    cookieHeader: cookieParts.joined(separator: "; ")
                )
                let player = NativePlayerViewController(payload: payload, api: api, origin: self.origin)
                player.onFinish = { [weak self] result in
                    self?.handlePlayerFinished(result)
                }
                player.modalPresentationStyle = .fullScreen
                self.present(player, animated: true, completion: nil)
            }
        }
    }

    private func handlePlayerFinished(_ result: PlayerResult) {
        let dict: [String: Any] = [
            "mediaKey": result.mediaKey,
            "positionSec": result.positionSec,
            "durationSec": result.durationSec,
            "episodeName": result.episodeName,
            "sessionId": result.sessionId,
        ]
        DiagnosticLog.shared.info(
            "web",
            "onPlayerClosed mediaKey=\(result.mediaKey) pos=\(Int(result.positionSec))s dur=\(Int(result.durationSec))s previewDestroyed=\(result.previewDestroyed)"
        )
        webView?.callAsyncJavaScript(
            "window.__mooncastNativeCallback && window.__mooncastNativeCallback('onPlayerClosed', payload);",
            arguments: ["payload": dict],
            in: nil,
            in: .page,
            completionHandler: nil
        )
        if result.previewDestroyed {
            webView?.callAsyncJavaScript(
                "window.__mooncastNativeCallback && window.__mooncastNativeCallback('onPreviewDestroyed', {});",
                arguments: [:],
                in: nil,
                in: .page,
                completionHandler: nil
            )
        }
    }

    private func handleAuthToken(_ token: String) {
        if token.isEmpty {
            AppSettings.shared.authToken = nil
            let store = webView.configuration.websiteDataStore.httpCookieStore
            store.getAllCookies { cookies in
                for cookie in cookies where cookie.name == "mooncast_token" {
                    store.delete(cookie, completionHandler: nil)
                }
            }
            DiagnosticLog.shared.info("auth", "native token cleared")
            return
        }
        AppSettings.shared.authToken = token
        // Mirror the token cookie into the web view store as well (server normally sets it via Set-Cookie).
        if let host = URL(string: origin)?.host {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: "mooncast_token",
                .value: token,
                .domain: host,
                .path: "/",
            ]
            if origin.lowercased().hasPrefix("https://") {
                properties[.secure] = "TRUE"
            }
            if let expires = Calendar.current.date(byAdding: .day, value: 30, to: Date()) {
                properties[.expires] = expires
            }
            if let cookie = HTTPCookie(properties: properties) {
                webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie, completionHandler: nil)
            }
        }
        DiagnosticLog.shared.info("auth", "native token synced")
    }

    private func presentSimpleAlert(title: String, message: String) {
        guard presentedViewController == nil else {
            showToast(message)
            return
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}

// MARK: - WKScriptMessageHandler

extension WebShellViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mooncast" else { return }
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        let payload = body["payload"]

        switch action {
        case "openPlayer":
            if let json = payload as? String {
                handleOpenPlayer(json: json)
            }
        case "openServerSettings":
            if presentedViewController == nil {
                presentSettings()
            }
        case "checkUpdate":
            presentSimpleAlert(title: "检查更新", message: "iOS 客户端暂未接入应用内更新，请下载新的安装包覆盖安装。")
        case "copyDiagnosticLogs":
            copyLogs()
        case "syncAuthToken":
            handleAuthToken((payload as? String) ?? "")
        case "setStatusBarDarkIcons":
            let lightBackground: Bool
            if let flag = payload as? Bool {
                lightBackground = flag
            } else if let number = payload as? NSNumber {
                lightBackground = number.boolValue
            } else {
                lightBackground = true
            }
            updateTheme(lightBackground: lightBackground)
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension WebShellViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // keep the error panel until the navigation actually commits
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hideError()
        progressView?.isHidden = true
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DiagnosticLog.shared.warn("web", "content process terminated, reloading")
        reloadWeb()
    }

    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }
        let description = nsError.localizedDescription
        showError("检查网络或服务器地址后重试。\n\n\(description)")
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "blob" || scheme == "data" || scheme == "javascript" {
            decisionHandler(.allow)
            return
        }
        if scheme == "http" || scheme == "https" {
            let ownHost = URL(string: origin)?.host?.lowercased() ?? ""
            if let targetHost = url.host?.lowercased(), !ownHost.isEmpty, targetHost == ownHost {
                decisionHandler(.allow)
            } else {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
            }
            return
        }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        decisionHandler(.cancel)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            let scheme = url.scheme?.lowercased() ?? ""
            let ownHost = URL(string: origin)?.host?.lowercased() ?? ""
            if scheme == "about" || scheme == "blob" || scheme == "data" {
                // ignore auxiliary windows
            } else if (scheme == "http" || scheme == "https"), let targetHost = url.host?.lowercased(), targetHost == ownHost {
                webView.load(navigationAction.request)
            } else if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
        return nil
    }
}

// MARK: - WKUIDelegate (JS dialogs)

extension WebShellViewController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard presentedViewController == nil else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true, completion: nil)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true, completion: nil)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        guard presentedViewController == nil else {
            completionHandler(nil)
            return
        }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = defaultText
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text ?? defaultText ?? "")
        })
        present(alert, animated: true, completion: nil)
    }
}
