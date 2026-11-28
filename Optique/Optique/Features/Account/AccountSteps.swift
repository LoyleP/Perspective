import SwiftUI

// The e-mail sign-up, one question per screen (as Instagram does it): e-mail, password, username, then the photo.
// Each screen has the same shape: a title, one line of explanation, one field and the button right under it, so the
// keyboard never has to move anything.

/// What the reader has typed so far, kept while they go back and forth between the steps.
@MainActor
@Observable
final class SignUpDraft {
    var email = ""
    var password = ""
    var username = ""
}

// MARK: - Building blocks

/// One step of the flow: title, explanation, content, then "J'ai déjà un compte" at the bottom (under the keyboard
/// while it is up, like Instagram).
struct AccountStepScreen<Content: View>: View {
    let title: String
    let message: String
    var showsLogInLink = true
    var onLogIn: () -> Void = {}
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .typeStyle(.display)
                        .foregroundStyle(AppColors.Adaptive.textPrimary)
                    Text(message)
                        .typeStyle(.body)
                        .foregroundStyle(AppColors.Adaptive.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .padding(.horizontal, AppSpacing.m)
            .padding(.top, AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppColors.Adaptive.background)
        .overlay(alignment: .bottom) {
            if showsLogInLink {
                Button("J'ai déjà un compte", action: onLogIn)
                    .typeStyle(.ui)
                    .foregroundStyle(AppColors.Adaptive.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.bottom, AppSpacing.s)
            }
        }
        // Nothing on a step moves with the keyboard: the button sits right under the field, above it, and the
        // "J'ai déjà un compte" link stays at the bottom, under the keyboard while it is up.
        .ignoresSafeArea(.keyboard)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A field with its label inside the box: in the middle while empty, small at the top once there is text.
struct AccountField: View {
    enum Kind { case email, password, username }

    let label: String
    let kind: Kind
    @Binding var text: String
    /// A green check at the end of the field once what is typed is valid.
    var isValid = false
    var submitLabel: SubmitLabel = .next
    var onSubmit: () -> Void = {}
    var focus: FocusState<Bool>.Binding

    @State private var reveals = false

    var body: some View {
        HStack(spacing: AppSpacing.s) {
            ZStack(alignment: .leading) {
                Text(label)
                    .typeStyle(text.isEmpty ? .ui : .meta)
                    .foregroundStyle(AppColors.Adaptive.textMeta)
                    .offset(y: text.isEmpty ? 0 : -12)
                input
                    .typeStyle(.ui)
                    .foregroundStyle(AppColors.Adaptive.textPrimary)
                    .offset(y: text.isEmpty ? 0 : 8)
                    .focused(focus)
                    .submitLabel(submitLabel)
                    .onSubmit(onSubmit)
            }
            .animation(.easeOut(duration: 0.15), value: text.isEmpty)

            if kind == .password {
                Button { reveals.toggle() } label: {
                    LucideIcon(reveals ? "eye-off" : "eye", size: 20)
                        .foregroundStyle(AppColors.Adaptive.textMeta)
                }
                .accessibilityLabel(reveals ? "Masquer le mot de passe" : "Afficher le mot de passe")
            } else if isValid {
                LucideIcon("circle-check", size: 20)
                    .foregroundStyle(Color(light: "5E9C77", dark: "78B994"))
                    .transition(.opacity)
            } else if !text.isEmpty && focus.wrappedValue {
                Button { text = "" } label: {
                    LucideIcon("x", size: 18).foregroundStyle(AppColors.Adaptive.textMeta)
                }
                .accessibilityLabel("Effacer")
            }
        }
        .padding(.horizontal, AppSpacing.m)
        .frame(height: 60)
        .background(AppColors.Adaptive.surfaceElevated, in: RoundedRectangle(cornerRadius: AppRadius.xl))
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }

    @ViewBuilder
    private var input: some View {
        switch kind {
        case .email:
            TextField("", text: $text)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .username:
            TextField("", text: $text)
                .textContentType(.nickname)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .password:
            Group {
                if reveals { TextField("", text: $text) } else { SecureField("", text: $text) }
            }
            // No content type: `.newPassword` makes iOS cover the screen with its strong-password sheet.
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
    }
}

/// The step's main button, right under the field: "Suivant", or a spinner while the request runs.
struct AccountNextButton: View {
    var title = "Suivant"
    let enabled: Bool
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.optiquePrimary)
        // Faded until the step's answer is valid.
        .opacity(enabled || busy ? 1 : 0.35)
        .animation(.easeOut(duration: 0.15), value: enabled)
        .disabled(!enabled || busy)
    }
}

private struct AccountErrorText: View {
    let message: String?
    var body: some View {
        if let message {
            Text(message)
                .typeStyle(.meta)
                .foregroundStyle(Color(light: "C46A6C", dark: "DC9496"))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Brings the keyboard up on a step's field. The first step waits for its slide to end (the screen before has no
/// keyboard); the next ones take the focus at once, so the keyboard stays up from one step to the next.
private func focusField(_ focus: FocusState<Bool>.Binding, afterSlide: Bool) async {
    if afterSlide { try? await Task.sleep(for: .milliseconds(350)) }
    focus.wrappedValue = true
}

// MARK: - Sign-up steps

struct SignUpEmailStep: View {
    @Bindable var draft: SignUpDraft
    @Binding var path: [AccountSheet.AccountStep]
    @Environment(AuthStore.self) private var auth
    @FocusState private var focused: Bool

    private var valid: Bool { EmailRules.isValid(draft.email) }

    var body: some View {
        AccountStepScreen(
            title: "Quelle est votre adresse e-mail ?",
            message: "Elle sert à vous connecter. Personne ne la verra sur votre profil.",
            onLogIn: { path = [.logIn] }
        ) {
            AccountField(label: "Adresse e-mail", kind: .email, text: $draft.email, isValid: valid,
                         onSubmit: next, focus: $focused)
            AccountNextButton(enabled: valid, action: next)
            #if DEBUG
            Button("Passer (test)") { auth.skipSignIn() }
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
            #endif
        }
        .onAppear { auth.errorMessage = nil }
        .task { await focusField($focused, afterSlide: true) }
    }

    private func next() {
        guard valid else { return }
        path.append(.password)
    }
}

struct SignUpPasswordStep: View {
    @Bindable var draft: SignUpDraft
    @Binding var path: [AccountSheet.AccountStep]
    @FocusState private var focused: Bool

    private var valid: Bool { PasswordRules.isValid(draft.password) }

    var body: some View {
        AccountStepScreen(
            title: "Créez un mot de passe",
            message: "Choisissez-en un que vous n'utilisez pas ailleurs.",
            onLogIn: { path = [.logIn] }
        ) {
            AccountField(label: "Mot de passe", kind: .password, text: $draft.password, onSubmit: next, focus: $focused)
            VStack(alignment: .leading, spacing: 6) {
                rule("Au moins 8 caractères", PasswordRules.lengthOK(draft.password))
                rule("Des lettres et des chiffres", PasswordRules.mixOK(draft.password))
            }
            AccountNextButton(enabled: valid, action: next)
        }
        .task { await focusField($focused, afterSlide: false) }
    }

    private func next() {
        guard valid else { return }
        path.append(.username)
    }

    private func rule(_ text: String, _ ok: Bool) -> some View {
        HStack(spacing: AppSpacing.s) {
            LucideIcon(ok ? "circle-check" : "circle-x", size: 14)
                .foregroundStyle(ok ? Color(light: "5E9C77", dark: "78B994") : AppColors.Adaptive.textMeta)
            Text(text).typeStyle(.meta).foregroundStyle(AppColors.Adaptive.textTertiary)
        }
    }
}

struct SignUpUsernameStep: View {
    @Bindable var draft: SignUpDraft
    @Binding var path: [AccountSheet.AccountStep]
    @Environment(AuthStore.self) private var auth
    @FocusState private var focused: Bool

    private var valid: Bool { UsernameRules.isValid(draft.username) }

    var body: some View {
        AccountStepScreen(
            title: "Choisissez un nom d'utilisateur",
            message: "C'est le nom affiché sur votre profil. Vous pouvez garder notre suggestion.",
            onLogIn: { path = [.logIn] }
        ) {
            AccountField(label: "Nom d'utilisateur", kind: .username, text: $draft.username, isValid: valid,
                         submitLabel: .done, onSubmit: { Task { await create() } }, focus: $focused)
            AccountErrorText(message: auth.errorMessage)
            AccountNextButton(title: "S'inscrire", enabled: valid, busy: auth.isBusy) { Task { await create() } }
        }
        .onAppear {
            auth.errorMessage = nil
            // A suggestion from the address, like Instagram's.
            if draft.username.isEmpty {
                draft.username = String(draft.email.split(separator: "@").first ?? "")
                    .filter { $0.isLetter || $0.isNumber || "._-".contains($0) }
                    .prefix(30).description
            }
        }
        .task { await focusField($focused, afterSlide: false) }
    }

    /// Creates the account; the sheet then moves on to the photo step by itself.
    private func create() async {
        guard valid, !auth.isBusy else { return }
        focused = false
        _ = await auth.signUp(email: draft.email, password: draft.password, name: draft.username)
    }
}

// MARK: - Log in

struct LogInStep: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var resetSent = false
    @FocusState private var emailFocused: Bool
    @FocusState private var passwordFocused: Bool

    private var canSubmit: Bool { EmailRules.isValid(email) && !password.isEmpty }

    var body: some View {
        AccountStepScreen(
            title: "Se connecter",
            message: "Avec l'adresse e-mail et le mot de passe de votre compte Optique.",
            showsLogInLink: false
        ) {
            VStack(spacing: AppSpacing.s) {
                AccountField(label: "Adresse e-mail", kind: .email, text: $email,
                             onSubmit: { passwordFocused = true }, focus: $emailFocused)
                AccountField(label: "Mot de passe", kind: .password, text: $password, submitLabel: .go,
                             onSubmit: { Task { await submit() } }, focus: $passwordFocused)
            }
            AccountErrorText(message: auth.errorMessage)
            AccountNextButton(title: "Se connecter", enabled: canSubmit, busy: auth.isBusy) { Task { await submit() } }
            Button(resetSent ? "E-mail de réinitialisation envoyé" : "Mot de passe oublié ?") {
                Task { resetSent = await auth.sendPasswordReset(email: email) }
            }
            .typeStyle(.ui)
            .foregroundStyle(AppColors.Adaptive.textPrimary)
            .frame(maxWidth: .infinity)
            .disabled(!EmailRules.isValid(email) || resetSent)
            #if DEBUG
            Button("Passer (test)") { auth.skipSignIn() }
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
            #endif
        }
        .onAppear { auth.errorMessage = nil }
        .task { await focusField($emailFocused, afterSlide: true) }
    }

    private func submit() async {
        guard canSubmit else { return }
        emailFocused = false
        passwordFocused = false
        if await auth.signIn(email: email, password: password) { dismiss() }
    }
}
