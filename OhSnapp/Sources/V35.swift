import SwiftUI
import UIKit
import WebKit
import PhotosUI

// Mirrors android V35.kt: regions, "I am human" check, profile codes, requests with a note, stats,
// view-once photos and the 3-second sign-in wall.

// MARK: - Regions of every other country (same file as the website: regions.json)

enum Regions {
    private static let all: [String: [String]] = {
        guard let u = Bundle.main.url(forResource: "regions", withExtension: "json"), let d = try? Data(contentsOf: u),
              let o = try? JSONDecoder().decode([String: [String]].self, from: d) else { return [:] }
        return o
    }()
    static func of(_ country: String?) -> [String] {
        guard let c = country, !Lists.homeCountries.contains(c), let cc = Lists.countryCode[c] else { return [] }
        return all[cc] ?? []
    }
}

// MARK: - "I am human" check (Cloudflare Turnstile on ohsnapp.ca/captcha/, in a small web view)

/// One check: the one-time token Turnstile gave us, or that it failed to load.
@MainActor
final class Captcha: ObservableObject {
    @Published var token: String?
    @Published var failed = false
    @Published var reload = 0
    /// Waits up to 15 s for the token, like the website. Throws a plain message if there is none.
    func await_() async throws -> String {
        for _ in 0..<60 {
            if let t = token { return t }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        throw ApiError(message: "Please finish the \"I am human\" check and try again.")
    }
    /// A token works once: after any try, ask Cloudflare for a new one.
    func reset() { token = nil; failed = false; reload += 1 }
}

struct CaptchaBox: View {
    @ObservedObject var c: Captcha
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CaptchaWeb(c: c, reload: c.reload).frame(height: 80).clipShape(RoundedRectangle(cornerRadius: 12))
            if c.failed {
                Text(L("The \"I am human\" check could not load. Check your connection and refresh the page.")).font(Fonts.small()).foregroundColor(Brand.error)
            }
        }
    }
}

private struct CaptchaWeb: UIViewRepresentable {
    let c: Captcha
    let reload: Int
    final class Coord: NSObject, WKScriptMessageHandler {
        let c: Captcha
        var shown = -1
        init(_ c: Captcha) { self.c = c }
        func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any], let kind = d["kind"] as? String else { return }
            let value = d["value"] as? String ?? ""
            Task { @MainActor in
                switch kind {
                case "token": self.c.failed = false; self.c.token = value
                case "error": self.c.token = nil; self.c.failed = true
                default: self.c.token = nil
                }
            }
        }
    }
    func makeCoordinator() -> Coord { Coord(c) }
    private func url() -> URL { URL(string: Config.siteURL + "captcha/?lang=" + Fr.shared.lang + "&r=\(Int(Date().timeIntervalSince1970))")! }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "captcha")
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false; w.backgroundColor = .clear; w.scrollView.isScrollEnabled = false
        context.coordinator.shown = reload
        w.load(URLRequest(url: url()))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        if context.coordinator.shown != reload { context.coordinator.shown = reload; w.load(URLRequest(url: url())) }
    }
    static func dismantleUIView(_ w: WKWebView, coordinator: Coord) { w.configuration.userContentController.removeScriptMessageHandler(forName: "captcha") }
}

// MARK: - Profile codes

/// Pulls the code out of a pasted link (?ref=, #join-, #code-) or returns what was typed.
func codeFrom(_ raw: String) -> String {
    if let r = raw.range(of: #"(?:[?&]ref=|#join-|#code-)([A-Za-z0-9]+)"#, options: .regularExpression) {
        let hit = String(raw[r])
        if let eq = hit.lastIndex(where: { $0 == "=" || $0 == "-" }) { return String(hit[hit.index(after: eq)...]) }
    }
    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
}

struct CodeScreen: View {
    @EnvironmentObject var state: AppState
    @State private var code = ""
    @State private var err: String?
    @State private var busy = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BackButton()
                Title("Open a profile by code")
                Muted("Met someone at an event or online? Ask for their Oh Snapp profile code, type it here and send them a request. You can chat once they accept.")
                Field(label: "Profile code", text: $code, hint: "8 letters and numbers. You can also paste their invite link.", error: err, keyboard: .asciiCapable, maxLen: 200)
                BigButton(busy ? "One moment…" : "Open profile", enabled: !busy) { open() }
                CardBox {
                    Text(L("Your own code")).font(Fonts.title()).foregroundColor(Brand.text)
                    Muted("Give yours to someone you met so they can find you.")
                    Text(state.me?.inviteCode ?? "").font(Fonts.headline()).foregroundColor(Brand.text).textSelection(.enabled)
                    SoftButton("Copy my code") { UIPasteboard.general.string = state.me?.inviteCode ?? ""; state.toast("Code copied") }
                }
                Muted("Safety: requests follow the same rules as Discover. People you block, or who block you, cannot find you by code.")
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }
    private func open() {
        let c = codeFrom(code)
        if c.isEmpty { err = "Type the code first"; return }
        busy = true; err = nil
        Task {
            do {
                if let id = try await Api.profileByCode(c) {
                    if id == Api.uid { err = "That is your own code." }
                    else if let p = try await Api.profileView(id) { state.go(.profile(p, matchId: nil)) }
                    else { err = "This profile is not available." }
                } else { err = "No profile has that code. Check the letters and numbers, or ask them for it again." }
            } catch { err = friendly(error) }
            busy = false
        }
    }
}

/// Me: my code, copy, open someone's code, get a new code (two taps).
struct CodeCard: View {
    @EnvironmentObject var state: AppState
    @State private var sure = false
    var body: some View {
        CardBox {
            Text(L("Your profile code")).font(Fonts.title()).foregroundColor(Brand.text)
            Muted("Met someone at an event or online? Give them your code. They type it in Oh Snapp to open your profile and send you a request, even if you would never meet in Discover.")
            Text(state.me?.inviteCode ?? "").font(Fonts.headline()).foregroundColor(Brand.text).textSelection(.enabled)
            FlowLayout(spacing: 8) {
                SoftButton("Copy my code") { UIPasteboard.general.string = state.me?.inviteCode ?? ""; state.toast("Code copied") }
                BigButton("Open a profile by code") { state.go(.code) }.frame(maxWidth: 280)
                SoftButton(sure ? "Tap again: your old code and old invite links stop working" : "Get a new code") {
                    if !sure { sure = true; return }
                    Task {
                        do { _ = try await Api.newCode(); await state.reloadMe(); state.toast("New code ready") } catch { state.fail(error, "No new code") }
                        sure = false
                    }
                }
            }
        }
    }
}

/// Signed in from someone's invite link or code: open their profile (like the website). Returns true if it did.
@MainActor
func openSavedRef() async -> Bool {
    let st = AppState.shared
    guard let me = st.me, let ref = Prefs.string("ref"), !ref.hasPrefix("vip"), ref != me.inviteCode else { return false }
    Prefs.set("ref", nil)
    guard let id = try? await Api.profileByCode(ref), id != Api.uid, let p = try? await Api.profileView(id) else { return false }
    st.go(.profile(p, matchId: nil)); return true
}

/// Send a request with an optional note (like + note).
struct RequestSheet: View {
    let p: PublicProfile
    var prefill = ""
    let done: (String?) -> Void
    let close: () -> Void
    @State private var note = ""
    @State private var busy = false
    @State private var check: [String]?
    var body: some View {
        SheetFrame("Send a request", confirm: "Send request", confirmEnabled: !busy, onConfirm: {
            let hits = flaggedWords(note)
            if hits.isEmpty { send() } else { check = hits }
        }, close: close) {
            Muted("Add a short note so they know who you are. If they accept, it is a match and you can chat.")
            Field(label: "Your note (optional)", text: $note, hint: "\(note.count) / 300", maxLen: 300, multiline: true, minLines: 3)
        }
        .wordCheck($check, post: false) { send() }
        .onAppear { if note.isEmpty { note = prefill } }
    }
    private func send() {
        busy = true
        Task {
            do {
                let t = note.trimmingCharacters(in: .whitespacesAndNewlines)
                let mid = try await Api.sendRequest(p.id, note: t.isEmpty ? nil : t)
                AppState.shared.toast(mid != nil ? "It is a match!" : "Request sent. If they accept, it is a match.")
                done(mid)
            } catch { AppState.shared.fail(error, "Request not sent") }
            busy = false
        }
    }
}

/// On a profile: the note they sent me, or the one I sent them (until it is a match).
struct NoteBox: View {
    let p: PublicProfile
    var body: some View {
        if p.matchId == nil, let n = pick() {
            VStack(alignment: .leading, spacing: 4) {
                Text(L(n.0)).font(Fonts.small()).foregroundColor(Brand.muted)
                Para(n.1, verbatim: true, font: Fonts.body(17))   // member's own words: never translated
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Brand.card2))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Brand.pink.opacity(0.45), lineWidth: 1))
        }
    }
    private func pick() -> (String, String)? {
        if let t = p.theirNote, !t.isEmpty { return ("Their note to you", t) }
        if let t = p.myNote, !t.isEmpty { return ("Your note", t) }
        return nil
    }
}

struct StatsLine: View {
    let p: PublicProfile
    var body: some View {
        if let s = p.stats, p.id != Api.uid {
            let likes = "\(s.likes) " + L(s.likes == 1 ? "like received" : "likes received")
            let passes = "\(s.passes) " + L(s.passes == 1 ? "profile passed on" : "profiles passed on")
            Text("♥ " + likes + "  ·  " + passes).font(Fonts.body()).foregroundColor(Brand.muted)
        }
    }
}

/// Me: my own numbers, with the switch to show them on my profile (off by default).
struct StatsCard: View {
    @EnvironmentObject var state: AppState
    @State private var st: ProfileStats?
    @State private var on = false
    var body: some View {
        CardBox {
            Text(L("Your profile stats")).font(Fonts.title()).foregroundColor(Brand.text)
            if let s = st {
                Button { state.go(.myLikes) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(s.likes) " + L(s.likes == 1 ? "like your profile received" : "likes your profile received")).font(Fonts.body(17)).foregroundColor(Brand.text)
                        Text(L("See who they are") + " ›").font(Fonts.bold()).foregroundColor(Brand.pink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("\(s.passes) " + L(s.passes == 1 ? "profile you passed on" : "profiles you passed on")).font(Fonts.body(17)).foregroundColor(Brand.text)
            } else { SkelBox(height: 60) }
            ToggleRow(title: "Show these numbers on my profile.", detail: "Off: only you see them.", isOn: on) { v in
                on = v
                Task {
                    do {
                        try await Api.updateSettings(["show_stats": .bool(v)]); await state.reloadMe()
                        state.toast(v ? "Your stats show on your profile" : "Your stats are hidden from others")
                    } catch { on = !v; state.fail(error, "Not saved") }
                }
            }
        }
        .task {
            on = state.me?.showStats ?? false
            var s: ProfileStats?
            if let id = Api.uid { s = try? await Api.profileStats(id) }
            st = s ?? ProfileStats(likes: 0, passes: 0, shown: on)
            on = st?.shown ?? on
        }
    }
}

/// Everyone who likes my profile (opened from the number in "Your profile stats"); same list as the website.
struct MyLikesScreen: View {
    @EnvironmentObject var state: AppState
    @State private var list: [PublicProfile]?
    @State private var more = false
    @State private var busy = false
    private let page = 60
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BackButton()
                Title("People who like your profile")
                if let l = list {
                    if l.isEmpty { Muted("Nobody yet.") } else {
                        Muted("Tap someone to open their profile.")
                        LikesGrid(people: l) { x in
                            if x.matchId != nil { return L("It's a match!") }
                            if x.myChoice == "pass" { return L("You passed") }
                            return Lists.communityShort[x.community].map { L($0) } ?? ""
                        }
                        if more { SoftButton("Show more people", full: true) { loadMore() }.disabled(busy) }
                    }
                } else { SkeletonRows() }
            }
            .padding(16)
        }
        .background(Brand.bg)
        .task {
            guard list == nil else { return }
            do { let l = try await Api.myLikes(0, limit: page); list = l; more = l.count == page } catch { state.fail(error, "Could not load"); list = [] }
        }
    }
    private func loadMore() {
        guard !busy, let l = list else { return }
        busy = true
        Task {
            do { let m = try await Api.myLikes(l.count, limit: page); list = l + m; more = m.count == page } catch { state.fail(error, "Could not load") }
            busy = false
        }
    }
}

// MARK: - View-once photos

/// Before sending: the photo, the plain rules (same as the website), then Send.
struct SnapSendSheet: View {
    let data: Data
    let to: String
    let send: (Data) async throws -> Void
    let close: () -> Void
    @State private var busy = false
    var body: some View {
        SheetFrame("Send a view-once photo", confirm: busy ? "Sending…" : L("Send to") + " " + to, confirmEnabled: !busy, onConfirm: { go() }, close: close) {
            if let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 240).clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel(L("The photo you chose"))
            }
            ForEach(["It opens once, for up to 10 seconds, then it is deleted from our servers.",
                     "The iPhone cannot block screenshots. If one is taken, the sender is told in the chat.",
                     "Never send anything you would not want shared. Follow the community guidelines: no nudity or anything sent without consent.",
                     "Not opened within 7 days: it is deleted."], id: \.self) { Para("• " + L($0), verbatim: true) }
        }
    }
    private func go() {
        busy = true
        Task {
            do { try await send(try shrinkPhoto(data)); AppState.shared.toast("View-once photo sent"); close() }
            catch { AppState.shared.fail(error, "Photo not sent") }
            busy = false
        }
    }
}

/// Full screen, 10 seconds, my name across it; hidden while the screen is recorded; a screenshot tells the sender.
/// The file is deleted as soon as it closes.
struct SnapViewer: View {
    let url: URL
    let path: String
    let snapId: Int64
    let from: String
    let report: () -> Void
    let close: () -> Void
    @State private var left = 10
    @State private var captured = UIScreen.main.isCaptured
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if captured {
                Muted("Screen recording is on, so this photo is hidden.").padding(30)
            } else {
                AsyncImage(url: url) { ph in
                    switch ph {
                    case .success(let img): img.resizable().scaledToFit()
                    case .failure: Muted("This photo could not load.")
                    default: ProgressView().tint(.white)
                    }
                }
                .accessibilityLabel(L("View-once photo"))
                let stamp = "OhSnapp.ca · " + L("From") + " " + from // the sender, never the viewer (Jay, Dec 17)
                VStack(spacing: 60) { ForEach(0..<6, id: \.self) { _ in Text(verbatim: stamp).font(Fonts.bold(18)).foregroundColor(.white.opacity(0.22)) } }
                    .rotationEffect(.degrees(-24)).allowsHitTesting(false).accessibilityHidden(true)
            }
            VStack {
                HStack {
                    Text(from).font(Fonts.bold()).foregroundColor(.white)
                    Spacer()
                    Text(L("Tap anywhere to close")).font(Fonts.small()).foregroundColor(Color(white: 0.87))
                    Text("\(left)").font(Fonts.bold()).foregroundColor(.white).padding(.leading, 8)
                }.padding(16)
                Spacer()
                LinkButton("Report this photo", color: .white) { report() }.padding(12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .task { while left > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000); left -= 1 }; close() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            Task { await Api.snapScreenshot(snapId) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in captured = UIScreen.main.isCaptured }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in close() }
        .onDisappear {
            let p = path
            Task { do { try await Api.snapDone(p) } catch { Api.logError("\(error)", "view-once file not deleted (sender's app will clean up)") } }
        }
    }
}

struct SnapPick: Identifiable { let id = UUID(); let data: Data }
struct SnapOpen: Identifiable { let url: URL; let path: String; let snapId: Int64; var video = false; var id: Int64 { snapId } }

// MARK: - Sign-in wall: newest members (not private) for 3 seconds

@MainActor
final class Wall: ObservableObject {
    static let shared = Wall()
    @Published var faces: [WallFace] = []
    func show() async {
        faces = ((try? await Api.introWall()) ?? []).filter { ($0.photo ?? "").isEmpty == false && !($0.photo ?? "").hasPrefix("data:") }
    }
}

struct IntroWall: View {
    @ObservedObject var wall = Wall.shared
    @State private var start = Date()
    var body: some View {
        if !wall.faces.isEmpty {
            GeometryReader { g in
                let cols = g.size.width >= 1000 ? 7 : g.size.width >= 600 ? 5 : 3
                let width = g.size.width * 1.4
                let tileW = (width - 12 * CGFloat(cols - 1)) / CGFloat(cols)
                let tileH = tileW / 0.75
                let per = 8
                let strip = (tileH + 12) * CGFloat(per)
                ZStack {
                    Brand.bg.ignoresSafeArea()
                    TimelineView(.animation) { tl in
                        let shift = CGFloat(tl.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 9) / 9)
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(0..<cols, id: \.self) { c in
                                let y = c % 2 == 0 ? -strip * shift : -strip * (1 - shift)
                                VStack(spacing: 12) {
                                    ForEach(0..<(per * 2), id: \.self) { i in
                                        let f = wall.faces[(c * 2 + i % per) % wall.faces.count]
                                        Button { tap(f) } label: {
                                            ZStack(alignment: .bottomLeading) {
                                                RemoteImage(url: f.photo)
                                                Text(f.displayName).font(Fonts.bold(14)).foregroundColor(.white).lineLimit(1).padding(8)
                                            }
                                            .frame(width: tileW, height: tileH).clipShape(RoundedRectangle(cornerRadius: 18))
                                        }
                                        .buttonStyle(.plain).accessibilityLabel(f.displayName)
                                    }
                                }
                                .frame(width: tileW, height: g.size.height * 1.5, alignment: .top)
                                .offset(y: y).clipped()
                            }
                        }
                        .frame(width: width, height: g.size.height * 1.5)
                        .rotationEffect(.degrees(-8))
                        .position(x: g.size.width / 2, y: g.size.height / 2)
                    }
                    VStack {
                        LinearGradient(colors: [Brand.bg, .clear], startPoint: .top, endPoint: .bottom).frame(height: g.size.height * 0.22)
                        Spacer()
                        LinearGradient(colors: [.clear, Brand.bg], startPoint: .top, endPoint: .bottom).frame(height: g.size.height * 0.22)
                    }.allowsHitTesting(false).ignoresSafeArea()
                    VStack(spacing: 4) {
                        Text(L("New on Oh Snapp")).font(Fonts.headline()).foregroundColor(Brand.text)
                        Text(L("Tap someone to see their profile")).font(Fonts.body()).foregroundColor(Brand.muted)
                        Spacer()
                        HStack { Spacer(); SoftButton("Skip") { wall.faces = [] } }.padding(16)
                    }.padding(.top, 18)
                }
            }
            .transition(.opacity)
            .task(id: wall.faces.count) { start = Date(); try? await Task.sleep(nanoseconds: 3_000_000_000); wall.faces = [] }
        }
    }
    private func tap(_ f: WallFace) {
        wall.faces = []
        Task {
            if let p = try? await Api.profileView(f.id) { AppState.shared.go(.profile(p, matchId: nil)) }
            else { AppState.shared.toast("This profile is not available.") }
        }
    }
}
