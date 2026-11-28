import SwiftUI
import PhotosUI
import AuthenticationServices
import CryptoKit

/// The sheet that offers an account: Apple, Google or e-mail, and a swipe down to leave. It is never a wall: the app
/// works the same without an account. Opened from the profile, or after a reader saves a story.
struct AccountSheet: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var showsCamera = false
    @State private var hidesFlow = false
    @State private var path: [AccountStep] = []
    /// The raw nonce of the Sign in with Apple request in progress.
    @State private var nonce = ""
    /// Stories shown drifting behind the offer, the same backdrop as the introduction.
    @State private var stories: [Story] = AccountSheet.cachedStories
    /// Kept between openings, so the cards are there at once after the first time.
    private static var cachedStories: [Story] = []

    enum AccountStep: Hashable { case email, password, username, logIn, photo }
    @State private var draft = SignUpDraft()

    var body: some View {
        ZStack {
            NavigationStack(path: $path) {
                VStack(spacing: AppSpacing.l) {
                    // Edge to edge: the cards run to the sides and the top of the sheet.
                    backdrop.ignoresSafeArea(edges: .top)
                    VStack(spacing: AppSpacing.l) {
                        buttons
                        legal
                    }
                    .padding(.horizontal, AppSpacing.m)
                    .padding(.bottom, AppSpacing.s)
                }
                .background(AppColors.Adaptive.background)
                // The next screen's keyboard must not push these buttons up while it slides in.
                .ignoresSafeArea(.keyboard)
                .task { await loadStories() }
                .task { await auth.warmUp() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { NavIcon("x") }.accessibilityLabel("Fermer")
                    }
                }
                .navigationDestination(for: AccountStep.self) { step in
                    switch step {
                    case .email: SignUpEmailStep(draft: draft, path: $path)
                    case .password: SignUpPasswordStep(draft: draft, path: $path)
                    case .username: SignUpUsernameStep(draft: draft, path: $path)
                    case .logIn: LogInStep()
                    case .photo: PhotoForm(showsCamera: $showsCamera)
                    }
                }
            }
            .opacity(hidesFlow ? 0 : 1)

            if showsCamera {
                CameraCaptureView(
                    onPhoto: { image in await auth.setAvatar(image) },
                    onMorph: { withTransaction(Transaction(animation: nil)) { hidesFlow = true } },
                    onClose: { showsCamera = false; auth.finishPhotoStep() }
                )
                .transition(.move(edge: .trailing))
            }
        }
        .background(AppColors.Adaptive.background.opacity(hidesFlow ? 0 : 1).ignoresSafeArea())
        .animation(.easeInOut(duration: 0.3), value: showsCamera)
        // While the picture shrinks into the profile avatar, the profile underneath shows through.
        .presentationBackground(.clear)
        // The sheet closes once signed in, except while the photo step is open.
        .onChange(of: auth.isSignedIn) { _, signedIn in if signedIn && !auth.isChoosingPhoto { dismiss() } }
        .onChange(of: auth.isChoosingPhoto) { _, choosing in
            if choosing { path.append(.photo) } else if auth.isSignedIn { dismiss() }
        }
    }

    /// The introduction's moving news cards, or a shimmering block while they load.
    @ViewBuilder
    private var backdrop: some View {
        // The cards live in an overlay of an empty box, so however big they are they cannot push the text and the
        // buttons around them.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if stories.count >= 3 {
                    MarqueeGrid(items: stories, cardWidth: 270) { OnboardingStoryRow(story: $0) }
                        .transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: AppRadius.xl)
                        .fill(AppColors.Adaptive.placeholder)
                        .frame(height: 220)
                        .shimmering()
                        .transition(.opacity)
                }
            }
            // The cards fade in over the placeholder instead of popping in.
            .animation(.easeOut(duration: 0.35), value: stories.count >= 3)
            .clipped()
            .mask {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.86),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .layoutPriority(-1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func loadStories() async {
        let feed = (try? await StoryRepository.shared.fetchFeed(topic: nil, limit: 30, offset: 0)) ?? []
        let fresh = Array(feed.filter { $0.leadImageURL != nil }.prefix(12))
        guard !fresh.isEmpty else { return }
        Self.cachedStories = fresh
        // Already showing cards: keep them rather than swapping the grid under the reader.
        if stories.count < 3 { stories = fresh }
    }

    private var buttons: some View {
        VStack(spacing: AppSpacing.s) {
            if AppConfig.socialSignInEnabled {
            // Drawn like the other buttons (Apple's own button sets its text size from its height), with Apple's logo.
            Button {
                Task { await signInWithApple() }
            } label: {
                HStack(spacing: AppSpacing.s) {
                    Image(systemName: "apple.logo")
                        .accessibilityHidden(true)
                    Text("S'inscrire avec Apple")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.optiquePrimary)

            Button {
                Task { _ = await auth.signInWithGoogle() }
            } label: {
                HStack(spacing: AppSpacing.s) {
                    Image("GoogleG")
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text("S'inscrire avec Google")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.optiqueSecondary)
            }

            Button {
                path.append(.email)
            } label: {
                HStack(spacing: AppSpacing.s) {
                    LucideIcon("mail", size: 18)
                    Text("S'inscrire avec l'e-mail")
                }
                .frame(maxWidth: .infinity)
            }
            // The main button when it is the only way in.
            .buttonStyle(AppConfig.socialSignInEnabled ? .optiqueSecondary : .optiquePrimary)

            Button("J'ai déjà un compte") { path.append(.logIn) }
                .typeStyle(.ui)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 36)

            if let message = auth.errorMessage {
                Text(message)
                    .typeStyle(.meta)
                    .foregroundStyle(Color(light: "C46A6C", dark: "DC9496"))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .disabled(auth.isBusy)
        .overlay { if auth.isBusy { ProgressView() } }
    }

    private var legal: some View {
        Text("En continuant, vous acceptez les [conditions d'utilisation](https://loylep.github.io/Perspective/legal/terms-of-service) et la [politique de confidentialité](https://loylep.github.io/Perspective/legal/privacy-policy).")
            .typeStyle(.meta)
            .tint(AppColors.Adaptive.textTertiary)
            .foregroundStyle(AppColors.Adaptive.textMeta)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: Sign in with Apple

    private func signInWithApple() async {
        nonce = Self.randomNonce()
        guard let credential = await AppleSignIn().request(hashedNonce: Self.sha256(nonce)),
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8) else { return }
        let name = [credential.fullName?.givenName, credential.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
        _ = await auth.signInWithApple(idToken: token, nonce: nonce, name: name.isEmpty ? nil : name)
    }

    private static func randomNonce(length: Int = 32) -> String {
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<length).map { _ in characters.randomElement()! })
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Runs Sign in with Apple and hands back the credential (nil when the reader cancels or it fails).
@MainActor
private final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential?, Never>?
    /// Keeps itself alive until Apple answers.
    private var selfRetain: AppleSignIn?

    func request(hashedNonce: String) async -> ASAuthorizationAppleIDCredential? {
        selfRetain = self
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]
            request.nonce = hashedNonce
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        finish(authorization.credential as? ASAuthorizationAppleIDCredential)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        finish(nil)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }

    private func finish(_ credential: ASAuthorizationAppleIDCredential?) {
        continuation?.resume(returning: credential)
        continuation = nil
        selfRetain = nil
    }
}

/// The last step of a new account: a picture, which can be skipped.
private struct PhotoForm: View {
    @Environment(AuthStore.self) private var auth
    @State private var picked: PhotosPickerItem?
    @Binding var showsCamera: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.l) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Ajoutez une photo de profil")
                    .typeStyle(.display)
                    .foregroundStyle(AppColors.Adaptive.textPrimary)
                Text("Pour que votre profil vous ressemble. Vous pourrez la changer à tout moment.")
                    .typeStyle(.body)
                    .foregroundStyle(AppColors.Adaptive.textTertiary)
            }

            AccountAvatar(size: 160)
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.m)

            Button { showsCamera = true } label: {
                HStack(spacing: AppSpacing.s) {
                    LucideIcon("camera", size: 18)
                    Text("Prendre une photo")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.optiquePrimary)

            PhotosPicker(selection: $picked, matching: .images) {
                HStack(spacing: AppSpacing.s) {
                    LucideIcon("plus", size: 18)
                    Text(auth.avatarData == nil ? "Choisir une photo" : "Changer de photo")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.optiqueSecondary)

            Spacer(minLength: 0)

            Button(auth.avatarData == nil ? "Passer" : "Terminer") { auth.finishPhotoStep() }
                .typeStyle(.ui)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .padding(.horizontal, AppSpacing.m)
        // Same title height as the steps before, which sit under a back button.
        .padding(.top, AppSpacing.m + 52)
        .padding(.bottom, AppSpacing.s)
        .background(AppColors.Adaptive.background)
        .navigationBarBackButtonHidden()
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await auth.setAvatar(image)
                }
            }
        }
    }
}
