import SwiftUI
import Supabase
import UIKit

// Dating basics shared by Discover, profiles, Matches, chat and the Lounge (same as the Android app's Dating.kt).

/// Where you are in Discover. Kept here so opening a full profile and coming back keeps your place.
@MainActor
final class Deck: ObservableObject {
    static let shared = Deck()
    @Published var list: [PublicProfile]?
    @Published var idx = 0
    @Published var sameCity = false
    @Published var lastPassed: PublicProfile?
    /// People answered on their full profile: left out of the deck when you come back.
    var done = Set<String>()
    /// Second-look people already shown again this round (the round ends when everyone was seen again).
    var seenAgain = Set<String>()
    func reset() { list = nil; idx = 0; done.removeAll(); seenAgain.removeAll() }
}

/// Daily likes, same rules as the website. Passes and saves never run out. When today's likes are used up the
/// database refuses the like (DAILY_LIKES_USED) and the person is saved instead, so swiping never stops.
@MainActor
final class Likes: ObservableObject {
    static let shared = Likes()
    @Published var status: LikeStatus?
    @Published var sheet = false
    private var sheetDay: String?

    func refresh() async {
        do { status = try await Api.likeStatus() } catch { Api.logError("\(error)", "like count not loaded"); status = nil }
    }
    /// "midnight", or the local time the likes come back.
    func refill() -> String {
        guard let s = status?.resetsAt, let d = parseDate(s) else { return "midnight" }
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        if c.hour == 0 && c.minute == 0 { return "midnight" }
        return clock(d)
    }
    static func isLimit(_ e: Error) -> Bool { "\(e)".contains("DAILY_LIKES_USED") || ((e as? LocalizedError)?.errorDescription ?? "").contains("DAILY_LIKES_USED") }
    /// Like p, or save p when today's likes are used up. Returns the match id (if any) and whether it was saved instead.
    func likeOrSave(_ p: PublicProfile) async throws -> (String?, Bool) {
        do {
            let mid = try await Api.swipe(p.id, "like")
            if var s = status, !s.isUnlimited, mid == nil { s.used = (s.used ?? 0) + 1; s.left = max(0, (s.left ?? 0) - 1); status = s }
            return (mid, false)
        } catch {
            if !Likes.isLimit(error) { throw error }
            _ = try await Api.swipe(p.id, "save")
            var s = status ?? LikeStatus()
            s.left = 0; s.unlimited = false; status = s
            let today = dayKey(Date())
            if sheetDay != today { sheetDay = today; sheet = true }
            else { AppState.shared.toast("Saved \(p.displayName). Like them when your likes refill at \(refill()).") }
            return (nil, true)
        }
    }
}

struct LikesOutSheet: View {
    @ObservedObject var likes = Likes.shared
    var body: some View {
        SheetFrame("You've used today's likes", confirm: "Keep swiping", cancel: "Close", onConfirm: { likes.sheet = false }, close: { likes.sheet = false }) {
            Para("Don't stop now. Keep swiping: anyone you swipe right on is saved, so you can like them when your likes refill at \(likes.refill()).")
            Muted("Liking someone who already likes you always works, and it's an instant match. Find saved people under Matches, in Saved.")
        }
        .presentationDetents([.medium])
    }
}

// MARK: - dates

func parseDate(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    if let d = f.date(from: s) { return d }
    // Postgres style: "2026-12-09 17:40:00.123+00"
    let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX")
    for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSXXXXX", "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSX", "yyyy-MM-dd HH:mm:ssX"] {
        p.dateFormat = fmt
        if let d = p.date(from: s) { return d }
    }
    return nil
}
/// "now", "5m", "3h", "2d" (shown as "5m ago" and translated by the patterns).
func ago(_ s: String?) -> String {
    guard let d = parseDate(s) else { return "" }
    let t = Int(Date().timeIntervalSince(d))
    if t < 60 { return "now" }
    if t < 3600 { return "\(t / 60)m" }
    if t < 86400 { return "\(t / 3600)h" }
    return "\(t / 86400)d"
}
func clock(_ d: Date) -> String {
    let f = DateFormatter(); f.locale = Fr.shared.locale; f.dateStyle = .none; f.timeStyle = .short
    return f.string(from: d)
}
func clock(_ s: String) -> String { parseDate(s).map { clock($0) } ?? "" }
/// "2026-12-11" for a date in the phone's time zone.
func dayKey(_ d: Date) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
}
/// "Fri, Dec 11" / "ven. 11 déc." for a yyyy-MM-dd day.
func dayText(_ iso: String?) -> String {
    guard let iso else { return "" }
    let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = "yyyy-MM-dd"
    guard let d = p.date(from: String(iso.prefix(10))) else { return iso }
    let f = DateFormatter(); f.locale = Fr.shared.locale; f.setLocalizedDateFormatFromTemplate("EEEMMMd")
    return f.string(from: d)
}
/// "Dec 9, 2026, 5:40 PM" in the phone's time zone (or just the date).
func shortDate(_ iso: String?, withTime: Bool = true) -> String {
    guard let d = parseDate(iso) else { return String((iso ?? "").prefix(10)) }
    let f = DateFormatter(); f.locale = Fr.shared.locale; f.dateStyle = .medium; f.timeStyle = withTime ? .short : .none
    return f.string(from: d)
}

// MARK: - safety words (Jay's list, same rules as the website's flaggedWords)

private let wordPattern: NSRegularExpression? = {
    var seen = Set<String>()
    let words = Lists.safetyWords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
        .sorted { $0.count > $1.count }
    let alt = words.map { w in w.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+") }.joined(separator: "|")
    // Whole words only (letters or digits on either side mean it is part of a longer word).
    return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(\(alt))(?![\\p{L}\\p{N}])", options: [.caseInsensitive])
}()

func flaggedWords(_ text: String?) -> [String] {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let re = wordPattern else { return [] }
    let ns = text as NSString
    var found: [String] = []
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        let w = ns.substring(with: m.range(at: 1)).lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if !found.contains(w) { found.append(w) }
    }
    return found
}

/// "Quick check before you send": Edit my message / Send anyway.
extension View {
    func wordCheck(_ hits: Binding<[String]?>, post: Bool, send: @escaping () -> Void) -> some View {
        let what = post ? "post" : "message"
        return alert(L("Quick check before you send"), isPresented: Binding(get: { hits.wrappedValue != nil }, set: { if !$0 { hits.wrappedValue = nil } })) {
            Button(L("Edit my \(what)"), role: .cancel) { hits.wrappedValue = nil }
            Button(L("Send anyway")) { hits.wrappedValue = nil; send() }
        } message: {
            let h = hits.wrappedValue ?? []
            let many = h.count > 1 ? "words" : "a word"
            Text(L("Your \(what) has \(many) that some people find hurtful or too forward: \(h.joined(separator: ", "))") + "\n\n" + L("First impressions count. Want to change it before it goes?"))
        }
    }
}

// MARK: - filters

struct Extras: Codable, Equatable {
    var intent: Set<String> = []
    var verified = false
    var photos = false
    var count: Int { (intent.isEmpty ? 0 : 1) + (verified ? 1 : 0) + (photos ? 1 : 0) }
    static func load() -> Extras {
        guard let s = Prefs.string("filters"), let d = s.data(using: .utf8), let e = try? JSONDecoder().decode(Extras.self, from: d) else { return Extras() }
        return e
    }
    func save() { if let d = try? JSONEncoder().encode(self) { Prefs.set("filters", String(decoding: d, as: UTF8.self)) } }
}

/// The server already applies your profile's preferences; these extras live on this phone.
func fitsFilters(_ p: PublicProfile, _ me: MyProfile?, _ f: Extras = Extras.load()) -> Bool {
    if p.isDemo, let me { // demo profiles skip the server's fit rules, so check them here too
        if let a = p.age, a < me.minAge || a > me.maxAge { return false }
        if !me.shows.isEmpty, let g = p.gender, !me.shows.contains(g) { return false }
        if !me.looking.isEmpty, let c = p.community, let set = Lists.communitySet[c], !set.contains(where: { me.looking.contains($0) }) { return false }
        if let mk = me.maxKm, let d = p.distanceKm, d > mk { return false }
    }
    if !f.intent.isEmpty && !f.intent.contains(p.intent ?? "") { return false }
    if f.verified && !p.isVerified { return false }
    if f.photos && p.pics.count < 2 { return false }
    return true
}

struct FilterSheet: View {
    let close: () -> Void
    @EnvironmentObject var state: AppState
    @State private var look: Set<String> = []
    @State private var show: Set<String> = []
    @State private var amin = ""
    @State private var amax = ""
    @State private var km = ""
    @State private var intent: Set<String> = []
    @State private var verified = false
    @State private var photos = false
    @State private var err: String?
    @State private var busy = false
    @State private var loaded = false

    var body: some View {
        SheetFrame("Filters", confirm: "Show people", confirmEnabled: !busy, onConfirm: save, close: close) {
            Muted("Choose who you see in Discover. You only see people who would like to meet someone like you too.")
            FieldLabel("Show me")
            ChoiceChips(options: Lists.look, selected: look) { look.formSymmetricDifference([$0]) }
            FieldLabel("Genders")
            ChoiceChips(options: Lists.genders, selected: show) { show.formSymmetricDifference([$0]) }
            HStack(spacing: 10) {
                Field(label: "Age from", text: Binding(get: { amin }, set: { amin = $0.filter(\.isNumber) }), keyboard: .numberPad, maxLen: 2)
                Field(label: "to", text: Binding(get: { amax }, set: { amax = $0.filter(\.isNumber) }), keyboard: .numberPad, maxLen: 2)
            }
            if state.me?.locOn == true {
                PickField(label: "Distance", options: Lists.km.map { k in (k.0.map { "\($0)" } ?? "", k.1) }, value: km) { km = $0 ?? "" }
            } else {
                Muted("Distance is off for your account. Turn it on in Privacy centre to filter by distance.")
            }
            FieldLabel("Looking for")
            ChoiceChips(options: Lists.intents, selected: intent) { intent.formSymmetricDifference([$0]) }
            Muted("Leave all empty to see everyone.")
            CheckRow($verified) { Para("Only verified profiles (photo checked by a moderator)") }
            CheckRow($photos) { Para("Only profiles with two or more photos") }
            if let e = err { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
        .onAppear {
            guard !loaded, let me = state.me else { return }
            loaded = true
            let x = Extras.load()
            look = Set(me.looking); show = Set(me.shows); amin = "\(me.minAge)"; amax = "\(me.maxAge)"
            km = me.maxKm.map { "\($0)" } ?? ""; intent = x.intent; verified = x.verified; photos = x.photos
        }
    }

    private func save() {
        guard let me = state.me else { return close() }
        let a1 = Int(amin) ?? 0, a2 = Int(amax) ?? 0
        if look.isEmpty { err = "Choose who you want to meet."; return }
        if show.isEmpty { err = "Choose at least one gender."; return }
        if !(a1 >= 18 && a2 <= 99 && a1 <= a2) { err = "Check your age range (18 to 99)."; return }
        err = nil; busy = true
        Task {
            do {
                var patch: Row = ["looking_for": .list(Array(look)), "show_me": .list(Array(show)), "age_min": .integer(a1), "age_max": .integer(a2)]
                if me.locOn { patch["max_km"] = .int(Int(km)) }
                try await Api.updateSettings(patch)
                Extras(intent: intent, verified: verified, photos: photos).save()
                await state.reloadMe()
                Deck.shared.reset()
                state.toast("Filters saved")
                close()
            } catch { busy = false; err = friendly(error); state.fail(error, "Filters not saved") }
        }
    }
}

struct HowSheet: View {
    let close: () -> Void
    var body: some View {
        SheetFrame("How matching works", confirm: "Got it", cancel: "Close", onConfirm: close, close: close) {
            let steps = [
                "Discover shows people who fit what you want and who would like to meet someone like you. Tap Filters to change who you see.",
                "Like someone with the heart or a swipe right. Not for you? Swipe left. Not sure yet? Swipe up to save them for later.",
                "Tap a name or See full profile for all their photos and details.",
                "Likes you, under Matches, shows people who already like you. Like them back for an instant match.",
                "When you both like each other, it's a match and the chat opens. Nobody can message you without a match.",
            ]
            ForEach(Array(steps.enumerated()), id: \.offset) { k, t in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(k + 1).").font(Fonts.bold()).foregroundColor(Brand.pink)
                    Para(t)
                }
            }
            Muted("Tip: profiles with three or more photos, a bio and a prompt answer get the most likes.")
            LinkButton("Read the full guide") { close(); openLink(Config.siteURL + "#matching") }
        }
    }
}

// MARK: - match pop

struct MatchPopView: View {
    let info: MatchPopInfo
    @EnvironmentObject var state: AppState
    var body: some View {
        let p = info.p
        var openers: [String] = []
        if let q = p.promptQ, !q.isEmpty, let a = p.promptA, !a.isEmpty { openers.append("Your answer to \"\(q)\" made me smile. Tell me more?") }
        openers.append("Hi \(p.displayName)! What does your perfect weekend look like?")
        openers.append("Hey! What are you listening to these days?")
        return SheetFrame("It's a match!", confirm: "Send a message", cancel: "Keep looking", onConfirm: { openChat(nil) }, close: { state.matchPop = nil }) {
            VStack(spacing: 12) {
                Para("You and \(p.displayName) like each other. Say hi while it's fresh.").multilineTextAlignment(.center)
                HStack(spacing: 12) { Avatar(url: state.me?.pics.first, size: 88); Avatar(url: p.pics.first, size: 88) }
                Muted("Tap an opener to start, or write your own.")
                ForEach(openers, id: \.self) { o in Chip(o, full: true) { openChat(o) } }
            }
            .frame(maxWidth: .infinity)
        }
        .environmentObject(state)
    }
    private func openChat(_ draft: String?) {
        state.matchPop = nil
        state.draft = draft
        state.go(.chat(MatchRow(matchId: info.matchId, createdAt: nowIso(), other: info.p)))
    }
}

// MARK: - ⋯ menu: Unmatch, Report, Block

struct KebabButton: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 44, height: 44).background(SwiftUI.Circle().fill(Brand.bg.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("More options: \(name)"))
    }
}

/// Report, block, or end a match. onRemoved runs after a block (or a report with "Also block").
struct MoreMenu: ViewModifier {
    @Binding var person: PublicProfile?
    let matchId: String?
    /// In a chat: whether chat is turned off with this person (v37). Nil elsewhere.
    var chatOff: Binding<Bool>? = nil
    let onRemoved: () -> Void
    @State private var confirm: String?   // "unmatch" or "block"
    @State private var reporting: PublicProfile?
    @State private var target: PublicProfile?
    @State private var offTarget: PublicProfile?
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        let n = person?.displayName ?? target?.displayName ?? ""
        return content
            .confirmationDialog(n, isPresented: Binding(get: { person != nil }, set: { if !$0 { person = nil } }), titleVisibility: .visible) {
                if matchId != nil, let co = chatOff {
                    if co.wrappedValue { Button(L("Turn chat back on")) { if let p = person { chatOn(p, co) } } }
                    else { Button(L("Turn off chat with \(n)")) { offTarget = person } }
                }
                if matchId != nil { Button(L("Unmatch"), role: .destructive) { target = person; confirm = "unmatch" } }
                Button(L("Report \(n)")) { reporting = person }
                Button(L("Block \(n)"), role: .destructive) { target = person; confirm = "block" }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(L("Reports are private: only our moderators see them. Blocking hides you from each other everywhere and ends any match. \(n) is not told."))
            }
            .alert(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
                Button(L(confirm == "unmatch" ? "Unmatch" : "Block \(target?.displayName ?? "")"), role: .destructive) { act() }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(confirm == "unmatch" ? L("The chat closes for both of you and you will not see each other in Discover again.")
                     : L("You will not see each other anywhere on Oh Snapp, and any match or chat ends. \(target?.displayName ?? "") is not told."))
            }
            .alert(L("Turn off chat with \(offTarget?.displayName ?? "")?"), isPresented: Binding(get: { offTarget != nil }, set: { if !$0 { offTarget = nil } })) {
                Button(L("Turn off chat")) { if let p = offTarget, let co = chatOff { chatOffNow(p, co) }; offTarget = nil }
                Button(L("Cancel"), role: .cancel) { offTarget = nil }
            } message: {
                Text(chatOffText(offTarget?.displayName ?? ""))
            }
            .sheet(item: $reporting) { p in ReportSheet(p: p, close: { reporting = nil }) { blocked in reporting = nil; if blocked { onRemoved() } }.environmentObject(state) }
    }
    private func chatOffNow(_ p: PublicProfile, _ co: Binding<Bool>) {
        Task {
            do { try await Api.setChatOff(p.id, off: true); state.toast("Chat is off with \(p.displayName)"); co.wrappedValue = true }
            catch { state.fail(error, "Not saved") }
        }
    }
    private func chatOn(_ p: PublicProfile, _ co: Binding<Bool>) {
        Task {
            do { try await Api.setChatOff(p.id, off: false); state.toast("Chat is on again with \(p.displayName)"); co.wrappedValue = false }
            catch { state.fail(error, "Not saved") }
        }
    }
    private var confirmTitle: String {
        let n = target?.displayName ?? ""
        return confirm == "unmatch" ? L("Unmatch \(n)?") : L("Block \(n)?")
    }
    private func act() {
        guard let p = target, let what = confirm else { return }
        Task {
            do {
                if what == "unmatch", let mid = matchId {
                    try await Api.unmatch(mid); state.toast("Unmatched"); state.home(.matches)
                } else {
                    try await Api.block(p.id); state.toast("\(p.displayName) is blocked"); onRemoved()
                }
            } catch { state.fail(error, "That did not work") }
        }
    }
}

extension View {
    func moreMenu(_ person: Binding<PublicProfile?>, matchId: String? = nil, chatOff: Binding<Bool>? = nil, onRemoved: @escaping () -> Void) -> some View {
        modifier(MoreMenu(person: person, matchId: matchId, chatOff: chatOff, onRemoved: onRemoved))
    }
}

struct ReportSheet: View {
    let p: PublicProfile
    let close: () -> Void
    let done: (Bool) -> Void
    @State private var reason: String?
    @State private var details = ""
    @State private var alsoBlock = true
    @State private var busy = false
    var body: some View {
        let n = p.displayName
        SheetFrame("Report \(n)", confirm: "Send report", confirmEnabled: !busy, onConfirm: send, close: close) {
            Muted("Tell us what happened. Only our moderators see this, and \(n) is not told.")
            ForEach(Lists.reasons.items, id: \.0) { k, v in Chip(v, selected: reason == k, full: true) { reason = k } }
            Field(label: "Anything else we should know?", text: $details, maxLen: 1000, multiline: true, minLines: 2)
            CheckRow($alsoBlock) { Para("Also block \(n)") }
        }
    }
    private func send() {
        guard let r = reason else { AppState.shared.toast("Choose a reason"); return }
        busy = true
        Task {
            do {
                let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
                try await Api.report(p.id, reason: r, details: d.isEmpty ? nil : d)
                if alsoBlock { try await Api.block(p.id) }
                AppState.shared.toast("Thank you. A moderator will take a look.")
                done(alsoBlock)
            } catch { AppState.shared.fail(error, "Report not sent"); busy = false }
        }
    }
}

// MARK: - full-screen photo viewer

struct LightboxStart: Identifiable { let id: Int }

struct Lightbox: View {
    let photos: [String]
    let name: String
    @State var i: Int
    let close: () -> Void
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            TabView(selection: $i) {
                ForEach(Array(photos.enumerated()), id: \.offset) { k, u in
                    RemoteImage(url: u, fit: true).tag(k)
                        .accessibilityLabel(L("\(name), photo \(k + 1) of \(photos.count)"))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(SwiftUI.Circle().fill(Color.black.opacity(0.6)))
            }
            .accessibilityLabel(L("Close")).padding(16)
        }
    }
}

// MARK: - Likes you

/// A grid of people (Likes you, Viewed you).
struct LikesGrid: View {
    let people: [PublicProfile]
    var sub: (PublicProfile) -> String = { x in Lists.communityShort[x.community].map { L($0) } ?? "" }
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(people) { x in
                Button { AppState.shared.go(.profile(x, matchId: nil)) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        RemoteImage(url: x.pics.first).aspectRatio(0.8, contentMode: .fit).clipped()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(x.nameAge).font(Fonts.bold(15)).foregroundColor(Brand.text).lineLimit(1)
                            Text(sub(x)).font(Fonts.small()).foregroundColor(Brand.muted).lineLimit(1)
                            // A note sent with their request: member's own words, never translated.
                            if let n = x.note, !n.isEmpty { Text("“\(n)”").font(Fonts.small()).foregroundColor(Brand.text).lineLimit(3) }
                        }.padding(8)
                    }
                    .background(Brand.card).clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(x.nameAge)
            }
        }
    }
}

/// A short "N people like you" bar at the top of Discover.
struct LikesBar: View {
    let likes: [PublicProfile]
    var body: some View {
        Button { AppState.shared.tab = .matches } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    ForEach(Array(likes.prefix(3).enumerated()), id: \.offset) { k, x in Avatar(url: x.pics.first, size: 36).padding(.leading, CGFloat(k * 22)) }
                }
                Text(L("\(likes.count) \(likes.count == 1 ? "person likes" : "people like") you. Like back for an instant match."))
                    .font(Fonts.bold()).foregroundColor(Brand.text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text(L("See")).font(Fonts.bold()).foregroundColor(Brand.pink)
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 18).fill(Brand.card))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - full profile

struct ProfileScreen: View {
    let preview: PublicProfile
    let matchIdHint: String?
    @EnvironmentObject var state: AppState
    @State private var p: PublicProfile?
    @State private var loaded = false
    @State private var reload = 0
    @State private var lightbox: LightboxStart?
    @State private var more: PublicProfile?
    @State private var busy = false
    @State private var first = true
    @State private var request = false
    @State private var ideaNote = ""

    var body: some View {
        Group {
            if let x = p ?? (loaded ? nil : preview) { content(x) }
            else {
                VStack(alignment: .leading, spacing: 12) {
                    BackButton()
                    Title("This profile is not available")
                    Muted("They may have paused their profile or moved on. Plenty more people are waiting to meet you.")
                    BigButton("Discover people") { state.home(.discover) }
                    Spacer()
                }.padding(16)
            }
        }
        .task(id: reload) {
            do { p = try await Api.profileView(preview.id) } catch { state.fail(error, "Could not open this profile"); if p == nil { p = preview } }
            loaded = true
            // Shows me in their "Viewed you" (the server skips it if I browse privately).
            if first && preview.id != Api.uid {
                first = false
                do { try await Api.recordView(preview.id) } catch { Api.logError("\(error)", "view not recorded") }
            }
        }
    }

    private func status(_ x: PublicProfile, _ matchId: String?) -> String? {
        let n = x.displayName
        if matchId != nil { return "You and \(n) are a match. Say hi!" }
        if x.likesMe == true && x.myChoice != "pass" { return "\(n) likes you. Like \(n) back and it's a match." }
        if x.myChoice == "like" { return "You like \(n). If \(n) likes you back, it's a match." }
        return nil
    }

    @ViewBuilder func content(_ x: PublicProfile) -> some View {
        let n = x.displayName
        let matchId = x.matchId ?? matchIdHint
        let photos = x.pics
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        Button { state.back() } label: { Image(systemName: "chevron.left").font(.system(size: 20, weight: .bold)).foregroundColor(Brand.text).frame(width: 44, height: 44) }
                            .accessibilityLabel(L("Back"))
                        FlowLayout(spacing: 8) {
                            Text(x.nameAge).font(Fonts.headline()).foregroundColor(Brand.text)
                            if x.isVerified { VerifiedTag() }
                            if x.isDemo { DemoTag() }
                        }
                        Spacer()
                        KebabButton(name: n) { more = x }
                    }
                    if let s = status(x, matchId) {
                        Text("♥  " + L(s)).font(Fonts.bold(17)).foregroundColor(Brand.text).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(RoundedRectangle(cornerRadius: 14).fill(matchId != nil || x.likesMe == true ? Brand.pink.opacity(0.22) : Brand.card2))
                    }
                    NoteBox(p: x)
                    StatsLine(p: x)
                    if let mid = matchId { ProfileGiftsRow(p: x, matchId: mid) { more = x } }
                    PhotoGallery(photos: photos, name: n, swipe: true, onTap: { lightbox = LightboxStart(id: $0) })
                        .photoCap().clipShape(RoundedRectangle(cornerRadius: 22)).frame(maxWidth: .infinity)
                    CardBox {
                        FlowLayout(spacing: 8) {
                            if let c = Lists.communityShort[x.community] { Chip(c, selected: true) }
                            if let i = Lists.intents[x.intent] { Chip(i) }
                        }
                        if let sd = x.selfDescribed, !sd.isEmpty { Para(sd, verbatim: true, font: Fonts.bold(17)).textSelection(.enabled) }
                        ActiveBadge(p: x)
                        FitBox(p: x)
                        let dist = x.distanceKm.map { $0 <= 5 ? L("within 5 km") : L("about \($0) km away") }
                        let a = ago(x.lastActive)
                        let active: String? = (a.isEmpty || a == "now" || a.hasSuffix("m") || a.hasSuffix("h")) ? nil : L("Active \(a) ago")
                        Muted([placeOf(x.city, x.province, x.country, x.region), dist, Lists.genders[x.gender].map { L($0) }, active].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        if let tc = x.travelCity, !tc.isEmpty, (x.travelUntil ?? "") >= dayKey(Date()) {
                            Text(L("✈ Passport: visiting \(tc) until \(dayText(x.travelUntil))")).font(Fonts.body()).foregroundColor(Brand.warn)
                        }
                    }
                    if let b = x.bio, !b.isEmpty { CardBox { Text(L("About \(n)")).font(Fonts.title()).foregroundColor(Brand.text); Para(b, verbatim: true) } }
                    if let a = x.promptA, !a.isEmpty {
                        CardBox { Text(L(x.promptQ ?? "")).font(Fonts.title()).foregroundColor(Brand.pink); Para(a, verbatim: true, font: Fonts.body(17)) }
                    }
                    DateIdeasCard(p: x, mine: x.id == Api.uid) { idea in
                        let line = L("Date idea") + ": \(idea)? " + L("I would love to go with you.")
                        if let mid = matchId { state.draft = line; openChat(x, mid) } else { ideaNote = line; request = true }
                    }
                    facts(x)
                    if (x.listeningText ?? "").isEmpty == false || (x.listeningUrl ?? "").isEmpty == false {
                        CardBox {
                            Text(L("♪ Listening now")).font(Fonts.title()).foregroundColor(Brand.text)
                            if let t = x.listeningText, !t.isEmpty { Para(t, verbatim: true) }
                            if let u = x.listeningUrl, isMusicURL(u) { LinkButton("Open the song or playlist") { openLink(u) } }
                        }
                    }
                    if photos.count > 1 {
                        Text(L("All photos (\(photos.count))")).font(Fonts.title()).foregroundColor(Brand.text)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(Array(photos.enumerated()), id: \.offset) { k, u in
                                Button { lightbox = LightboxStart(id: k) } label: {
                                    RemoteImage(url: u).aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain).accessibilityLabel(L("Open photo \(k + 1) of \(photos.count)"))
                            }
                        }
                    }
                    if loaded && !(x.demo ?? false) { VipProfileSection(p: x) }
                    if loaded && matchId == nil && x.myChoice != "like" && x.id != Api.uid {
                        SoftButton("Send a request with a note") { ideaNote = ""; request = true }.frame(maxWidth: .infinity)
                    }
                    LinkButton("Report or block \(n)", color: Brand.muted) { more = x }.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            bottomBar(x, matchId: matchId)
        }
        .fullScreenCover(item: $lightbox) { s in Lightbox(photos: photos, name: n, i: s.id) { lightbox = nil } }
        .moreMenu($more, matchId: matchId) { Deck.shared.done.insert(x.id); state.back() }
        .sheet(isPresented: $request) {
            RequestSheet(p: x, prefill: ideaNote, done: { mid in
                request = false; ideaNote = ""; Deck.shared.done.insert(x.id); reload += 1
                if let m = mid { state.matchPop = MatchPopInfo(p: x, matchId: m) }
            }, close: { request = false })
        }
    }

    @ViewBuilder func facts(_ x: PublicProfile) -> some View {
        let keep: (String?) -> String? = { $0 == "private" ? nil : $0 }
        let langs = (x.languages ?? []).compactMap { Lists.allLangs[$0] }.map { L($0) }
        let f: [String] = (x.ethnicity ?? []).compactMap { Lists.ethnicity[$0] }.map { L($0) } + [
            x.occupation.flatMap { $0.isEmpty ? nil : $0 },
            Lists.education[x.education].map { L($0) },
            x.heightCm.map { "\($0) cm" },
            langs.isEmpty ? nil : langs.joined(separator: ", "),
            Lists.hasKids[keep(x.hasKids)].map { L($0) }, Lists.wantsKids[keep(x.wantsKids)].map { L($0) },
            Lists.drinking[keep(x.drinking)].map { L($0) }, Lists.smoking[keep(x.smoking)].map { L($0) },
        ].compactMap { $0 }
        let ints = (x.interests ?? []).compactMap { Lists.interests[$0] }
        if !f.isEmpty || !ints.isEmpty {
            CardBox {
                Text(L("The basics")).font(Fonts.title()).foregroundColor(Brand.text)
                FlowLayout(spacing: 8) { ForEach(f, id: \.self) { Chip($0, verbatim: true) } }
                if !ints.isEmpty {
                    FieldLabel("Interests")
                    FlowLayout(spacing: 8) { ForEach(ints, id: \.self) { Chip($0) } }
                }
            }
        }
    }

    @ViewBuilder func bottomBar(_ x: PublicProfile, matchId: String?) -> some View {
        let n = x.displayName
        HStack(spacing: 18) {
            if !loaded { Muted("Loading…") }
            else if let mid = matchId {
                BigButton("Message \(n)") { openChat(x, mid) }
            } else if x.myChoice == "like" {
                SoftButton("Keep discovering", full: true) { state.home(.discover) }
            } else {
                RoundAction(icon: "xmark", label: "Pass on \(n)", enabled: !busy) { act(x, "pass") }
                if x.myChoice != "save" { RoundAction(icon: "bookmark.fill", label: "Save \(n) for later", small: true, enabled: !busy) { act(x, "save") } }
                RoundAction(icon: "heart.fill", label: "Like \(n)", primary: true, enabled: !busy) { act(x, "like") }
            }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 10).background(Brand.bg)
    }

    private func openChat(_ x: PublicProfile, _ mid: String) {
        if state.path.count >= 2, case .chat(let m) = state.path[state.path.count - 2], m.matchId == mid { state.back(); return }
        Task {
            let row = (try? await Api.matches())?.first { $0.matchId == mid }
            state.go(.chat(row ?? MatchRow(matchId: mid, createdAt: nowIso(), other: x)))
        }
    }

    private func act(_ x: PublicProfile, _ kind: String) {
        busy = true
        Task {
            do {
                var mid: String?
                var saved = false
                if kind == "like" { (mid, saved) = try await Likes.shared.likeOrSave(x) } else { mid = try await Api.swipe(x.id, kind) }
                Deck.shared.done.insert(x.id)
                if saved { state.back() }
                else if kind == "pass" { state.toast("Passed. You can bring people back from Matches."); state.back() }
                else if kind == "save" { state.toast("Saved. Find them under Matches, in Saved."); state.back() }
                else if let m = mid { reload += 1; state.matchPop = MatchPopInfo(p: x, matchId: m) }
                else { state.toast("Liked. If \(x.displayName) likes you back, it is a match."); state.back() }
            } catch { state.fail(error, "That did not save") }
            busy = false
        }
    }
}

extension View {
    /// A big portrait photo, but never taller than about two thirds of the screen (tablets), so text stays in view.
    func photoCap(_ ratio: CGFloat = 0.8) -> some View {
        let h = min(600, UIScreen.main.bounds.height * 0.64)
        return aspectRatio(ratio, contentMode: .fit).frame(maxHeight: h)
    }
}

/// Round Like / Pass / Save buttons.
struct RoundAction: View {
    let icon: String
    let label: String
    var primary = false
    var small = false
    var enabled = true
    let action: () -> Void
    var body: some View {
        let s: CGFloat = small ? 54 : 68
        Button(action: action) {
            Image(systemName: icon).font(.system(size: s * 0.36, weight: .bold))
                .foregroundColor(!enabled ? Brand.line : primary ? .white : Brand.text)
                .frame(width: s, height: s)
                .background(SwiftUI.Circle().fill(primary ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.card2)))
                .overlay(SwiftUI.Circle().stroke(primary ? .clear : Brand.line, lineWidth: 1))
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(L(label))
    }
}
