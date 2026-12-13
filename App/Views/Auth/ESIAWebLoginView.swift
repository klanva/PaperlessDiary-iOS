import SwiftUI
import WebKit

private enum ESIAWebCommand: Equatable {
    case reload
    case back
    case forward
}

struct ESIAWebLoginView: View {
    let initialURL: URL
    var onCancel: (() -> Void)? = nil
    let onTokenCaptured: (String, [String: String]) -> Void

    static func clearBrowserSessionData() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var currentHost: String = ""
    @State private var isLoadingPage = true
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var loadError: String?
    @State private var commandSeq = 0
    @State private var lastCommand: ESIAWebCommand = .reload

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                WebViewContainer(
                    initialURL: initialURL,
                    commandSeq: commandSeq,
                    lastCommand: lastCommand,
                    currentHost: $currentHost,
                    isLoading: $isLoadingPage,
                    canGoBack: $canGoBack,
                    canGoForward: $canGoForward,
                    loadError: $loadError,
                    onTokenCaptured: { token, cookies in
                        onTokenCaptured(token, cookies)
                        if onCancel == nil { dismiss() }
                    }
                )

                if isLoadingPage {
                    ProgressView("Загрузка…").padding(10)
                        .floatingGlassCapsule(interactive: false).padding(.top, 8).allowsHitTesting(false)
                }

                if let err = loadError {
                    VStack(spacing: 14) {
                        Spacer()
                        ContentUnavailableView {
                            Label("Не удалось загрузить страницу", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(err)
                        } actions: {
                            Button("Повторить") {
                                loadError = nil
                                send(.reload)
                            }
                            .adaptiveGlassButton(prominent: true)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
                }
            }
            .navigationTitle("Госуслуги (ЕСИА)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if let onCancel { onCancel() } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Госуслуги")
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 3) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                            Text(currentHost.isEmpty ? initialURL.host ?? "" : currentHost)
                                .font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Назад", systemImage: "chevron.left") {
                        send(.back)
                    }
                    .disabled(!canGoBack)

                    Button("Обновить", systemImage: "arrow.clockwise") {
                        loadError = nil
                        send(.reload)
                    }
                }
            }
        }
    }

    private func send(_ cmd: ESIAWebCommand) {
        lastCommand = cmd
        commandSeq += 1
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let initialURL: URL
    let commandSeq: Int
    let lastCommand: ESIAWebCommand
    @Binding var currentHost: String
    @Binding var isLoading: Bool
    @Binding var canGoBack: Bool
    @Binding var canGoForward: Bool
    @Binding var loadError: String?
    let onTokenCaptured: (String, [String: String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastCommandSeq != commandSeq {
            context.coordinator.lastCommandSeq = commandSeq
            switch lastCommand {
            case .reload:
                if uiView.url == nil {
                    uiView.load(URLRequest(url: initialURL))
                } else {
                    uiView.reload()
                }
            case .back:
                if uiView.canGoBack { uiView.goBack() }
            case .forward:
                if uiView.canGoForward { uiView.goForward() }
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.cancel()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebViewContainer
        private var finished = false
        private var pendingFinishWork: Task<Void, Never>?
        var lastCommandSeq: Int

        func cancel() {
            finished = true
            pendingFinishWork?.cancel()
        }

        private static func isSchoolDomain(_ domain: String) -> Bool {
            let host = domain.lowercased()
            return host == "petersburgedu.ru" || host.hasSuffix(".petersburgedu.ru")
        }

        init(parent: WebViewContainer) {
            self.parent = parent
            self.lastCommandSeq = parent.commandSeq
        }

        // Open target="_blank" or window.open() OAuth links inside the same WKWebView instead of silently dropping them.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               !["https", "about", "data", "blob"].contains(scheme) {
                // Prevent WebKit unsupported-URL errors when Gosuslugi offers deep links to its native app.
                decisionHandler(.cancel)
                return
            }
            if navigationAction.targetFrame?.isMainFrame == true,
               let host = navigationAction.request.url?.host, !host.isEmpty {
                Task { @MainActor in
                    self.parent.currentHost = host
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.isLoading = true
                self.parent.loadError = nil
                self.parent.canGoBack = webView.canGoBack
                self.parent.canGoForward = webView.canGoForward
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.isLoading = false
                self.parent.canGoBack = webView.canGoBack
                self.parent.canGoForward = webView.canGoForward
                if let host = webView.url?.host, !host.isEmpty {
                    self.parent.currentHost = host
                }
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

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        private func handleError(_ error: Error) {
            let nsErr = error as NSError
            if nsErr.code == NSURLErrorCancelled || nsErr.code == 102 {
                return
            }
            Task { @MainActor in
                self.parent.isLoading = false
                self.parent.loadError = error.localizedDescription
            }
        }

        private func inspectCookies(in webView: WKWebView) {
            guard !finished else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                var jar: [String: String] = [:]
                for c in cookies {
                    let dom = c.domain.lowercased()
                    if Self.isSchoolDomain(dom) && !c.value.isEmpty {
                        jar[c.name] = c.value
                    }
                }
                guard let rawJWT = jar["X-JWT-Token"],
                      !rawJWT.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }

                let decoded = (rawJWT.removingPercentEncoding ?? rawJWT)
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                // If both X-JWT-Token and sso-key are already captured, finish immediately;
                // otherwise give the final redirect 250ms to flush sso-key for background refresh.
                if let sso = jar["sso-key"], !sso.isEmpty {
                    self.completeCapture(jwt: decoded, jar: jar)
                } else {
                    self.pendingFinishWork?.cancel()
                    self.pendingFinishWork = Task { @MainActor [weak self, weak webView] in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled, let self, let webView, !self.finished else { return }
                        let latest = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                        guard !Task.isCancelled, !self.finished else { return }
                        var merged = jar
                        for c in latest where Self.isSchoolDomain(c.domain) && !c.value.isEmpty {
                            merged[c.name] = c.value
                        }
                        let finalRaw = merged["X-JWT-Token"] ?? rawJWT
                        let finalJWT = (finalRaw.removingPercentEncoding ?? finalRaw)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        self.completeCapture(jwt: finalJWT, jar: merged)
                    }
                }
            }
        }

        private func completeCapture(jwt: String, jar: [String: String]) {
            guard !finished else { return }
            finished = true
            pendingFinishWork?.cancel()
            Task { @MainActor in
                self.parent.onTokenCaptured(jwt, jar)
            }
        }
    }
}
