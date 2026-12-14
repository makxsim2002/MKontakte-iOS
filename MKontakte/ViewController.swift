import UIKit
import WebKit
import AVFoundation

class ViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    private let startURL = URL(string: "https://mkontakte.ru/?page=chats&app_mode=1&ios_app=1")!
    private let allowedHost = "mkontakte.ru"

    private var webView: WKWebView!
    private var isInActiveCall: Bool = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 10/255, green: 14/255, blue: 23/255, alpha: 1.0)

        requestHardwarePermissionsOnce()
        setupWebView()
        webView.load(URLRequest(url: startURL))
    }

    private func requestHardwarePermissionsOnce() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        AVCaptureDevice.requestAccess(for: .video) { _ in }
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let ucc = WKUserContentController()
        ucc.add(self, name: "MKiOSBridge")

        // Авто-мост с index.php: отслеживает активный звонок и включает фоновый режим AVAudioSession
        let bridgeJS = """
        (function() {
            if (window.__mkIosNativeHook) return;
            window.__mkIosNativeHook = true;
            try { localStorage.setItem('mk_media_perm_prompted_v226', 'granted'); } catch (e) {}
            window.MKiOSNative = true;
            var lastInCall = false;
            setInterval(function() {
                var inCall = Boolean((typeof activeCallId !== 'undefined' && activeCallId) || (typeof activeGroupCallId !== 'undefined' && activeGroupCallId));
                if (inCall !== lastInCall) {
                    lastInCall = inCall;
                    try {
                        window.webkit.messageHandlers.MKiOSBridge.postMessage({ type: 'callState', active: inCall });
                    } catch (e) {}
                }
            }, 800);
        })();
        """
        let userScript = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        ucc.addUserScript(userScript)
        config.userContentController = ucc

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 10/255, green: 14/255, blue: 23/255, alpha: 1.0)
        webView.scrollView.backgroundColor = UIColor(red: 10/255, green: 14/255, blue: 23/255, alpha: 1.0)
        webView.scrollView.bounces = false
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1 MKontakteiOSApp/2.5"

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    // MARK: - Автоматическая выдача микрофона и камеры БЕЗ повторных окон на iPhone!
    @available(iOS 15.0, *)
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let host = origin.host.lowercased()
        if host == allowedHost || host.hasSuffix(".\(allowedHost)") {
            decisionHandler(.grant)
        } else {
            decisionHandler(.deny)
        }
    }

    // MARK: - Обработка состояния звонка из JS
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "MKiOSBridge",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        if type == "callState", let active = body["active"] as? Bool {
            isInActiveCall = active
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = active
                let session = AVAudioSession.sharedInstance()
                do {
                    if active {
                        try session.setCategory(.playAndRecord, mode: .videoChat, options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers])
                        try session.setActive(true)
                    }
                } catch {
                    print("[MKontakte] AudioSession callState error: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Внешние ссылки открываем в Safari
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let url = navigationAction.request.url, let host = url.host?.lowercased() {
            if host == allowedHost || host.hasSuffix(".\(allowedHost)") {
                decisionHandler(.allow)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
}
