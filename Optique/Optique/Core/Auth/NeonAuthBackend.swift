import Foundation

/// Neon Auth (Managed Better Auth) over its REST API. The session lives in a cookie that URLSession keeps and sends
/// back, so no token is handled here. Written against Better Auth's standard endpoints, so check it against the live
/// service once Neon Auth is enabled for the project (see `AppConfig.neonAuthURL`).
actor NeonAuthBackend: AuthBackend {
    private let baseURL: URL
    private let session: URLSession
    /// Kept in memory only between creating an account and entering the code, to sign in once the address is verified.
    private var pendingPassword: String?

    init(baseURL: URL) {
        self.baseURL = baseURL
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = .shared
        configuration.httpShouldSetCookies = true
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    // MARK: AuthBackend

    func signUp(email: String, password: String) async throws {
        let name = String(email.split(separator: "@").first ?? "")
        _ = try await post("sign-up/email", ["email": email, "password": password, "name": name])
        pendingPassword = password
    }

    func resendCode(email: String) async throws {
        _ = try await post("email-otp/send-verification-otp", ["email": email, "type": "email-verification"])
    }

    func verify(email: String, code: String) async throws -> Account {
        do {
            _ = try await post("email-otp/verify-email", ["email": email, "otp": code])
        } catch AuthError.invalidCredentials {
            throw AuthError.invalidCode
        }
        defer { pendingPassword = nil }
        // Verifying may already have opened the session; otherwise sign in with the password just chosen.
        if let account = try? await currentAccount(provider: .email) { return account }
        guard let password = pendingPassword else { throw AuthError.invalidCode }
        return try await signIn(email: email, password: password)
    }

    func signIn(email: String, password: String) async throws -> Account {
        let body = try await post("sign-in/email", ["email": email, "password": password])
        return try account(from: body, provider: .email)
    }

    func signInWithApple(idToken: String, nonce: String, name: String?) async throws -> Account {
        let body = try await post("sign-in/social", [
            "provider": "apple",
            "idToken": ["token": idToken, "nonce": nonce],
        ])
        var account = try account(from: body, provider: .apple)
        if account.name == nil, let name { account.name = name }
        return account
    }

    func signInWithGoogle() async throws -> Account {
        // Needs the Google client set up in Neon and the Google sign-in step in the app.
        throw AuthError.unavailable
    }

    func sendPasswordReset(email: String) async throws {
        // Neon sends a link that opens a web page; there is no page for it yet.
        throw AuthError.unavailable
    }

    func updateProfile(imageData: Data) async throws {
        _ = try await post("update-user", ["image": "data:image/jpeg;base64," + imageData.base64EncodedString()])
    }

    func signOut() async {
        _ = try? await post("sign-out", [:])
        if let cookies = HTTPCookieStorage.shared.cookies(for: baseURL) {
            for cookie in cookies { HTTPCookieStorage.shared.deleteCookie(cookie) }
        }
    }

    /// Neon Auth has no delete-user endpoint, so Optique's API deletes the account, proven by the session token.
    func deleteAccount() async throws {
        guard let cookie = HTTPCookieStorage.shared.cookies(for: baseURL)?.first(where: { $0.name.hasSuffix("session_token") }),
              let token = cookie.value.removingPercentEncoding?.split(separator: ".").first else { throw AuthError.invalidCredentials }
        var request = URLRequest(url: AppConfig.apiBaseURL.appendingPathComponent("account"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await send(request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401: throw AuthError.invalidCredentials
        default: throw AuthError.network
        }
        await signOut()
    }

    // MARK: Requests

    private func currentAccount(provider: AuthProvider) async throws -> Account {
        var request = URLRequest(url: baseURL.appendingPathComponent("get-session"))
        request.httpMethod = "GET"
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AuthError.invalidCredentials }
        return try account(from: object, provider: provider)
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The service rejects sign-ups without an Origin; the app has none of its own, so it uses the service's.
        if let host = baseURL.host() { request.setValue("https://\(host)", forHTTPHeaderField: "Origin") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else { throw Self.error(status: status, body: object) }
        return object
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw AuthError.network
        }
    }

    // MARK: Reading answers

    private func account(from body: [String: Any], provider: AuthProvider) throws -> Account {
        // Sign-in answers carry `user`; `get-session` carries `user` next to `session`.
        guard let user = body["user"] as? [String: Any], let id = user["id"] as? String, let email = user["email"] as? String else {
            throw AuthError.invalidCredentials
        }
        let name = (user["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let image = (user["image"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Account(id: id, email: email, name: name, provider: provider, imageURL: image)
    }

    private static func error(status: Int, body: [String: Any]) -> AuthError {
        let code = (body["code"] as? String) ?? ""
        switch code {
        case "USER_ALREADY_EXISTS", "USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL": return .emailTaken
        case "PASSWORD_TOO_SHORT", "PASSWORD_TOO_LONG": return .weakPassword
        case "INVALID_OTP", "OTP_EXPIRED", "TOO_MANY_ATTEMPTS": return .invalidCode
        case "INVALID_EMAIL_OR_PASSWORD", "EMAIL_NOT_VERIFIED", "INVALID_EMAIL": return .invalidCredentials
        default: break
        }
        switch status {
        case 401, 403: return .invalidCredentials
        case 422: return .emailTaken
        default: return .network
        }
    }
}
