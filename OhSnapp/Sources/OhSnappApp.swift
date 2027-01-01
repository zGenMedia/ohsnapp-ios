import SwiftUI
import GoogleSignIn
import Supabase
import UIKit
import MetricKit
import UserNotifications
import GoogleMobileAds

final class AppDelegate: NSObject, UIApplicationDelegate, MXMetricManagerSubscriber {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Bigger picture cache, so member photos do not reload on every screen.
        URLCache.shared = URLCache(memoryCapacity: 40 * 1024 * 1024, diskCapacity: 200 * 1024 * 1024)
        // Ads: adults only (18+ app), general-audience ad content, never personalised.
        MobileAds.shared.requestConfiguration.maxAdContentRating = GADMaxAdContentRating.teen
        MobileAds.shared.requestConfiguration.publisherPrivacyPersonalizationState = .disabled
        MobileAds.shared.start { _ in }
        // Crash reports from the last run (Apple's own diagnostics): sent to the same error log as the website. No member data.
        MXMetricManager.shared.add(self)
        // Alerts: taps on notifications open the right chat.
        UNUserNotificationCenter.current().delegate = PushDelegate.shared
        return true
    }
    // Alerts: Apple gives this phone's notification address (or refuses, e.g. before the App Store version).
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in Push.shared.got(hex) }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Api.logError("\(error)", "notifications not available")
        Task { @MainActor in Push.shared.got(nil) }
    }
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            for c in p.crashDiagnostics ?? [] {
                let what = "crash: \(c.exceptionType.map { "\($0)" } ?? "") signal \(c.signal.map { "\($0)" } ?? "") \(c.terminationReason ?? "")"
                let tree = String(decoding: c.callStackTree.jsonRepresentation(), as: UTF8.self)
                Api.logError(what, "ios crash (previous run): " + String(tree.prefix(280)))
            }
        }
    }
}

@main
struct OhSnappApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState.shared
    @StateObject private var fr = Fr.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(fr.lang) // a language switch redraws every screen, like the Android app
                .environmentObject(state)
                .preferredColorScheme(.dark)
                .onOpenURL { url in if !GIDSignIn.sharedInstance.handle(url) { rememberInvite(url) } }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in if let u = a.webpageURL { rememberInvite(u) } }
        }
        .onChange(of: phase) { p in
            if p == .active { Online.shared.start(); Task { await Inbox.shared.start(); await Inbox.shared.refresh() } }
            else { Online.shared.stop(); Task { await Inbox.shared.stop() } }
        }
    }

    /// An invite link (ohsnapp.ca/?ref=CODE): kept until the profile is set up, then claimed.
    private func rememberInvite(_ url: URL) {
        guard let ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "ref" })?.value?
            .trimmingCharacters(in: .whitespaces).lowercased(), !ref.isEmpty, ref.count <= 40 else { return }
        Prefs.set("ref", ref)
        // Already signed in: open their profile now (same as the website).
        if state.me != nil && state.root == .main { Task { _ = await openSavedRef() } }
    }
}

/// "Online now": tell the server every 2 minutes, only while the app is open and on screen.
@MainActor
final class Online {
    static let shared = Online()
    private var task: Task<Void, Never>?
    func start() {
        task?.cancel()
        task = Task {
            while !Task.isCancelled {
                if Api.uid != nil && AppState.shared.me != nil { await Api.touch() }
                try? await Task.sleep(nanoseconds: 120_000_000_000)
            }
        }
    }
    func stop() { task?.cancel(); task = nil }
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var likes = Likes.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Brand.bg.ignoresSafeArea()
            NavigationStack(path: $state.path) {
                rootScreen
                    .navigationBarHidden(true)
                    .navigationDestination(for: Screen.self) { s in
                        screen(s).navigationBarHidden(true).background(Brand.bg.ignoresSafeArea())
                    }
            }
            IntroWall().environmentObject(state)
            if let t = state.toastText {
                Text(t).font(Fonts.medium(15)).foregroundColor(Brand.text).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Brand.card2))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Brand.line, lineWidth: 1))
                    .padding(.horizontal, 20).padding(.bottom, 96)
                    .transition(.opacity)
                    .onTapGesture { state.toastText = nil }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state.toastText)
        .tint(Brand.pink)
        .task {
            await Api.ready()
            await state.route()
        }
        .sheet(item: $state.matchPop) { m in MatchPopView(info: m) }
        .sheet(isPresented: $likes.sheet) { LikesOutSheet() }
    }

    @ViewBuilder var rootScreen: some View {
        Group {
            switch state.root {
            case .loading: ProgressView().tint(Brand.pink).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .welcome: WelcomeScreen()
            case .onboarding: ProfileForm(isNew: true)
            case .main: MainScreen()
            case .setPassword: SetPasswordScreen().readable()
            }
        }
        .background(Brand.bg.ignoresSafeArea())
    }

    @ViewBuilder func screen(_ s: Screen) -> some View {
        switch s {
        case .auth(let join): AuthScreen(join: join).readable()
        case .forgot: ForgotScreen().readable()
        case .editProfile: ProfileForm(isNew: false).readable()
        case .chat(let m): ChatScreen(m: m).readable()
        case .profile(let p, let mid): ProfileScreen(preview: p, matchIdHint: mid).readable()
        case .invite: InviteScreen().readable()
        case .privacy: PrivacyScreen().readable()
        case .quiz: QuizScreen().readable()
        case .quick: QuickScreen().readable()
        case .code: CodeScreen().readable()
        case .vipAccess: VipAccessScreen().readable()
        case .myLikes: MyLikesScreen().readable()
        }
    }
}

extension View {
    /// On iPads and wide screens, keep screens at a readable phone-like width, centred.
    func readable() -> some View { frame(maxWidth: 640).frame(maxWidth: .infinity) }
}

/// Keeps the swipe-from-the-left-edge "back" gesture although the screens draw their own Back buttons.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

// MARK: - Welcome

struct WelcomeScreen: View {
    @ObservedObject var fr = Fr.shared
    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { g in
                // On wide screens (iPad, landscape) the photo is cut top and bottom: keep the top 12% off-screen at most,
                // so both heads stay in the clear upper part of the screen (never cut off heads). Same as the Android app.
                let imgH = 1200 * max(g.size.width / 896, g.size.height / 1200)
                let top = min(max(imgH - g.size.height, 0), imgH * 0.12)
                Image("couple_garden").resizable().scaledToFill()
                    .frame(width: g.size.width, height: imgH).offset(y: -top)
                    .frame(width: g.size.width, height: g.size.height, alignment: .top).clipped()
                    .accessibilityLabel(L("A redheaded woman and a Black man standing together in a rose garden at night"))
            }
            .ignoresSafeArea()
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Brand.bg.opacity(0.4), location: 0.45), .init(color: Brand.bg, location: 0.75)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Image("logo").resizable().scaledToFit().frame(width: 170, height: 152).accessibilityLabel(L("Oh Snapp"))
                Text(L("Redheads and Black Singles. Together.")).font(Fonts.display(30)).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true)
                Spacer().frame(height: 10)
                Muted("A dating community app bringing together redheads, Black singles and those who appreciate the chemistry between them. Real connections start here.")
                Spacer().frame(height: 20)
                BigButton("Join free") { AppState.shared.go(.auth(join: true)) }
                Spacer().frame(height: 8)
                SoftButton("Sign in", full: true) { AppState.shared.go(.auth(join: false)) }
                Spacer().frame(height: 10)
                Text(L("18+ · Free to join, with real moderators.")).font(Fonts.small()).foregroundColor(Brand.muted).frame(maxWidth: .infinity)
            }
            .padding(22)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            // Language switch, like the website's top bar.
            LangMenu { Text(verbatim: "🌐 " + fr.name).font(Fonts.bold()).foregroundColor(.white).padding(14) }
        }
    }
}

// MARK: - Join / Sign in

let emailPattern = #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#
func validEmail(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).range(of: emailPattern, options: .regularExpression) != nil }

struct AuthScreen: View {
    let join: Bool
    @EnvironmentObject var state: AppState
    @State private var email = ""
    @State private var pw = ""
    @State private var adult = false
    @State private var busy = false
    @State private var err: String?
    @State private var tried = false
    @State private var sentTo: String?
    @StateObject private var cap = Captcha()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BackButton()
                Image(join ? "redhead_pixie" : "couple_sunset").resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 24))
                    .accessibilityHidden(true)
                Spacer().frame(height: 18)
                if let to = sentTo {
                    Title("Check your email")
                    Spacer().frame(height: 8)
                    Muted("We sent a confirmation link to \(to). Tap it, then come back here and sign in.")
                    Spacer().frame(height: 16)
                    BigButton("Sign in") { state.path = [.auth(join: false)] }
                } else {
                    form
                }
            }
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder var form: some View {
        Title(join ? "Join Oh Snapp" : "Welcome back")
        Spacer().frame(height: 6)
        if join {
            if state.prelaunch { Muted("Welcome, founding member. We are just getting started. Set up your profile now and you will be ready the moment matching opens.") }
            else { Muted("Free for adults. You will set up your profile next. Nothing about you is shown until you finish it.") }
        }
        Spacer().frame(height: 14)
        Field(label: "Email", text: $email, error: tried && !validEmail(email) ? "Enter your email address" : nil,
              keyboard: .emailAddress, maxLen: 120, contentType: .username)
        Spacer().frame(height: 10)
        Field(label: "Password", text: $pw, hint: join ? "At least 8 characters." : nil, error: tried && pw.count < 8 ? "Use at least 8 characters" : nil,
              secure: true, maxLen: 72, contentType: join ? .newPassword : .password)
        if join {
            Spacer().frame(height: 10)
            CheckRow($adult, error: tried && !adult) {
                VStack(alignment: .leading, spacing: 4) {
                    Para("I am an adult where I live (18 in most places, 19 in some provinces and states, 21 in Mississippi), and I agree to the Terms and Community guidelines. I have read the Privacy policy.")
                    FlowLayout(spacing: 14) {
                        LinkButton("Terms") { openLink(Config.siteURL + "#terms") }
                        LinkButton("Guidelines") { openLink(Config.siteURL + "#guidelines") }
                        LinkButton("Privacy") { openLink(Config.siteURL + "#privacy") }
                    }
                }
            }
        }
        Spacer().frame(height: 10)
        CaptchaBox(c: cap)
        if let e = err { Spacer().frame(height: 8); Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        Spacer().frame(height: 16)
        BigButton(busy ? "One moment…" : join ? "Create account" : "Sign in", enabled: !busy) { submit() }
        GoogleButton(join: join, adult: adult, cap: cap, err: $err, tried: $tried)
        Spacer().frame(height: 10)
        if join {
            LinkButton("Already a member? Sign in") { state.path = [.auth(join: false)] }
        } else {
            FlowLayout(spacing: 16) {
                LinkButton("New here? Join") { state.path = [.auth(join: true)] }
                LinkButton("Forgot password?") { state.go(.forgot) }
            }
        }
    }

    private func submit() {
        tried = true; err = nil
        if !validEmail(email) || pw.count < 8 || (join && !adult) {
            err = join && !adult ? "Please tick the box above to continue." : nil
            return
        }
        busy = true
        let e = email.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                let tok = try await cap.await_()
                if join {
                    let ready = try await Api.signUp(email: e, password: pw, captcha: tok)
                    if !ready { sentTo = e; busy = false; return }
                } else { try await Api.signIn(email: e, password: pw, captcha: tok) }
                await state.route()
                // Members who just signed in: someone's invite link first, else 3 seconds of new faces, then Matches.
                if state.me != nil, !(await openSavedRef()) {
                    await Wall.shared.show()
                    if !Wall.shared.faces.isEmpty { state.tab = .matches }
                }
            } catch { err = friendly(error); busy = false; cap.reset() }
        }
    }
}

struct ForgotScreen: View {
    @State private var email = ""
    @State private var done = false
    @State private var busy = false
    @StateObject private var cap = Captcha()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BackButton()
                Title("Reset your password")
                if done {
                    Muted("If \(email) has an account, a reset link is on its way. Open it on this phone to choose a new password, then sign in here.")
                } else {
                    Muted("Enter your email and we will send you a link to choose a new password.")
                    Field(label: "Email", text: $email, keyboard: .emailAddress, maxLen: 120, contentType: .username)
                    CaptchaBox(c: cap)
                    BigButton(busy ? "Sending…" : "Send reset link", enabled: !busy && email.contains("@")) {
                        busy = true
                        Task {
                            do { try await Api.resetPassword(email: email.trimmingCharacters(in: .whitespaces), captcha: try await cap.await_()); done = true }
                            catch { cap.reset(); AppState.shared.fail(error, "Link not sent") }
                            busy = false
                        }
                    }
                }
            }
            .padding(22)
        }
    }
}

// MARK: - Main (bottom tabs)

struct MainScreen: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var inbox = Inbox.shared
    @ObservedObject var vip = Vip.shared
    var body: some View {
        TabView(selection: Binding(get: { state.tab }, set: { t in
            if t == .discover && state.tab != .discover { Deck.shared.reset() }
            state.tab = t
        })) {
            ForEach(MainTab.allCases) { t in
                tabContent(t)
                    .frame(maxWidth: 640).frame(maxWidth: .infinity)
                    .background(Brand.bg.ignoresSafeArea())
                    .safeAreaInset(edge: .bottom, spacing: 0) { AdBanner() }
                    .tabItem { Label(L(t.label), systemImage: t.icon) }
                    .badge(t == .matches ? inbox.unread + vip.unseen : 0)
                    .tag(t)
            }
        }
        .onAppear {
            let a = UITabBarAppearance()
            a.configureWithOpaqueBackground()
            a.backgroundColor = UIColor(Brand.card)
            UITabBar.appearance().standardAppearance = a
            UITabBar.appearance().scrollEdgeAppearance = a
            UITabBar.appearance().unselectedItemTintColor = UIColor(Brand.muted)
        }
    }

    @ViewBuilder func tabContent(_ t: MainTab) -> some View {
        switch t {
        case .discover: DiscoverScreen()
        case .nearby: NearbyScreen()
        case .matches: MatchesScreen()
        case .lounge: LoungeScreen()
        case .me: MeScreen()
        }
    }
}
