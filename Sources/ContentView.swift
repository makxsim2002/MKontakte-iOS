import SwiftUI
import WebKit
import AVFoundation

struct ContentView: View {
    @State private var isLoading = true
    @State private var loadError: String? = nil
    @State private var reloadTrigger = UUID()

    private let appURL = URL(string: "https://mkontakte.ru/?page=chats&ios_app=1")!

    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.075, blue: 0.13)
                .ignoresSafeArea()

            MKWebView(
                url: appURL,
                isLoading: $isLoading,
                loadError: $loadError,
                reloadTrigger: reloadTrigger
            )
            .ignoresSafeArea(.container, edges: .bottom)

            if isLoading {
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.0, green: 0.52, blue: 1.0), Color(red: 0.49, green: 0.23, blue: 0.93)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 78, height: 78)
                            .shadow(color: Color.blue.opacity(0.45), radius: 18, x: 0, y: 6)
                        Text("MK")
                            .font(.system(size: 32, weight: .heavy, design: .rounded))
                            .foregroundColor(.white)
                    }
                    Text("MKontakte")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                    ProgressView()
                        .tint(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.055, green: 0.075, blue: 0.13).opacity(0.96))
                .transition(.opacity)
            }

            if let err = loadError {
                VStack(spacing: 16) {
                    Text("Нет связи с сервером")
                        .font(.title3.bold())
                        .foregroundColor(.white)
                    Text(err)
                        .font(.footnote)
                        .foregroundColor(.gray)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("Повторить") {
                        loadError = nil
                        isLoading = true
                        reloadTrigger = UUID()
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.055, green: 0.075, blue: 0.13))
            }
        }
        .animation(.easeOut(duration: 0.25), value: isLoading)
    }
}

struct MKWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    @Binding var loadError: String?
    let reloadTrigger: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        // Native JS Bridge (VKIOSBridge — integrates directly with mkontakte.ru calls)
        config.userContentController.add(context.coordinator, name: "VKIOSBridge")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.055, green: 0.075, blue: 0.13, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1 MKontakteIOS/2.1"

        // Pull-to-refresh
        let refresh = UIRefreshControl()
        refresh.tintColor = .white
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handleRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        context.coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReload != reloadTrigger {
            context.coordinator.lastReload = reloadTrigger
            uiView.load(URLRequest(url: url))
        }
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: MKWebView
        weak var webView: WKWebView?
        var lastReload: UUID

        init(_ parent: MKWebView) {
            self.parent = parent
            self.lastReload = parent.reloadTrigger
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                sender.endRefreshing()
            }
        }

        // Auto-grant camera & microphone for mkontakte.ru so iOS never prompts repeatedly!
        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            let host = origin.host.lowercased()
            if host == "mkontakte.ru" || host.hasSuffix(".mkontakte.ru") {
                decisionHandler(.grant)
            } else {
                decisionHandler(.prompt)
            }
        }

        // Handle target="_blank" links cleanly
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let reqUrl = navigationAction.request.url {
                if reqUrl.host?.lowercased().contains("mkontakte.ru") == true {
                    webView.load(navigationAction.request)
                } else {
                    UIApplication.shared.open(reqUrl)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            parent.loadError = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.code == NSURLErrorCancelled { return }
            parent.isLoading = false
            parent.loadError = error.localizedDescription
        }

        // Native bridge from index.php (VKIOSBridge): keeps screen awake & audio active during WebRTC calls
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "VKIOSBridge", let dict = message.body as? [String: Any] else { return }
            let state = (dict["state"] as? String) ?? ""
            DispatchQueue.main.async {
                if state == "active" {
                    UIApplication.shared.isIdleTimerDisabled = true
                    try? AVAudioSession.sharedInstance().setActive(true)
                } else if state == "ended" {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
        }
    }
}
