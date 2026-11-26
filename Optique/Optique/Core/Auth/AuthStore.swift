import SwiftUI
import UIKit

/// The reader's account state, shared by the whole app. Accounts are optional: while `isAvailable` is false (the sign-in
/// service is not connected yet) nothing about them shows.
@MainActor
@Observable
final class AuthStore {
    private(set) var account: Account?
    private(set) var isBusy = false
    var errorMessage: String?
    /// The e-mail waiting for its verification code.
    private(set) var pendingEmail: String?
    /// The sheet that offers to create an account or log in.
    var showsSheet = false
    /// True while the photo step of the sheet is open: the sheet stays up until the reader is done with it.
    var isChoosingPhoto = false
    /// The picture the reader chose, small and square; it wins over the one that comes with the account.
    private(set) var avatarData: Data?

    private let backend: AuthBackend
    private let accountKey = "account.cache"
    private static var avatarURL: URL {
        URL.applicationSupportDirectory.appending(path: "avatar.jpg")
    }
    private let promptKey = "account.lastPromptAt"
    private let promptCountKey = "account.promptCount"

    init(backend: AuthBackend? = nil) {
        if let backend {
            self.backend = backend
        } else if let url = URL(string: AppConfig.neonAuthURL), !AppConfig.neonAuthURL.isEmpty {
            self.backend = NeonAuthBackend(baseURL: url)
        } else {
            #if DEBUG
            self.backend = MockAuthBackend()
            #else
            self.backend = UnavailableAuthBackend()
            #endif
        }
        if let data = UserDefaults.standard.data(forKey: accountKey), let saved = try? JSONDecoder().decode(Account.self, from: data) {
            account = saved
            avatarData = try? Data(contentsOf: Self.avatarURL)
        }
    }

    /// Accounts show only once the sign-in service is connected (or in a debug build that previews them).
    var isAvailable: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugAccounts") { return true }
        #endif
        return AppConfig.accountsEnabled
    }

    var isSignedIn: Bool { account != nil }

    // MARK: Sign in

    func signUp(email: String, password: String) async -> Bool {
        await run { try await self.backend.signUp(email: email, password: password) }
            .map { _ in pendingEmail = email; return true } ?? false
    }

    func resendCode() async -> Bool {
        guard let email = pendingEmail else { return false }
        return await run({ try await self.backend.resendCode(email: email) }) != nil
    }

    #if DEBUG
    /// Test builds: moves past the e-mail and code screens without a real account.
    func skipEmailStep() { pendingEmail = pendingEmail ?? "test@optique.app" }
    func skipSignIn() {
        isChoosingPhoto = true
        finish(Account(id: "debug", email: pendingEmail ?? "test@optique.app", name: nil, provider: .email))
    }
    #endif

    func verify(code: String) async -> Bool {
        guard let email = pendingEmail else { return false }
        guard let account = await run({ try await self.backend.verify(email: email, code: code) }) else { return false }
        // A new account is offered a picture before the sheet closes.
        isChoosingPhoto = true
        finish(account)
        return true
    }

    func signIn(email: String, password: String) async -> Bool {
        guard let account = await run({ try await self.backend.signIn(email: email, password: password) }) else { return false }
        finish(account)
        return true
    }

    func signInWithApple(idToken: String, nonce: String, name: String?) async -> Bool {
        guard let account = await run({ try await self.backend.signInWithApple(idToken: idToken, nonce: nonce, name: name) }) else { return false }
        // Apple gives no picture: offer one unless the reader already has it.
        isChoosingPhoto = account.imageURL == nil && avatarData == nil
        finish(account)
        return true
    }

    func signInWithGoogle() async -> Bool {
        guard let account = await run({ try await self.backend.signInWithGoogle() }) else { return false }
        finish(account)
        return true
    }

    func sendPasswordReset(email: String) async -> Bool {
        await run { try await self.backend.sendPasswordReset(email: email) }.map { _ in true } ?? false
    }

    /// Saves the chosen picture on the phone and, best effort, on the account.
    func setAvatar(_ image: UIImage) async {
        guard let data = Self.avatarJPEG(image) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.avatarURL, options: .atomic)
        avatarData = data
        try? await backend.updateProfile(imageData: data)
    }

    func finishPhotoStep() { isChoosingPhoto = false }

    /// A 256-point square JPEG cropped from the middle of the photo.
    private static func avatarJPEG(_ image: UIImage) -> Data? {
        let side: CGFloat = 256
        let scale = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        return rendered.jpegData(compressionQuality: 0.8)
    }

    func signOut() async {
        await backend.signOut()
        forget()
    }

    func deleteAccount() async -> Bool {
        let done = await run { try await self.backend.deleteAccount() }.map { _ in true } ?? false
        if done { forget() }
        return done
    }

    // MARK: Asking at the right moment

    /// Offers the sheet after a reader saves a story, at most three times and never twice within a week.
    func promptAfterSave() {
        // No prompt while there is no sign-in service to send the reader to.
        guard isAvailable, !isSignedIn, !(backend is UnavailableAuthBackend) else { return }
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: promptCountKey) < 3 else { return }
        let last = defaults.double(forKey: promptKey)
        guard last == 0 || Date().timeIntervalSince1970 - last > 7 * 86_400 else { return }
        defaults.set(Date().timeIntervalSince1970, forKey: promptKey)
        defaults.set(defaults.integer(forKey: promptCountKey) + 1, forKey: promptCountKey)
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            showsSheet = true
        }
    }

    // MARK: Plumbing

    #if DEBUG
    /// Test builds: deletes the current account, if any, and plays the creation flow again.
    func restartFlowForTesting() async {
        UserDefaults.standard.set(true, forKey: "debugAccounts")
        if isSignedIn { _ = await deleteAccount() }
        showsSheet = true
    }
    #endif

    private func finish(_ account: Account) {
        self.account = account
        pendingEmail = nil
        errorMessage = nil
        if let data = try? JSONEncoder().encode(account) { UserDefaults.standard.set(data, forKey: accountKey) }
    }

    private func forget() {
        account = nil
        avatarData = nil
        isChoosingPhoto = false
        try? FileManager.default.removeItem(at: Self.avatarURL)
        pendingEmail = nil
        UserDefaults.standard.removeObject(forKey: accountKey)
    }

    /// Runs a backend call with the busy flag and the error message handled in one place.
    private func run<T>(_ work: @escaping () async throws -> T) async -> T? {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            return try await work()
        } catch let error as AuthError {
            if error != .cancelled { errorMessage = error.errorDescription }
            return nil
        } catch {
            errorMessage = AuthError.network.errorDescription
            return nil
        }
    }
}

/// Used by builds where the sign-in service is not connected.
struct UnavailableAuthBackend: AuthBackend {
    func signUp(email: String, password: String) async throws { throw AuthError.unavailable }
    func resendCode(email: String) async throws { throw AuthError.unavailable }
    func verify(email: String, code: String) async throws -> Account { throw AuthError.unavailable }
    func signIn(email: String, password: String) async throws -> Account { throw AuthError.unavailable }
    func signInWithApple(idToken: String, nonce: String, name: String?) async throws -> Account { throw AuthError.unavailable }
    func signInWithGoogle() async throws -> Account { throw AuthError.unavailable }
    func sendPasswordReset(email: String) async throws { throw AuthError.unavailable }
    func updateProfile(imageData: Data) async throws { throw AuthError.unavailable }
    func signOut() async {}
    func deleteAccount() async throws { throw AuthError.unavailable }
}

#if DEBUG
/// Answers without a network, for trying the flow: any valid e-mail and password work, the verification code is 123456,
/// and "taken@test.fr" is an address that already has an account.
struct MockAuthBackend: AuthBackend {
    private func pause() async { try? await Task.sleep(for: .milliseconds(600)) }

    func signUp(email: String, password: String) async throws {
        await pause()
        if email.lowercased() == "taken@test.fr" { throw AuthError.emailTaken }
    }

    func resendCode(email: String) async throws { await pause() }

    func verify(email: String, code: String) async throws -> Account {
        await pause()
        guard code == "123456" else { throw AuthError.invalidCode }
        return Account(id: "mock-" + email, email: email, name: nil, provider: .email)
    }

    func signIn(email: String, password: String) async throws -> Account {
        await pause()
        if password.lowercased().contains("wrong") { throw AuthError.invalidCredentials }
        return Account(id: "mock-" + email, email: email, name: nil, provider: .email)
    }

    func signInWithApple(idToken: String, nonce: String, name: String?) async throws -> Account {
        await pause()
        return Account(id: "mock-apple", email: "arthur@privaterelay.appleid.com", name: name, provider: .apple)
    }

    func signInWithGoogle() async throws -> Account {
        await pause()
        return Account(id: "mock-google", email: "arthur@gmail.com", name: "Arthur", provider: .google, imageURL: "https://i.pravatar.cc/256?img=12")
    }

    func sendPasswordReset(email: String) async throws { await pause() }
    func updateProfile(imageData: Data) async throws { await pause() }
    func signOut() async {}
    func deleteAccount() async throws { await pause() }
}
#endif
