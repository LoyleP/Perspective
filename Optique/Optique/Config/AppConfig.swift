import Foundation

enum AppConfig {
    // MARK: - API
    static let apiBaseURL = URL(string: "https://api-chi-henna-92.vercel.app/api")!

    // MARK: - Features
    /// Master switch for Optique+: the reading limit, the paywall sheet and the subscription
    /// section in Réglages.
    static let paywallEnabled = false
    /// Topics a free reader can open per day before the reading limit.
    static let freeStoriesPerDay = 5
    /// Comments are stored on the device only, so every reader sees an empty thread. Hidden until
    /// there is a backend; flip to `true` to bring the section and the sheet back.
    static let commentsEnabled = false
    /// Accounts (sign in with Apple, Google or e-mail). Off until the sign-in service is connected; the debug menu can
    /// preview the flow with a fake service.
    static let accountsEnabled = true
    /// The Neon Auth address of the project (the `NEON_AUTH_BASE_URL` value, ending in `/auth`), once Neon Auth is
    /// enabled. Empty until then: the app uses the debug service in debug builds and none in release.
    /// Sign in with Apple and Google. Off until both providers are set up in Neon Auth: the buttons would only fail.
    static let socialSignInEnabled = false
    static let neonAuthURL = "https://ep-polished-snow-b7rhvkg6.neonauth.c-13.us-east-1.aws.neon.tech/neondb/auth"
    /// Opening a story without a written summary used to ask the server to write one. The free Gemini
    /// tier allows ~20 requests a day, so summaries are now written ahead of time by the hourly refresh
    /// (and the cards fall back to each side's headlines until then).
    static let generatesSummariesOnOpen = false

    // MARK: - StoreKit Configuration
    // Product IDs must match App Store Connect configuration
    static let monthlySubscriptionID = "optique.premium.monthly"
    static let annualSubscriptionID = "optique.premium.annual"
}
