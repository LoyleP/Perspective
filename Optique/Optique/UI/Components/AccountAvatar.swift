import SwiftUI

/// The reader's picture: the one they chose, else the one that came with their Google account, else a plain account
/// icon. Round, at any size.
struct AccountAvatar: View {
    @Environment(AuthStore.self) private var auth: AuthStore?
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            if let data = auth?.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url = auth?.account?.imageURL.flatMap(URL.init(string:)), url.scheme?.hasPrefix("http") == true {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { icon }
                }
            } else {
                icon
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var icon: some View {
        LucideIcon("circle-user", size: size)
            .foregroundStyle(AppColors.Adaptive.textMeta)
    }
}
