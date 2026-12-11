import Foundation

/// Fixed settings: the same Supabase project and website the Android app and ohsnapp.ca use.
enum Config {
    static let supabaseURL = URL(string: "https://lwotukdtnkdrxghyqgea.supabase.co")!
    /// Publishable key: safe to ship in apps (the database rules decide what anyone can read or write).
    static let supabaseKey = "sb_publishable_Vl1rhLwD2xeCfAvbkVeu2g_8j-g70XU"
    static let siteURL = "https://ohsnapp.ca/"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1" }
    /// AdMob banner id, from Info.plist (Google's test id in test builds, the real one in the App Store build).
    static var bannerID: String { Bundle.main.object(forInfoDictionaryKey: "OhSnappBannerID") as? String ?? "" }
}
