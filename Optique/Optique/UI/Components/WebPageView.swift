import SwiftUI
import WebKit

/// A web page inside the app: the page, a progress wheel while it loads, the title in the bar and the usual back
/// button. For links that are not an article (the Assemblée's live video, for instance).
struct WebPageView: View {
    let url: URL
    let title: String

    @State private var webView = WKWebView()
    @State private var isLoading = true
    @State private var barsVisible = true

    var body: some View {
        ZStack {
            WebViewRepresentable(webView: webView, url: url, isLoading: $isLoading, barsVisible: $barsVisible)
                .background(AppColors.Adaptive.background)
            if isLoading {
                ProgressView().tint(AppColors.Adaptive.textPrimary)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .appBackButton()
        .toolbar(barsVisible ? .visible : .hidden, for: .navigationBar)
    }
}
