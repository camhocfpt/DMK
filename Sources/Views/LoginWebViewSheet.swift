import SwiftUI
import WebKit

struct LoginWebViewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: ChangePasswordService

    let initialURL: URL
    let onDismiss: () -> Void

    @State private var currentURL: URL
    @State private var isLoading: Bool = true
    @State private var isDetectedLoggedIn: Bool = false
    @State private var reloadToken: UUID = UUID()
    @State private var loadURLRequest: URL? = nil
    @State private var isClearingSession: Bool = false

    init(
        service: ChangePasswordService,
        initialURL: URL = ChangePasswordService.loginURL,
        onDismiss: @escaping () -> Void
    ) {
        self.service = service
        self.initialURL = initialURL
        self.onDismiss = onDismiss
        _currentURL = State(initialValue: initialURL)
        _isDetectedLoggedIn = State(initialValue: service.isLoggedIn)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if isDetectedLoggedIn {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.white)
                        Text("Đã phát hiện đăng nhập! Bạn có thể bấm \"Xong\".")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.green)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.accentColor)
                        Text("Trang web phụ trợ — bạn có thể xem hoặc đăng nhập thủ công tại đây nếu cần.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground))
                }

                if isLoading {
                    ProgressView()
                        .progressViewStyle(LinearProgressViewStyle())
                }

                LoginWebContainer(
                    initialURL: initialURL,
                    reloadToken: reloadToken,
                    pendingURL: $loadURLRequest,
                    currentURL: $currentURL,
                    isLoading: $isLoading,
                    isLoggedIn: $isDetectedLoggedIn
                )

                Divider()

                HStack(spacing: 12) {
                    Button {
                        reloadToken = UUID()
                    } label: {
                        Label("Tải lại", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                    .disabled(isClearingSession)

                    Spacer()

                    Button {
                        loadURLRequest = ChangePasswordService.changePasswordURL
                    } label: {
                        Label("Mở Đổi MK", systemImage: "key.fill")
                            .font(.caption)
                    }
                    .disabled(isClearingSession)

                    Spacer()

                    Button(role: .destructive) {
                        Task {
                            isClearingSession = true
                            await service.clearSession()
                            isDetectedLoggedIn = false
                            loadURLRequest = ChangePasswordService.loginURL
                            isClearingSession = false
                        }
                    } label: {
                        if isClearingSession {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Label("Đăng xuất", systemImage: "arrow.right.square")
                                .font(.caption)
                        }
                    }
                    .disabled(isClearingSession)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(.systemBackground))
            }
            .navigationTitle("Đăng nhập Web")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Xong")
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onDisappear {
            onDismiss()
        }
    }
}

private struct LoginWebContainer: UIViewRepresentable {
    let initialURL: URL
    let reloadToken: UUID
    @Binding var pendingURL: URL?
    @Binding var currentURL: URL
    @Binding var isLoading: Bool
    @Binding var isLoggedIn: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = ChangePasswordService.mobileUserAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true

        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            webView.reload()
        }

        if let nextURL = pendingURL {
            DispatchQueue.main.async {
                self.pendingURL = nil
            }
            webView.load(URLRequest(url: nextURL))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let parent: LoginWebContainer
        var lastReloadToken: UUID?

        init(parent: LoginWebContainer) {
            self.parent = parent
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            completionHandler()
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                if let url = webView.url {
                    self.parent.currentURL = url
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                if let url = webView.url {
                    self.parent.currentURL = url
                }
            }
            detectLoginStatus(in: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        private func detectLoginStatus(in webView: WKWebView) {
            let urlString = webView.url?.absoluteString.lowercased() ?? ""
            if urlString.contains("change-password") {
                let checkFormJS = "document.querySelectorAll('input[type=\"password\"]').length >= 3;"
                webView.evaluateJavaScript(checkFormJS) { [weak self] result, _ in
                    guard let self else { return }
                    if let ok = result as? Bool, ok {
                        DispatchQueue.main.async {
                            self.parent.isLoggedIn = true
                        }
                    }
                }
                return
            }

            if urlString.contains("login.html") {
                return
            }

            let js = """
            (function() {
                var html = (document.body ? document.body.innerHTML : '').toLowerCase();
                var hasLogout = html.indexOf('thoát') !== -1 || html.indexOf('logout') !== -1 || html.indexOf('đăng xuất') !== -1;
                var hasChangePwdLink = html.indexOf('change-password') !== -1 || html.indexOf('đổi mật khẩu') !== -1;
                return hasLogout && hasChangePwdLink;
            })();
            """
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self else { return }
                if let loggedIn = result as? Bool, loggedIn {
                    DispatchQueue.main.async {
                        self.parent.isLoggedIn = true
                    }
                }
            }
        }
    }
}
