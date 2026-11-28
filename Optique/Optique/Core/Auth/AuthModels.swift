import Foundation

/// How an account signs in.
nonisolated enum AuthProvider: String, Codable, Sendable {
    case apple, google, email

    var label: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        case .email: "E-mail"
        }
    }
}

/// The reader's account. Optique works without one: an account only keeps saved stories, reading history and chosen
/// topics together across devices.
nonisolated struct Account: Codable, Equatable, Sendable {
    let id: String
    let email: String
    var name: String?
    let provider: AuthProvider
    /// The picture of the Google (or other) account it came from. Apple gives none.
    var imageURL: String? = nil
}

nonisolated enum AuthError: LocalizedError, Equatable {
    case invalidCredentials
    case emailTaken
    case weakPassword
    case cancelled
    case network
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalidCredentials: "E-mail ou mot de passe incorrect."
        case .emailTaken: "Un compte existe déjà avec cet e-mail. Connectez-vous."
        case .weakPassword: "Le mot de passe est trop faible."
        case .cancelled: nil
        case .network: "Impossible de se connecter. Vérifiez votre connexion et réessayez."
        case .unavailable: "La connexion n'est pas encore disponible."
        }
    }
}

/// What the app needs from a sign-in service. One implementation talks to the real service; the debug one answers
/// without a network so the whole flow can be tried.
protocol AuthBackend: Sendable {
    /// Creates the account, with the name the reader chose, and signs in to it.
    func signUp(email: String, password: String, name: String) async throws -> Account
    func signIn(email: String, password: String) async throws -> Account
    /// `idToken` and `nonce` come from Sign in with Apple; `name` is only given the first time.
    func signInWithApple(idToken: String, nonce: String, name: String?) async throws -> Account
    func signInWithGoogle() async throws -> Account
    func sendPasswordReset(email: String) async throws
    /// Saves the profile picture (a small JPEG) on the account.
    func updateProfile(imageData: Data) async throws
    func signOut() async
    func deleteAccount() async throws
    /// Opens the connection ahead of the first request, so the first tap doesn't pay for it.
    func warmUp() async
}

extension AuthBackend {
    func warmUp() async {}
}

/// What an e-mail password must contain: at least 8 characters, with letters and digits.
nonisolated enum PasswordRules {
    static func lengthOK(_ password: String) -> Bool { password.count >= 8 }
    static func mixOK(_ password: String) -> Bool {
        password.contains(where: \.isLetter) && password.contains(where: \.isNumber)
    }
    static func isValid(_ password: String) -> Bool { lengthOK(password) && mixOK(password) }
}

/// The name a reader picks for the account: 2 to 30 characters, letters, digits, spaces, dots, dashes or underscores.
nonisolated enum UsernameRules {
    static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func isValid(_ name: String) -> Bool {
        let n = clean(name)
        return (2...30).contains(n.count) && n.allSatisfy { $0.isLetter || $0.isNumber || " ._-".contains($0) }
    }
}

nonisolated enum EmailRules {
    static func isValid(_ email: String) -> Bool {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard let at = e.firstIndex(of: "@"), at != e.startIndex else { return false }
        let domain = e[e.index(after: at)...]
        return domain.contains(".") && !domain.hasSuffix(".") && !e.contains(" ")
    }
}
