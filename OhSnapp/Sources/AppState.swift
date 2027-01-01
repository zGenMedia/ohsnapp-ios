import SwiftUI
import Supabase
import UIKit

/// Screens opened on top of the main tabs (Back returns to the one below).
enum Screen: Hashable {
    case auth(join: Bool)
    case forgot
    case editProfile
    case chat(MatchRow)
    case profile(PublicProfile, matchId: String?)
    case invite
    case privacy
    case quiz
    case quick
    case code
    case vipAccess
    case myLikes
}

/// The bottom screen: what the member sees with nothing opened on top.
enum RootScreen { case loading, welcome, onboarding, main, setPassword }

enum MainTab: String, CaseIterable, Identifiable {
    case discover, nearby, matches, lounge, me
    var id: String { rawValue }
    var label: String { switch self { case .discover: return "Discover"; case .nearby: return "Nearby"; case .matches: return "Matches"; case .lounge: return "Lounge"; case .me: return "Me" } }
    var icon: String { switch self { case .discover: return "heart.fill"; case .nearby: return "square.grid.2x2.fill"; case .matches: return "bubble.left.and.bubble.right.fill"; case .lounge: return "person.3.fill"; case .me: return "person.crop.circle.fill" } }
}

/// "It's a match!": who, and the match id for the chat.
struct MatchPopInfo: Identifiable { let p: PublicProfile; let matchId: String; var id: String { matchId } }

/// Small saved settings on this phone (same names as the Android app's).
enum Prefs {
    static let d = UserDefaults.standard
    static func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    static func set(_ k: String, _ v: Any?) { d.set(v, forKey: k) }
    static func string(_ k: String) -> String? { d.string(forKey: k) }
}

/// Where the member is in the app, and what we know about them.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    @Published var root: RootScreen = .loading
    @Published var path: [Screen] = []
    @Published var tab: MainTab = .discover
    @Published var me: MyProfile?
    @Published var site = SiteStatus()
    /// "It's a match!" pop-up, shown over any screen.
    @Published var matchPop: MatchPopInfo?
    @Published var toastText: String?
    /// Lounge sub-tab: Posts or Meet-ups.
    @Published var meetups = false
    /// An opener picked on the match pop, put in the chat box.
    var draft: String?
    private var toastTask: Task<Void, Never>?

    var prelaunch: Bool { site.prelaunch ?? false }
    /// Discover waits in founding-member mode, unless demo profiles are shown to everyone (Jay, Dec 17).
    var discoverWaits: Bool { prelaunch && !(site.demoOpen ?? false) }

    func go(_ s: Screen) { path.append(s) }
    func back() { if !path.isEmpty { path.removeLast() } }
    func replaceAll(_ r: RootScreen) { path = []; root = r }
    /// Close everything on top and show a main tab.
    func home(_ t: MainTab) { path = []; root = .main; tab = t }

    func toast(_ msg: String) {
        let text = L(msg)
        toastText = text
        UIAccessibility.post(notification: .announcement, argument: text)
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(nanoseconds: 3_500_000_000); if !Task.isCancelled { toastText = nil } }
    }
    func fail(_ e: Error, _ what: String) {
        Api.logError("\(e)", what)
        toast(L(what) + ": " + L(friendly(e)))
    }

    /// After start-up or sign-in: decide where the member belongs.
    func route() async {
        Deck.shared.reset(); matchPop = nil
        if Api.uid == nil { Quiz.shared.mine = nil; replaceAll(.welcome); return }
        if let s = try? await Api.siteStatus() { site = s }
        // Joined with Google: an Oh Snapp password comes first (v43, same as the website and Android).
        if GoogleAuth.needsPassword() { me = try? await Api.myProfile(); replaceAll(.setPassword); return }
        var p: MyProfile?
        do { p = try await Api.myProfile() } catch { fail(error, "Could not load your profile") }
        me = p
        guard let p else { replaceAll(.onboarding); return }
        await Quiz.shared.load()
        // Returning members land on Matches: likes and messages first. No matches and nobody waiting yet: swiping instead.
        let canSwipe = p.consentSensitiveAt != nil && (!discoverWaits || p.demo) && Lists.homeCountries.contains(p.homeCountry)
        var nothingYet = false
        if canSwipe {
            let m = (try? await Api.matches()) ?? [MatchRow(matchId: "x", createdAt: "", other: PublicProfile())]
            let l = (try? await Api.whoLikesMe()) ?? [PublicProfile()]
            nothingYet = m.isEmpty && l.isEmpty
        }
        tab = nothingYet ? .discover : .matches
        replaceAll(.main)
        await Api.touch()
        await Inbox.shared.start()
        Task { await Push.shared.resume() }   // alerts: keep notifications on this phone after signing in again
    }
    func reloadMe() async { if let p = try? await Api.myProfile() { me = p } }
    func signOut() async {
        await Inbox.shared.stop()
        await Push.shared.forget()   // alerts: the next person on this phone does not get this member's notifications
        await Api.signOut()
        me = nil; tab = .discover; replaceAll(.welcome)
    }
}

func nowIso() -> String { ISO8601DateFormatter().string(from: Date()) }

/// Opens a web page. Our own website opens in the same language as the app.
func openLink(_ url: String) {
    var u = url
    if Fr.shared.on && url.hasPrefix(Config.siteURL) && !url.contains("lang=") {
        let parts = url.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let base = parts[0]
        u = base + (base.contains("?") ? "&" : "?") + "lang=" + Fr.shared.lang + (parts.count > 1 && !parts[1].isEmpty ? "#" + parts[1] : "")
    }
    if let link = URL(string: u) { UIApplication.shared.open(link) }
}
