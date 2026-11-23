import SwiftUI

/// The account on the profile: a single button while signed out; the address, a sign-out and a delete button once in.
struct AccountCard: View {
    @Environment(AuthStore.self) private var auth
    @State private var confirmsDeletion = false

    var body: some View {
        if auth.isAvailable {
            if let account = auth.account {
                signedIn(account)
                    .padding(AppSpacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppColors.Adaptive.cardSurface, in: RoundedRectangle(cornerRadius: AppRadius.xl))
                    .padding(.horizontal, AppSpacing.m)
                    .confirmationDialog("Supprimer votre compte ?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                        Button("Supprimer mon compte", role: .destructive) { Task { _ = await auth.deleteAccount() } }
                        Button("Annuler", role: .cancel) {}
                    } message: {
                        Text("Votre compte et les données synchronisées seront supprimés. Cette action est définitive.")
                    }
            } else {
                // Signed out: just the button, no card around it.
                Button { auth.showsSheet = true } label: {
                    Text("Créer un compte ou se connecter").frame(maxWidth: .infinity)
                }
                .buttonStyle(.optiquePrimary)
                    .padding(.horizontal, AppSpacing.m)
            }
        }
    }

    private func signedIn(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.st) {
            HStack(spacing: AppSpacing.s) {
                AccountAvatar(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name ?? account.email).typeStyle(.body).foregroundStyle(AppColors.Adaptive.textPrimary)
                    Text("Connecté avec \(account.provider.label)").typeStyle(.meta).foregroundStyle(AppColors.Adaptive.textMeta)
                }
            }
            HStack(spacing: AppSpacing.m) {
                Button("Se déconnecter") { Task { await auth.signOut() } }
                    .foregroundStyle(AppColors.Adaptive.textPrimary)
                Button("Supprimer mon compte") { confirmsDeletion = true }
                    .foregroundStyle(Color(light: "C46A6C", dark: "DC9496"))
            }
            .typeStyle(.metaMedium)
        }
    }
}
