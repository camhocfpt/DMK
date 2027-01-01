import Foundation
import WebKit

struct ChangePasswordRequest {
    let username: String
    let oldPassword: String
    let newPassword: String
}

enum ChangePasswordResult {
    case success(String)
    case failure(String)
    case sessionExpired
}

@MainActor
final class ChangePasswordService: NSObject, ObservableObject {
    static let changePasswordURL = URL(string: "https://haitactihon.com/forum/change-password.html")!
    static let loginURL = URL(string: "https://haitactihon.com/forum/login.html")!
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1"

    @Published var isBusy: Bool = false
    @Published var isLoggedIn: Bool = false
    @Published var webLoggedInUser: String? = nil
    @Published var statusText: String = "Sẵn sàng đổi mật khẩu"

    private let webView: WKWebView
    private let httpClient = DirectHTTPClient()
    private var activeTaskState: TaskState = .idle
    private var pendingContinuation: CheckedContinuation<ChangePasswordResult, Never>?
    private var pendingRequest: ChangePasswordRequest?
    private var timeoutWorkItem: DispatchWorkItem?
    private var ajaxFallbackWorkItem: DispatchWorkItem?
    private var hasAttemptedAutoLogin: Bool = false

    private enum TaskState {
        case idle
        case checkingSession
        case loadingForm
        case loadingLoginForm
        case waitingLoginResult
        case waitingSubmitResult
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        self.webView.customUserAgent = Self.mobileUserAgent
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
    }

    func checkSession() async -> Bool {
        guard !isBusy else { return isLoggedIn }
        isBusy = true
        statusText = "Đang kiểm tra phiên đăng nhập..."
        activeTaskState = .checkingSession

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<ChangePasswordResult, Never>) in
            self.pendingContinuation = continuation
            self.startTimeout(seconds: 15, message: "Hết thời gian kết nối đến haitactihon.com")
            var req = URLRequest(url: Self.changePasswordURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            self.webView.load(req)
        }

        isBusy = false
        switch result {
        case .success:
            isLoggedIn = true
            if let webUser = webLoggedInUser, !webUser.isEmpty {
                statusText = "Đã đăng nhập (\(webUser))"
            } else {
                statusText = "Đã đăng nhập sẵn sàng"
            }
            return true
        case .sessionExpired:
            isLoggedIn = false
            webLoggedInUser = nil
            statusText = "Chưa đăng nhập hoặc phiên đã hết hạn"
            return false
        case .failure(let msg):
            statusText = msg
            return isLoggedIn
        }
    }

    func changePassword(_ request: ChangePasswordRequest) async -> ChangePasswordResult {
        guard !isBusy else {
            return .failure("Đang xử lý yêu cầu khác, vui lòng đợi.")
        }

        isBusy = true
        statusText = "Đang đổi mật khẩu..."

        // Luồng chính: Gọi HTTP API trực tiếp siêu nhanh (~0.5-1s), không tải giao diện web
        let httpOutcome = await httpClient.changePassword(request)
        switch httpOutcome {
        case .success(let msg):
            isLoggedIn = true
            statusText = msg
            isBusy = false
            return .success(msg)
        case .failure(let msg):
            statusText = msg
            isBusy = false
            return .failure(msg)
        case .captchaRequired:
            isLoggedIn = false
            webLoggedInUser = nil
            statusText = "Trang web yêu cầu xác nhận bảo mật."
            isBusy = false
            return .sessionExpired
        case .cloudflareBlocked:
            // Dự phòng ngầm qua WKWebView nếu Cloudflare kiểm tra kết nối HTTP thuần
            break
        }

        statusText = "Đang đổi mật khẩu..."
        pendingRequest = request
        hasAttemptedAutoLogin = false
        activeTaskState = .loadingForm

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<ChangePasswordResult, Never>) in
            self.pendingContinuation = continuation
            self.startTimeout(seconds: 35, message: "Quá thời gian chờ phản hồi từ máy chủ.")
            var urlReq = URLRequest(url: Self.changePasswordURL)
            urlReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            self.webView.load(urlReq)
        }

        isBusy = false
        pendingRequest = nil
        switch result {
        case .success(let msg):
            isLoggedIn = true
            statusText = msg
        case .sessionExpired:
            isLoggedIn = false
            webLoggedInUser = nil
            statusText = "Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại."
        case .failure(let msg):
            statusText = msg
        }

        return result
    }

    func clearSession() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()

        let records: [WKWebsiteDataRecord] = await withCheckedContinuation { continuation in
            store.fetchDataRecords(ofTypes: types) { fetched in
                continuation.resume(returning: fetched)
            }
        }

        let targetRecords = records.filter {
            $0.displayName.localizedCaseInsensitiveContains("haitactihon")
        }

        if !targetRecords.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeData(ofTypes: types, for: targetRecords) {
                    continuation.resume()
                }
            }
        }

        httpClient.clearCookies()
        isLoggedIn = false
        webLoggedInUser = nil
        statusText = "Đã đăng xuất phiên web"
    }

    // MARK: - Internal Helpers

    private func startTimeout(seconds: TimeInterval, message: String) {
        timeoutWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.webView.stopLoading()
            self.finish(with: .failure(message))
        }
        timeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
    }

    private func finish(with result: ChangePasswordResult) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        ajaxFallbackWorkItem?.cancel()
        ajaxFallbackWorkItem = nil
        activeTaskState = .idle
        if let continuation = pendingContinuation {
            pendingContinuation = nil
            continuation.resume(returning: result)
        }
    }

    private func scheduleAjaxFallbackCheck() {
        ajaxFallbackWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.webView.isLoading else { return }
            switch self.activeTaskState {
            case .waitingSubmitResult:
                self.parseSubmitResponse()
            case .waitingLoginResult:
                self.inspectLoginResult()
            default:
                break
            }
        }
        ajaxFallbackWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: workItem)
    }

    private func beginAutoLogin() {
        guard !hasAttemptedAutoLogin else {
            finish(with: .sessionExpired)
            return
        }
        hasAttemptedAutoLogin = true
        activeTaskState = .loadingLoginForm
        statusText = "Đang đổi mật khẩu..."
        var loginReq = URLRequest(url: Self.loginURL)
        loginReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        webView.load(loginReq)
    }

    private func fillAndSubmitLoginForm(with request: ChangePasswordRequest) {
        guard
            let userData = try? JSONSerialization.data(withJSONObject: [request.username]),
            let passData = try? JSONSerialization.data(withJSONObject: [request.oldPassword]),
            let userJSON = String(data: userData, encoding: .utf8),
            let passJSON = String(data: passData, encoding: .utf8)
        else {
            finish(with: .failure("Không thể mã hóa thông tin đăng nhập."))
            return
        }

        let js = """
        (function() {
            var username = (\(userJSON))[0];
            var password = (\(passJSON))[0];

            var loginForm = document.querySelector('form[name="login"]') ||
                document.querySelector('form[action*="do=login"]') ||
                null;

            if (!loginForm) {
                return { status: 'NO_LOGIN_FORM', url: window.location.href };
            }

            // Nếu trang bất ngờ bật CAPTCHA thực sự trong form đăng nhập thì chuyển sang web sheet
            var captchaNodes = loginForm.querySelectorAll('.g-recaptcha, .cf-turnstile, iframe[src*="recaptcha/api2/anchor"], iframe[src*="turnstile"]');
            for (var c = 0; c < captchaNodes.length; c++) {
                var style = window.getComputedStyle(captchaNodes[c]);
                if (style.display !== 'none' && style.visibility !== 'hidden') {
                    return { status: 'CAPTCHA_REQUIRED' };
                }
            }

            function setVal(el, val) {
                if (!el) return;
                el.focus();
                el.value = val;
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
            }

            var userInput = loginForm.querySelector('input[name="user"], #user');
            var passInput = loginForm.querySelector('input[name="pass"], #pass');

            if (!userInput || !passInput) {
                return { status: 'MISSING_LOGIN_FIELDS' };
            }

            setVal(userInput, username);
            setVal(passInput, password);

            var submitBtn = loginForm.querySelector('button[type="submit"], input[type="submit"]');
            if (submitBtn) {
                submitBtn.click();
            } else {
                loginForm.submit();
            }

            return { status: 'SUBMITTED' };
        })();
        """

        webView.evaluateJavaScript(js) { [weak self] value, error in
            guard let self else { return }
            if let error {
                self.finish(with: .failure("Lỗi tự động đăng nhập: \(error.localizedDescription)"))
                return
            }

            guard let dict = value as? [String: Any], let status = dict["status"] as? String else {
                self.finish(with: .failure("Không đọc được trạng thái trang đăng nhập."))
                return
            }

            switch status {
            case "SUBMITTED":
                self.statusText = "Đang xử lý yêu cầu..."
                self.activeTaskState = .waitingLoginResult
                self.scheduleAjaxFallbackCheck()
            case "CAPTCHA_REQUIRED":
                self.finish(with: .sessionExpired)
            default:
                // Có thể trình duyệt đã có sẵn cookie nên login.html tự chuyển hướng
                self.inspectLoginResult()
            }
        }
    }

    private func inspectLoginResult() {
        let js = """
        (function() {
            var hasLogout = Boolean(document.querySelector('a[href*="logout.php"]'));
            var hasChangePwdLink = Boolean(document.querySelector('a[href*="change-password"]'));
            var hasWelcomeTeam = Boolean(document.querySelector('.box_welcome_team'));
            var loggedIn = hasLogout || hasWelcomeTeam || (hasChangePwdLink && !document.querySelector('form[name="login"]'));

            var userLink = document.querySelector('.box_welcome_team a[href*="/forum/user/"]');
            var webUser = userLink ? (userLink.innerText || userLink.textContent || '').trim() : '';

            var loginForm = document.querySelector('form[name="login"]') || document.querySelector('form[action*="do=login"]');
            var captchaRequired = false;
            if (loginForm) {
                var captchaNodes = loginForm.querySelectorAll('.g-recaptcha, .cf-turnstile, iframe[src*="recaptcha/api2/anchor"], iframe[src*="turnstile"]');
                for (var c = 0; c < captchaNodes.length; c++) {
                    var style = window.getComputedStyle(captchaNodes[c]);
                    if (style.display !== 'none' && style.visibility !== 'hidden') {
                        captchaRequired = true;
                        break;
                    }
                }
            }

            var errorMsg = '';
            var boxDetai = document.querySelector('.box_detai');
            if (boxDetai) {
                var clone = boxDetai.cloneNode(true);
                var removeNodes = clone.querySelectorAll('form, script, style');
                for (var r = 0; r < removeNodes.length; r++) {
                    if (removeNodes[r].parentNode) {
                        removeNodes[r].parentNode.removeChild(removeNodes[r]);
                    }
                }
                errorMsg = (clone.innerText || clone.textContent || '').trim().replace(/\\s+/g, ' ');
            }

            if (!errorMsg) {
                var alertNode = document.querySelector('.alert-danger, .alert-warning, .alert');
                if (alertNode) {
                    var txt = (alertNode.innerText || alertNode.textContent || '').trim().replace(/\\s+/g, ' ');
                    var lower = txt.toLowerCase();
                    if (txt.length > 0 && txt.length < 300 && lower.indexOf('sự kiện') === -1 && lower.indexOf('bởi nami') === -1) {
                        errorMsg = txt;
                    }
                }
            }

            return {
                loggedIn: loggedIn,
                webUser: webUser,
                captchaRequired: captchaRequired,
                errorMsg: errorMsg,
                url: window.location.href
            };
        })();
        """

        webView.evaluateJavaScript(js) { [weak self] value, error in
            guard let self else { return }
            if let error {
                self.finish(with: .failure("Không đọc được kết quả đăng nhập: \(error.localizedDescription)"))
                return
            }

            guard let dict = value as? [String: Any] else {
                self.finish(with: .failure("Phản hồi đăng nhập không hợp lệ."))
                return
            }

            if let loggedIn = dict["loggedIn"] as? Bool, loggedIn {
                let webUser = ((dict["webUser"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.isLoggedIn = true
                self.webLoggedInUser = webUser.isEmpty ? nil : webUser
                self.statusText = "Đang xử lý yêu cầu..."
                self.activeTaskState = .loadingForm
                var urlReq = URLRequest(url: Self.changePasswordURL)
                urlReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                self.webView.load(urlReq)
                return
            }

            if let captchaRequired = dict["captchaRequired"] as? Bool, captchaRequired {
                self.finish(with: .sessionExpired)
                return
            }

            let errorMsg = ((dict["errorMsg"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !errorMsg.isEmpty && errorMsg.count <= 300 {
                self.finish(with: .failure(errorMsg))
            } else {
                self.finish(with: .failure("Đăng nhập thất bại. Vui lòng kiểm tra lại Tên tài khoản và Mật khẩu cũ."))
            }
        }
    }

    private func inspectChangePasswordFormAvailable() {
        let js = """
        (function() {
            var hasExactFields = Boolean(
                document.querySelector('input[name="uname"]') &&
                document.querySelector('input[name="oldpass"]') &&
                document.querySelector('input[name="newpass"]') &&
                document.querySelector('input[name="confirmnewpass"]')
            );

            var hasFallbackFields = false;
            if (!hasExactFields) {
                var forms = Array.from(document.querySelectorAll('form'));
                for (var i = 0; i < forms.length; i++) {
                    if (forms[i].querySelectorAll('input[type="password"]').length >= 3) {
                        hasFallbackFields = true;
                        break;
                    }
                }
                if (!hasFallbackFields) {
                    hasFallbackFields = document.querySelectorAll('input[type="password"]').length >= 3;
                }
            }

            var userLink = document.querySelector('.box_welcome_team a[href*="/forum/user/"]');
            var webUser = userLink ? (userLink.innerText || userLink.textContent || '').trim() : '';

            return {
                found: hasExactFields || hasFallbackFields,
                webUser: webUser,
                url: window.location.href
            };
        })();
        """

        webView.evaluateJavaScript(js) { [weak self] value, _ in
            guard let self else { return }
            if let dict = value as? [String: Any], let found = dict["found"] as? Bool {
                if found {
                    let webUser = ((dict["webUser"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    self.webLoggedInUser = webUser.isEmpty ? nil : webUser
                    let msg = webUser.isEmpty ? "Đã đăng nhập" : "Đã đăng nhập (\(webUser))"
                    self.finish(with: .success(msg))
                } else {
                    self.webLoggedInUser = nil
                    self.finish(with: .sessionExpired)
                }
            } else {
                self.webLoggedInUser = nil
                self.finish(with: .sessionExpired)
            }
        }
    }

    private func fillAndSubmitForm(with request: ChangePasswordRequest) {
        guard
            let userData = try? JSONSerialization.data(withJSONObject: [request.username]),
            let oldData = try? JSONSerialization.data(withJSONObject: [request.oldPassword]),
            let newData = try? JSONSerialization.data(withJSONObject: [request.newPassword]),
            let userJSON = String(data: userData, encoding: .utf8),
            let oldJSON = String(data: oldData, encoding: .utf8),
            let newJSON = String(data: newData, encoding: .utf8)
        else {
            finish(with: .failure("Không thể mã hóa dữ liệu biểu mẫu."))
            return
        }

        let js = """
        (function() {
            var username = (\(userJSON))[0];
            var oldPass = (\(oldJSON))[0];
            var newPass = (\(newJSON))[0];

            function setVal(el, val) {
                if (!el) return;
                el.focus();
                el.value = val;
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
            }

            // Ưu tiên chọn đúng name/id thực tế của haitactihon.com/forum/change-password.html
            // (giữ nguyên input hidden name="keyt" trong form khi submit)
            var unameInput = document.querySelector('input[name="uname"], #uname');
            var oldPassInput = document.querySelector('input[name="oldpass"], #pass');
            var newPassInput = document.querySelector('input[name="newpass"], #npass');
            var confirmInput = document.querySelector('input[name="confirmnewpass"], #repass');

            var targetForm = (oldPassInput && oldPassInput.form) || (newPassInput && newPassInput.form) || null;

            if (!targetForm) {
                var forms = Array.from(document.querySelectorAll('form'));
                for (var i = 0; i < forms.length; i++) {
                    if (forms[i].querySelectorAll('input[type="password"]').length >= 3) {
                        targetForm = forms[i];
                        break;
                    }
                }
            }

            if (!targetForm) {
                return { status: 'NO_FORM', url: window.location.href };
            }

            if (!oldPassInput || !newPassInput || !confirmInput) {
                var pwdInputs = Array.from(targetForm.querySelectorAll('input[type="password"]'));
                if (pwdInputs.length < 3) {
                    return { status: 'MISSING_FIELDS', count: pwdInputs.length };
                }
                oldPassInput = oldPassInput || pwdInputs[0];
                newPassInput = newPassInput || pwdInputs[1];
                confirmInput = confirmInput || pwdInputs[2];
            }

            if (!unameInput) {
                var textInputs = Array.from(targetForm.querySelectorAll('input[type="text"], input[type="email"], input:not([type])'))
                    .filter(function(el) {
                        var style = window.getComputedStyle(el);
                        var type = (el.getAttribute('type') || 'text').toLowerCase();
                        var meta = ((el.getAttribute('placeholder') || '') + ' ' + (el.getAttribute('name') || '') + ' ' + (el.getAttribute('id') || '')).toLowerCase();
                        var isHidden = style.display === 'none' || style.visibility === 'hidden' || el.disabled || type === 'hidden' || type === 'search';
                        var isSearchField = meta.indexOf('search') !== -1 || meta.indexOf('tìm') !== -1;
                        return !isHidden && !isSearchField;
                    });

                if (textInputs.length > 0) {
                    unameInput = textInputs.find(function(el) {
                        var meta = ((el.getAttribute('placeholder') || '') + ' ' + (el.getAttribute('name') || '') + ' ' + (el.getAttribute('id') || '')).toLowerCase();
                        return meta.indexOf('user') !== -1 || meta.indexOf('uname') !== -1 || meta.indexOf('account') !== -1 || meta.indexOf('email') !== -1 || meta.indexOf('tài khoản') !== -1 || meta.indexOf('tai khoan') !== -1 || meta.indexOf('tên') !== -1;
                    }) || textInputs[0];
                }
            }

            if (unameInput && username.length > 0) {
                setVal(unameInput, username);
            }
            setVal(oldPassInput, oldPass);
            setVal(newPassInput, newPass);
            setVal(confirmInput, newPass);

            var submitBtn = targetForm.querySelector('button[type="submit"], input[type="submit"]');
            if (submitBtn) {
                submitBtn.click();
            } else {
                targetForm.submit();
            }

            return { status: 'SUBMITTED' };
        })();
        """

        statusText = "Đang đổi mật khẩu..."
        webView.evaluateJavaScript(js) { [weak self] value, error in
            guard let self else { return }
            if let error {
                self.finish(with: .failure("Lỗi thực thi form: \(error.localizedDescription)"))
                return
            }

            guard let dict = value as? [String: Any], let status = dict["status"] as? String else {
                self.finish(with: .failure("Không đọc được trạng thái form đổi mật khẩu."))
                return
            }

            switch status {
            case "SUBMITTED":
                self.activeTaskState = .waitingSubmitResult
                self.scheduleAjaxFallbackCheck()
            case "NO_FORM":
                self.beginAutoLogin()
            default:
                self.finish(with: .failure("Trang đổi mật khẩu thiếu trường nhập liệu (mã: \(status))."))
            }
        }
    }

    private func parseSubmitResponse() {
        let js = """
        (function() {
            var boxDetaiMessage = '';
            var boxDetai = document.querySelector('.box_detai');
            if (boxDetai) {
                var clone = boxDetai.cloneNode(true);
                var removeNodes = clone.querySelectorAll('form, script, style');
                for (var r = 0; r < removeNodes.length; r++) {
                    if (removeNodes[r].parentNode) {
                        removeNodes[r].parentNode.removeChild(removeNodes[r]);
                    }
                }
                boxDetaiMessage = (clone.innerText || clone.textContent || '').trim().replace(/\\s+/g, ' ');
            }

            var selectors = [
                '.alert-success',
                '.alert-danger',
                '.alert-warning',
                '.alert-info',
                '.alert',
                '.error',
                '.success',
                '.box_inputboxx',
                '.bgcontent'
            ];
            var alerts = [];
            for (var i = 0; i < selectors.length; i++) {
                var nodes = document.querySelectorAll(selectors[i]);
                for (var j = 0; j < nodes.length; j++) {
                    var txt = (nodes[j].innerText || '').trim().replace(/\\s+/g, ' ');
                    if (txt.length > 0 && txt.length < 300) {
                        alerts.push({ selector: selectors[i], text: txt });
                    }
                }
            }
            var bodyText = (document.body.innerText || '').trim().replace(/\\s+/g, ' ').substring(0, 1500);
            return {
                url: window.location.href,
                boxDetaiMessage: boxDetaiMessage,
                alerts: alerts,
                bodyText: bodyText
            };
        })();
        """

        webView.evaluateJavaScript(js) { [weak self] value, error in
            guard let self else { return }
            if let error {
                self.finish(with: .failure("Không đọc được kết quả: \(error.localizedDescription)"))
                return
            }

            guard let dict = value as? [String: Any] else {
                self.finish(with: .failure("Phản hồi từ trang web không hợp lệ."))
                return
            }

            let boxDetaiMessage = ((dict["boxDetaiMessage"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !boxDetaiMessage.isEmpty && boxDetaiMessage.count <= 400 {
                let lowerDetai = boxDetaiMessage.lowercased()
                if lowerDetai.contains("thành công") || lowerDetai.contains("thanh cong") {
                    self.finish(with: .success(boxDetaiMessage))
                } else {
                    self.finish(with: .failure(boxDetaiMessage))
                }
                return
            }

            let alerts = (dict["alerts"] as? [[String: Any]]) ?? []
            let bodyText = (dict["bodyText"] as? String) ?? ""
            let lowerBody = bodyText.lowercased()

            // 1. Ưu tiên kiểm tra alert-success / từ khóa thành công
            for alert in alerts {
                let selector = (alert["selector"] as? String) ?? ""
                let text = (alert["text"] as? String) ?? ""
                let lower = text.lowercased()
                if selector.contains("success") ||
                    lower.contains("thành công") ||
                    lower.contains("thanh cong") ||
                    lower.contains("đổi mật khẩu thành công") {
                    self.finish(with: .success(text.isEmpty ? "Đổi mật khẩu thành công!" : text))
                    return
                }
            }

            // 2. Kiểm tra alert-danger / alert-warning / lỗi cụ thể
            for alert in alerts {
                let selector = (alert["selector"] as? String) ?? ""
                let text = (alert["text"] as? String) ?? ""
                let lower = text.lowercased()
                if selector.contains("danger") || selector.contains("warning") || selector.contains("error") {
                    if !lower.contains("sự kiện") && !lower.contains("bởi nami") {
                        self.finish(with: .failure(text))
                        return
                    }
                }
            }

            // 3. Quét toàn bộ nội dung body theo từ khóa tiếng Việt phổ biến của Teamobi/HTTH
            if lowerBody.contains("thành công") || lowerBody.contains("thanh cong") {
                self.finish(with: .success("Đổi mật khẩu thành công!"))
                return
            }

            let errorKeywords = [
                "không đúng",
                "không chính xác",
                "sai mật khẩu",
                "không khớp",
                "không tồn tại",
                "quá ngắn",
                "không hợp lệ",
                "lỗi",
                "thất bại"
            ]
            for keyword in errorKeywords {
                if lowerBody.contains(keyword) {
                    self.finish(with: .failure("Đổi mật khẩu thất bại: Máy chủ báo lỗi (\(keyword)). Vui lòng kiểm tra lại tài khoản và mật khẩu cũ."))
                    return
                }
            }

            // 4. Nếu bị đẩy về trang login
            let url = ((dict["url"] as? String) ?? "").lowercased()
            if url.contains("login") || url.contains("hai-tact-ti-hon") {
                self.finish(with: .sessionExpired)
                return
            }

            self.finish(with: .failure("Không xác định được kết quả từ máy chủ. Bạn có thể mở Web kiểm tra lại."))
        }
    }
}

extension ChangePasswordService: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            let currentURL = webView.url?.absoluteString.lowercased() ?? ""

            switch self.activeTaskState {
            case .idle:
                break

            case .checkingSession:
                if currentURL.contains("change-password") {
                    self.inspectChangePasswordFormAvailable()
                } else {
                    self.finish(with: .sessionExpired)
                }

            case .loadingForm:
                if !currentURL.contains("change-password") {
                    self.beginAutoLogin()
                    return
                }
                guard let req = self.pendingRequest else {
                    self.finish(with: .failure("Thiếu thông tin yêu cầu."))
                    return
                }
                self.fillAndSubmitForm(with: req)

            case .loadingLoginForm:
                guard let req = self.pendingRequest else {
                    self.finish(with: .failure("Thiếu thông tin đăng nhập."))
                    return
                }
                self.fillAndSubmitLoginForm(with: req)

            case .waitingLoginResult:
                self.ajaxFallbackWorkItem?.cancel()
                self.ajaxFallbackWorkItem = nil
                try? await Task.sleep(nanoseconds: 300_000_000)
                if self.activeTaskState == .waitingLoginResult {
                    self.inspectLoginResult()
                }

            case .waitingSubmitResult:
                self.ajaxFallbackWorkItem?.cancel()
                self.ajaxFallbackWorkItem = nil
                // Chờ nhẹ 0.4s để đảm bảo DOM / thông báo sau redirect đã render xong
                try? await Task.sleep(nanoseconds: 400_000_000)
                if self.activeTaskState == .waitingSubmitResult {
                    self.parseSubmitResponse()
                }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            if self.activeTaskState != .idle {
                self.finish(with: .failure("Lỗi tải trang: \(error.localizedDescription)"))
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            if self.activeTaskState != .idle {
                self.finish(with: .failure("Không thể kết nối mạng: \(error.localizedDescription)"))
            }
        }
    }
}

extension ChangePasswordService: WKUIDelegate {
    nonisolated func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        completionHandler()
        Task { @MainActor in
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            switch self.activeTaskState {
            case .waitingLoginResult:
                self.finish(with: .failure(trimmed.isEmpty ? "Đăng nhập thất bại. Vui lòng kiểm tra lại thông tin." : trimmed))
            case .waitingSubmitResult:
                let lower = trimmed.lowercased()
                if lower.contains("thành công") || lower.contains("thanh cong") {
                    self.finish(with: .success(trimmed.isEmpty ? "Đổi mật khẩu thành công!" : trimmed))
                } else {
                    self.finish(with: .failure(trimmed.isEmpty ? "Đổi mật khẩu thất bại." : trimmed))
                }
            default:
                break
            }
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}
