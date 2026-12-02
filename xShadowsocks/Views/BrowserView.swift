import SwiftUI

#if !targetEnvironment(simulator)
import WebKit
import Network
#endif

// MARK: - Browser

/// A web view used to sanity-check the local proxy.
///
/// The core listens on loopback, so the web view is pointed at that port through
/// `WKWebsiteDataStore.proxyConfigurations` — no URL rewriting or JS patching.
struct BrowserView: View {
    #if targetEnvironment(simulator)
    var body: some View {
        ContentUnavailableView(
            "浏览器在模拟器中不可用",
            systemImage: "safari",
            description: Text("请在真机上使用")
        )
        .navigationTitle("内置浏览器")
        .navigationBarTitleDisplayMode(.inline)
    }
    #else
    @State private var urlString: String = "https://www.google.com.hk"
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var loadToken = UUID()
    @State private var proxyEndpoint: LocalProxyEndpoint = .direct
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ProxyWebView(
                urlString: $urlString,
                isLoading: $isLoading,
                errorMessage: $errorMessage,
                loadToken: loadToken,
                proxyEndpoint: proxyEndpoint,
            )
            .id(proxyEndpoint)
            .ignoresSafeArea()

            if let error = errorMessage, !isLoading {
                ContentUnavailableView(
                    "加载失败",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            }

            floatingControls
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            proxyEndpoint = LocalProxyEndpoint.current()
        }
    }

    /// Back button, address field and status float above the page so the web
    /// content keeps the whole screen.
    private var floatingControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("返回")

                HStack(spacing: 6) {
                    TextField("输入网址", text: $urlString)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { go() }

                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button {
                            go()
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 20))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .disabled(urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("前往")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.horizontal, 12)

            Spacer()

            Text(proxyEndpoint.description)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 8)
        }
    }

    private func go() {
        var trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let lowered = trimmed.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            guard trimmed.contains("."), !trimmed.contains(" ") else {
                errorMessage = "无效的网址"
                return
            }
            trimmed = "https://\(trimmed)"
        }

        urlString = trimmed
        errorMessage = nil
        // Bumping the token is what actually triggers the load in the representable.
        loadToken = UUID()
    }
    #endif
}

/// Where the in-app browser should send its traffic.
enum LocalProxyEndpoint: Hashable {
    /// No proxy configuration; traffic leaves directly.
    case direct
    /// Talk to the core running in this process.
    case httpConnect(host: String, port: Int)

    @MainActor
    static func current() -> LocalProxyEndpoint {
        guard LocalProxyHost.shared.isRunning else { return .direct }
        return .httpConnect(host: "127.0.0.1", port: LocalProxyHost.shared.proxyPort)
    }

    var description: String {
        switch self {
        case .direct:
            return "未启用本地代理，流量直接访问"
        case .httpConnect(let host, let port):
            return "经本地代理 \(host):\(port)"
        }
    }
}

#if !targetEnvironment(simulator)
struct ProxyWebView: UIViewRepresentable {
    @Binding var urlString: String
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?

    let loadToken: UUID
    let proxyEndpoint: LocalProxyEndpoint

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: ProxyWebView
        var lastLoadedToken: UUID?

        init(_ parent: ProxyWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
            parent.errorMessage = nil
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if let url = webView.url?.absoluteString {
                parent.urlString = url
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            parent.errorMessage = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(
            _ webView: WKWebView,
            didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!
        ) {
            if let url = webView.url?.absoluteString {
                parent.urlString = url
            }
        }

        // Open target="_blank" links in the same web view.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == false {
                webView.load(navigationAction.request)
            }
            return nil
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            parent.isLoading = false
            parent.errorMessage = error.localizedDescription
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: makeConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true

        context.coordinator.lastLoadedToken = loadToken
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.lastLoadedToken != loadToken else { return }
        context.coordinator.lastLoadedToken = loadToken
        if let url = URL(string: urlString) {
            uiView.load(URLRequest(url: url))
        }
    }

    private func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true

        let dataStore = WKWebsiteDataStore.nonPersistent()
        if case .httpConnect(let host, let port) = proxyEndpoint,
           let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) {
            dataStore.proxyConfigurations = [
                ProxyConfiguration(
                    httpCONNECTProxy: .hostPort(host: NWEndpoint.Host(host), port: nwPort)
                )
            ]
        }
        configuration.websiteDataStore = dataStore
        return configuration
    }
}
#endif
