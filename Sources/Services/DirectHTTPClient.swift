import Foundation

enum DirectHTTPOutcome {
    case success(String)
    case failure(String)
    case cloudflareBlocked
    case captchaRequired
}

final class DirectHTTPClient: NSObject, URLSessionTaskDelegate {
    private static let loginURL = URL(string: "https://haitactihon.com/forum/login.html")!
    private static let loginPostURL = URL(string: "https://haitactihon.com/forum/app/index.php?do=login")!
    private static let changePasswordURL = URL(string: "https://haitactihon.com/forum/change-password.html")!
    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1"

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": Self.mobileUserAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7"
        ]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var lastSessionUsername: String? = nil

    // MARK: - Public API

    func changePassword(_ request: ChangePasswordRequest) async -> DirectHTTPOutcome {
        do {
            var keyt: String? = nil

            // 1. Nếu phiên hiện tại khớp tài khoản thì gọi thẳng change-password.html
            if let lastUser = lastSessionUsername,
               lastUser.caseInsensitiveCompare(request.username) == .orderedSame {
                let page = try await fetch(url: Self.changePasswordURL)
                if isCloudflareChallenge(statusCode: page.statusCode, html: page.html) {
                    return .cloudflareBlocked
                }
                if page.finalURL.lowercased().contains("change-password"),
                   let existingKeyt = extractInputValue(name: "keyt", in: page.html) {
                    keyt = existingKeyt
                }
            }

            // 2. Nếu chưa có phiên hợp lệ hoặc khác tài khoản -> lấy phiên ngầm qua HTTP thuần
            if keyt == nil {
                let loginPage = try await fetch(url: Self.loginURL)
                if isCloudflareChallenge(statusCode: loginPage.statusCode, html: loginPage.html) {
                    return .cloudflareBlocked
                }

                if let loginFormHTML = extractLoginForm(in: loginPage.html) {
                    if containsActiveCaptcha(in: loginFormHTML) {
                        return .captchaRequired
                    }

                    guard
                        let ts = extractInputValue(name: "ts", in: loginFormHTML),
                        let logToken = extractInputValue(name: "Log", in: loginFormHTML)
                    else {
                        return .cloudflareBlocked
                    }

                    let loginBody = buildFormBody([
                        ("ts", ts),
                        ("Log", logToken),
                        ("user", request.username),
                        ("pass", request.oldPassword)
                    ])

                    let loginResponse = try await postForm(
                        url: Self.loginPostURL,
                        referer: Self.loginURL.absoluteString,
                        body: loginBody
                    )

                    if isCloudflareChallenge(statusCode: loginResponse.statusCode, html: loginResponse.html) {
                        return .cloudflareBlocked
                    }

                    let confirmPage = try await fetch(url: Self.changePasswordURL)
                    if isCloudflareChallenge(statusCode: confirmPage.statusCode, html: confirmPage.html) {
                        return .cloudflareBlocked
                    }

                    if confirmPage.finalURL.lowercased().contains("change-password"),
                       let freshKeyt = extractInputValue(name: "keyt", in: confirmPage.html) {
                        keyt = freshKeyt
                        lastSessionUsername = request.username
                    } else {
                        if let postLoginForm = extractLoginForm(in: loginResponse.html),
                           containsActiveCaptcha(in: postLoginForm) {
                            return .captchaRequired
                        }
                        if let errMsg = parseLoginError(from: loginResponse.html) {
                            return .failure(errMsg)
                        }
                        return .failure("Tài khoản hoặc mật khẩu cũ không đúng.")
                    }
                } else {
                    // Không thấy form login (có thể cookie đã đăng nhập sẵn) -> kiểm tra change-password.html
                    let retryPage = try await fetch(url: Self.changePasswordURL)
                    if isCloudflareChallenge(statusCode: retryPage.statusCode, html: retryPage.html) {
                        return .cloudflareBlocked
                    }
                    if retryPage.finalURL.lowercased().contains("change-password"),
                       let existingKeyt = extractInputValue(name: "keyt", in: retryPage.html) {
                        keyt = existingKeyt
                        lastSessionUsername = request.username
                    } else {
                        return .cloudflareBlocked
                    }
                }
            }

            guard let finalKeyt = keyt else {
                return .cloudflareBlocked
            }

            // 3. Gửi trực tiếp POST đổi mật khẩu
            let changeBody = buildFormBody([
                ("keyt", finalKeyt),
                ("uname", request.username),
                ("oldpass", request.oldPassword),
                ("newpass", request.newPassword),
                ("confirmnewpass", request.newPassword)
            ])

            let submitResp = try await postForm(
                url: Self.changePasswordURL,
                referer: Self.changePasswordURL.absoluteString,
                body: changeBody
            )

            if isCloudflareChallenge(statusCode: submitResp.statusCode, html: submitResp.html) {
                return .cloudflareBlocked
            }

            return parseChangePasswordOutcome(html: submitResp.html, finalURL: submitResp.finalURL)
        } catch {
            return .failure("Lỗi kết nối mạng: \(error.localizedDescription)")
        }
    }

    func clearCookies() {
        lastSessionUsername = nil
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies where cookie.domain.localizedCaseInsensitiveContains("haitactihon") {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    // MARK: - URLSessionTaskDelegate

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard
            let url = request.url,
            url.scheme?.lowercased() == "http",
            let host = url.host?.lowercased(),
            host.contains("haitactihon.com"),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            completionHandler(request)
            return
        }

        components.scheme = "https"
        var upgraded = request
        upgraded.url = components.url
        completionHandler(upgraded)
    }

    // MARK: - Networking

    private struct HTTPPageResponse {
        let statusCode: Int
        let finalURL: String
        let html: String
    }

    private func fetch(url: URL) async throws -> HTTPPageResponse {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let (data, response) = try await session.data(for: req)
        let httpResp = response as? HTTPURLResponse
        let statusCode = httpResp?.statusCode ?? 0
        let finalURL = httpResp?.url?.absoluteString ?? url.absoluteString
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return HTTPPageResponse(statusCode: statusCode, finalURL: finalURL, html: html)
    }

    private func postForm(url: URL, referer: String, body: String) async throws -> HTTPPageResponse {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("https://haitactihon.com", forHTTPHeaderField: "Origin")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.httpBody = body.data(using: .utf8)
        let (data, response) = try await session.data(for: req)
        let httpResp = response as? HTTPURLResponse
        let statusCode = httpResp?.statusCode ?? 0
        let finalURL = httpResp?.url?.absoluteString ?? url.absoluteString
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return HTTPPageResponse(statusCode: statusCode, finalURL: finalURL, html: html)
    }

    private func buildFormBody(_ fields: [(String, String)]) -> String {
        fields.map { key, value in
            "\(formURLEncode(key))=\(formURLEncode(value))"
        }.joined(separator: "&")
    }

    private func formURLEncode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - HTML & Response Parsing

    private func isCloudflareChallenge(statusCode: Int, html: String) -> Bool {
        if statusCode == 403 || statusCode == 503 {
            return true
        }
        let lower = html.lowercased()
        return lower.contains("cf-browser-verification") ||
            lower.contains("just a moment") ||
            lower.contains("challenge-platform/h/")
    }

    private func containsActiveCaptcha(in formHTML: String) -> Bool {
        let lower = formHTML.lowercased()
        return lower.contains("g-recaptcha") ||
            lower.contains("cf-turnstile") ||
            lower.contains("recaptcha/api2/anchor")
    }

    private func extractLoginForm(in html: String) -> String? {
        firstRegexMatch(
            pattern: "<form[^>]*name=[\"']login[\"'][^>]*>.*?</form>",
            in: html,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    }

    private func extractInputValue(name: String, in html: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        let patterns = [
            "<input[^>]*\\bname=[\"']\(escapedName)[\"'][^>]*\\bvalue=[\"']([^\"']*)[\"'][^>]*>",
            "<input[^>]*\\bvalue=[\"']([^\"']*)[\"'][^>]*\\bname=[\"']\(escapedName)[\"'][^>]*>"
        ]
        for pattern in patterns {
            if let value = firstCaptureGroup(
                pattern: pattern,
                in: html,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) {
                return decodeHTMLEntities(value)
            }
        }
        return nil
    }

    private func parseLoginError(from html: String) -> String? {
        if let alert = extractJSAlert(in: html), !alert.isEmpty {
            return alert
        }
        if let detai = extractBoxDetaiMessage(in: html), !detai.isEmpty {
            return detai
        }
        if let alertDiv = extractBootstrapAlert(in: html) {
            return alertDiv.message
        }
        return nil
    }

    private func parseChangePasswordOutcome(html: String, finalURL: String) -> DirectHTTPOutcome {
        // Ưu tiên 1: alert(...) trong <script>
        if let alertText = extractJSAlert(in: html), !alertText.isEmpty {
            let lower = alertText.lowercased()
            if lower.contains("thành công") || lower.contains("thanh cong") {
                return .success(alertText)
            } else {
                return .failure(alertText)
            }
        }

        // Ưu tiên 2: Nội dung trực tiếp bên trong .box_detai (đã bỏ form/script/style)
        if let boxDetaiMessage = extractBoxDetaiMessage(in: html),
           !boxDetaiMessage.isEmpty,
           boxDetaiMessage.count <= 400 {
            let lower = boxDetaiMessage.lowercased()
            if lower.contains("thành công") || lower.contains("thanh cong") {
                return .success(boxDetaiMessage)
            } else {
                return .failure(boxDetaiMessage)
            }
        }

        // Ưu tiên 3: .alert-success / .alert-danger / .alert-warning / .alert
        if let alertDiv = extractBootstrapAlert(in: html) {
            let lower = alertDiv.message.lowercased()
            if alertDiv.isSuccess || lower.contains("thành công") || lower.contains("thanh cong") {
                return .success(alertDiv.message)
            } else {
                return .failure(alertDiv.message)
            }
        }

        // Ưu tiên 4: Quét từ khóa tiếng Việt trong body text
        let plainBody = stripTagsAndClean(removeBlocks(tags: ["script", "style"], from: html))
        let lowerBody = plainBody.lowercased()
        if lowerBody.contains("thành công") || lowerBody.contains("thanh cong") {
            return .success("Đổi mật khẩu thành công!")
        }

        let errorKeywords = [
            "không đúng",
            "không chính xác",
            "sai mật khẩu",
            "không khớp",
            "không tồn tại",
            "quá ngắn",
            "không hợp lệ",
            "thất bại"
        ]
        for keyword in errorKeywords where lowerBody.contains(keyword) {
            return .failure("Đổi mật khẩu thất bại: Máy chủ báo lỗi (\(keyword)).")
        }

        let lowerURL = finalURL.lowercased()
        if lowerURL.contains("login") || lowerURL.contains("hai-tact-ti-hon") {
            return .cloudflareBlocked
        }

        return .failure("Không xác định được kết quả từ máy chủ. Bạn vui lòng kiểm tra lại.")
    }

    private func extractJSAlert(in html: String) -> String? {
        guard let scriptRegex = try? NSRegularExpression(
            pattern: "<script[^>]*>(.*?)</script>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return nil
        }

        let nsHTML = html as NSString
        let matches = scriptRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        for match in matches where match.numberOfRanges > 1 {
            let scriptBody = nsHTML.substring(with: match.range(at: 1))
            if let text = firstCaptureGroup(
                pattern: "\\balert\\s*\\(\\s*['\"]([^'\"]{1,300})['\"]\\s*\\)",
                in: scriptBody,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) {
                let cleaned = decodeHTMLEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }
        return nil
    }

    private func extractBoxDetaiMessage(in html: String) -> String? {
        guard let content = extractDivContent(className: "box_detai", in: html) else {
            return nil
        }
        let withoutInteractive = removeBlocks(tags: ["form", "script", "style"], from: content)
        let cleaned = stripTagsAndClean(withoutInteractive)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func extractBootstrapAlert(in html: String) -> (message: String, isSuccess: Bool)? {
        let pattern = "<div[^>]*class=[\"'][^\"']*\\b(alert-success|alert-danger|alert-warning|alert)\\b[^\"']*[\"'][^>]*>(.*?)</div>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return nil
        }

        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        for match in matches where match.numberOfRanges > 2 {
            let cssClass = nsHTML.substring(with: match.range(at: 1)).lowercased()
            let inner = nsHTML.substring(with: match.range(at: 2))
            let cleaned = stripTagsAndClean(inner)
            let lower = cleaned.lowercased()
            if cleaned.isEmpty || cleaned.count > 300 { continue }
            if lower.contains("sự kiện") || lower.contains("bởi nami") { continue }
            return (cleaned, cssClass.contains("success"))
        }
        return nil
    }

    private func extractDivContent(className: String, in html: String) -> String? {
        let openPattern = "<div[^>]*class=[\"'][^\"']*\\b\(NSRegularExpression.escapedPattern(for: className))\\b[^\"']*[\"'][^>]*>"
        guard
            let openRegex = try? NSRegularExpression(pattern: openPattern, options: [.caseInsensitive]),
            let openMatch = openRegex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
            let divTagRegex = try? NSRegularExpression(pattern: "<(/?)div\\b[^>]*>", options: [.caseInsensitive])
        else {
            return nil
        }

        let nsHTML = html as NSString
        let startIndex = openMatch.range.location + openMatch.range.length
        let searchRange = NSRange(location: startIndex, length: nsHTML.length - startIndex)
        let tagMatches = divTagRegex.matches(in: html, range: searchRange)

        var depth = 1
        for tagMatch in tagMatches {
            let isClosing = tagMatch.numberOfRanges > 1 && nsHTML.substring(with: tagMatch.range(at: 1)) == "/"
            depth += isClosing ? -1 : 1
            if depth == 0 {
                let endIndex = tagMatch.range.location
                return nsHTML.substring(with: NSRange(location: startIndex, length: endIndex - startIndex))
            }
        }
        return nil
    }

    private func removeBlocks(tags: [String], from html: String) -> String {
        var result = html
        for tag in tags {
            let pattern = "<\(tag)\\b[^>]*>.*?</\(tag)>"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let range = NSRange(location: 0, length: (result as NSString).length)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
        }
        return result
    }

    private func stripTagsAndClean(_ html: String) -> String {
        let stripped: String
        if let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            let range = NSRange(location: 0, length: (html as NSString).length)
            stripped = tagRegex.stringByReplacingMatches(in: html, range: range, withTemplate: " ")
        } else {
            stripped = html
        }
        let decoded = decodeHTMLEntities(stripped)
        return decoded
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        let namedEntities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&quot;", "\""),
            ("&#039;", "'"),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">")
        ]
        for (entity, replacement) in namedEntities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }

        if let numericRegex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);", options: []) {
            let nsResult = NSMutableString(string: result)
            let matches = numericRegex.matches(in: result, range: NSRange(location: 0, length: nsResult.length))
            for match in matches.reversed() {
                let isHex = nsResult.substring(with: match.range(at: 1)).lowercased() == "x"
                let digits = nsResult.substring(with: match.range(at: 2))
                if let code = UInt32(digits, radix: isHex ? 16 : 10),
                   let scalar = UnicodeScalar(code) {
                    nsResult.replaceCharacters(in: match.range, with: String(scalar))
                }
            }
            result = nsResult as String
        }
        return result
    }

    private func firstRegexMatch(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        return nsText.substring(with: match.range)
    }

    private func firstCaptureGroup(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let nsText = text as NSString
        guard
            let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
            match.numberOfRanges > 1
        else {
            return nil
        }
        return nsText.substring(with: match.range(at: 1))
    }
}
