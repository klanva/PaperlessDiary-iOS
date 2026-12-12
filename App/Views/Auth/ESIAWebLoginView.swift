import SwiftUI
import WebKit

struct ESIAWebLoginView: View {
    let initialURL: URL
    let onTokenCaptured: (String, [String: String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentURLText: String = ""
    @State private var isLoadingPage = true
    @State private var reloadTrigger = 0

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                WebViewContainer(
                    initialURL: initialURL,
                    reloadTrigger: reloadTrigger,
                    currentURLText: $currentURLText,
                    isLoading: $isLoadingPage,
                    onTokenCaptured: { token, cookies in
                        onTokenCaptured(token, cookies)
                        dismiss()
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                if isLoadingPage {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .navigationTitle("Госуслуги (ЕСИА)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Обновить", systemImage: "arrow.clockwise") {
                        reloadTrigger += 1
                    }
                }
            }
        }
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let initialURL: URL
    let reloadTrigger: Int
    @Binding var currentURLText: String
    @Binding var isLoading: Bool
    let onTokenCaptured: (String, [String: String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let parent: WebViewContainer
        private var finished = false
        var lastReloadTrigger: Int

        init(parent: WebViewContainer) {
            self.parent = parent
            self.lastReloadTrigger = parent.reloadTrigger
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.isLoading = true
                self.parent.currentURLText = webView.url?.absoluteString ?? ""
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.isLoading = false
                self.parent.currentURLText = webView.url?.absoluteString ?? ""
            }
            inspectCookies(in: webView)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            inspectCookies(in: webView)
            decisionHandler(.allow)
        }

        private func inspectCookies(in webView: WKWebView) {
            guard !finished else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                var jar: [String: String] = [:]
                for c in cookies {
                    let dom = c.domain.lowercased()
                    if dom.contains("petersburgedu.ru") {
                        jar[c.name] = c.value
                    }
                }
                if let rawJWT = jar["X-JWT-Token"], !rawJWT.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.finished = true
                    let decoded = rawJWT.removingPercentEncoding ?? rawJWT
                    Task { @MainActor in
                        self.parent.onTokenCaptured(decoded, jar)
                    }
                }
            }
        }
    }
}
