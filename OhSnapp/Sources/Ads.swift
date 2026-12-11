import SwiftUI
import UIKit
import GoogleMobileAds

/// One banner ad above the tab bar, as in the Android app. Ads are non-personalised (set at start-up), so nothing
/// about a member's community, preferences or matches is used for ads. Never shown in chats, sign-up or the Privacy centre.
struct AdBanner: View {
    var body: some View {
        let size = currentOrientationAnchoredAdaptiveBanner(width: min(UIScreen.main.bounds.width, 640))
        BannerBox(adSize: size)
            .frame(width: size.size.width, height: size.size.height)
            .frame(maxWidth: .infinity)
            .background(Brand.bg)
    }
}

private struct BannerBox: UIViewRepresentable {
    let adSize: AdSize
    func makeUIView(context: Context) -> BannerView {
        let v = BannerView(adSize: adSize)
        v.adUnitID = Config.bannerID
        v.rootViewController = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        if !Config.bannerID.isEmpty { v.load(Request()) }
        return v
    }
    func updateUIView(_ v: BannerView, context: Context) {}
}
