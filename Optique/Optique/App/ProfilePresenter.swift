import SwiftUI

/// Opens the profile over the whole app as a full-screen sheet that comes up from the bottom.
@MainActor
@Observable
final class ProfilePresenter {
    var isOpen = false
}

private struct ProfilePresenterKey: EnvironmentKey {
    @MainActor static let defaultValue = ProfilePresenter()
}

extension EnvironmentValues {
    var profilePresenter: ProfilePresenter {
        get { self[ProfilePresenterKey.self] }
        set { self[ProfilePresenterKey.self] = newValue }
    }
}
