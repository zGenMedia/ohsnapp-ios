import SwiftUI
import UIKit

// Chemistry quiz, fit advice, Online now badges, quick yes or no, daily picks (website v29, Android Engage.kt).

/// My quiz answers (nil = not taken yet). Loaded at start, updated when the quiz is saved.
@MainActor
final class Quiz: ObservableObject {
    static let shared = Quiz()
    @Published var mine: [Int]?
    func load() async {
        do { mine = try await Api.myQuiz() } catch { Api.logError("\(error)", "quiz not loaded") }
    }
}

func chemWord(_ c: Int) -> String { c >= 75 ? "Great fit" : c >= 62 ? "Good fit" : "Worth a look" }

/// "Online now" (last 10 minutes), "Active today" (24 hours) or "Active yesterday" (48 hours). Nil if hidden or older.
func activeLabel(_ p: PublicProfile) -> String? {
    guard let d = parseDate(p.lastActive) else { return nil }
    let m = Date().timeIntervalSince(d) / 60
    return m < 10 ? "Online now" : m < 1440 ? "Active today" : m < 2880 ? "Active yesterday" : nil
}
/// "Online now", "Active today" or "Active yesterday". Hidden if they switched it off.
struct ActiveBadge: View {
    let p: PublicProfile
    var body: some View {
        if let d = parseDate(p.lastActive) {
            let m = Date().timeIntervalSince(d) / 60
            if m < 2880 {
                let (label, color): (String, Color) = m < 10 ? ("Online now", Brand.good) : m < 1440 ? ("Active today", Brand.warn) : ("Active yesterday", Brand.muted)
                HStack(spacing: 6) {
                    SwiftUI.Circle().fill(color).frame(width: 10, height: 10)
                    Text(L(label)).font(Fonts.bold()).foregroundColor(color)
                }
            }
        }
    }
}

/// Is this person a good choice for me? Chemistry score first, then up to 3 plain reasons.
struct FitBox: View {
    let p: PublicProfile
    var compact = false
    @EnvironmentObject var state: AppState
    @ObservedObject var quiz = Quiz.shared

    private func reasons(_ me: MyProfile) -> [String] {
        var why: [String] = []
        if let i = p.intent, i == me.intent, let label = Lists.intents[i] { why.append(L("Same goal: \(label.lowercased())")) }
        if let d = p.distanceKm, d <= 25 { why.append(L("Close to you")) }
        else if let c = p.city, let mc = me.city, !c.isEmpty, c.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(mc.trimmingCharacters(in: .whitespaces)) == .orderedSame { why.append(L("In your city")) }
        let shared = (p.interests ?? []).filter { (me.interests ?? []).contains($0) }.count
        if shared > 0 { why.append(L("\(shared) shared interest\(shared > 1 ? "s" : "")")) }
        if p.isVerified { why.append(L("Verified photos")) }
        return Array(why.prefix(3))
    }

    var body: some View {
        if let me = state.me, p.id != me.id {
            let why = reasons(me)
            let c = p.chemistry
            if compact {
                // Over the Discover photo on phones: one short line, so the photo stays in view.
                let line: String? = c.map { L("\($0)% \(chemWord($0))") } ?? (quiz.mine == nil ? L("Take the chemistry quiz ›") : nil)
                if let line {
                    Text(line + (c != nil && !why.isEmpty ? " · " + why[0] : ""))
                        .font(Fonts.bold()).foregroundColor(c == nil ? Brand.pink : .white).lineLimit(1)
                        .onTapGesture { if c == nil { state.go(.quiz) } }
                }
            } else {
                let tint: Color = c == nil ? Brand.line : c! >= 75 ? Brand.good : c! >= 62 ? Brand.warn : Brand.muted
                VStack(alignment: .leading, spacing: 2) {
                    if let c {
                        Text(L("\(c)% \(chemWord(c))")).font(Fonts.bold(17)).foregroundColor(tint)
                    } else if quiz.mine == nil {
                        Text(L("Take the 2-minute chemistry quiz ›")).font(Fonts.bold(17)).foregroundColor(Brand.pink)
                    } else {
                        Text(L("Chemistry score coming")).font(Fonts.bold(17)).foregroundColor(Brand.text)
                    }
                    if c == nil && quiz.mine == nil { Muted("See how well you fit with everyone.") }
                    else if c == nil { Muted("It shows once \(p.displayName) takes the quiz.") }
                    if !why.isEmpty { Text(why.joined(separator: " · ")).font(Fonts.body()).foregroundColor(Brand.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 14).fill(Brand.card2))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint, lineWidth: 1))
                .onTapGesture { if c == nil && quiz.mine == nil { state.go(.quiz) } }
            }
        }
    }
}

/// 20 questions, one per screen. Tap an answer to move on.
struct QuizScreen: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var quiz = Quiz.shared
    @State private var ans: [Int] = []
    @State private var i = -1   // -1 = intro, quiz.count = done
    @State private var saving = false

    var body: some View {
        let total = Lists.quiz.count
        let wait = state.discoverWaits && state.me?.demo != true
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if i < 0 {
                    BackButton()
                    Title("Chemistry quiz")
                    Text(L("20 quick questions, about 2 minutes. We compare your answers with other members to show a chemistry score on every profile.")).font(Fonts.title()).foregroundColor(Brand.text)
                    Muted("Others only ever see the score, never your answers.")
                    BigButton(quiz.mine != nil ? "Take it again" : "Start the quiz") { i = 0 }
                } else if i >= total {
                    Spacer().frame(height: 20)
                    Title("All done!")
                    Text(L(wait ? "You are ready. When matching opens, you will see a chemistry score on every profile and get picks made for you."
                           : "You will now see a chemistry score on profiles, and your daily picks lean toward people you click with.")).font(Fonts.title()).foregroundColor(Brand.text)
                    BigButton(wait ? "Back to Discover" : "See who fits") { state.home(.discover) }
                    if !wait { SoftButton("Play quick yes or no", full: true) { state.path = [.quick] } }
                } else {
                    let item = Lists.quiz[i]
                    HStack {
                        Text(L("Question \(i + 1) of \(total)")).font(Fonts.body()).foregroundColor(Brand.muted)
                        Spacer()
                        LinkButton("‹ Back", color: Brand.muted) { i = i > 0 ? i - 1 : -1 }
                    }
                    ProgressView(value: max(0.03, Double(i) / Double(total))).tint(Brand.pink)
                    Text(L(item.q)).font(Fonts.headline()).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(item.options.enumerated()), id: \.offset) { n, o in
                        let on = ans.indices.contains(i) && ans[i] == n
                        Button {
                            if saving { return }
                            ans[i] = n
                            if i < total - 1 { i += 1 } else { finish() }
                        } label: {
                            Text(L(o)).font(Fonts.bold(17)).foregroundColor(on ? .white : Brand.text).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 18).fill(on ? Brand.pinkFill : Brand.card))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(on ? Brand.pinkFill : Brand.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if saving { Muted("Saving…") }
                }
            }
            .padding(20)
        }
        .onAppear { if ans.isEmpty { ans = quiz.mine ?? Array(repeating: -1, count: Lists.quiz.count) } }
    }

    private func finish() {
        saving = true
        Task {
            do { try await Api.saveQuiz(ans); quiz.mine = ans; Deck.shared.reset(); i = Lists.quiz.count }
            catch { state.fail(error, "Your answers did not save") }
            saving = false
        }
    }
}

/// Quick yes or no: one big photo, two big buttons.
struct QuickScreen: View {
    @EnvironmentObject var state: AppState
    @State private var list: [PublicProfile]?
    @State private var i = 0
    @State private var yes = 0
    @State private var busy = false

    var body: some View {
        let p = list.flatMap { $0.indices.contains(i) ? $0[i] : nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                BackButton()
                Text(L("Quick yes or no")).font(Fonts.title()).foregroundColor(Brand.text)
                Spacer()
                if p != nil { Text(L("\(i + 1) of \(list?.count ?? 0)")).font(Fonts.body()).foregroundColor(Brand.muted) }
            }
            .padding(.vertical, 6)
            if list == nil {
                SkeletonCard().padding(.bottom, 16)
            } else if let p {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { state.go(.profile(p, matchId: nil)) } label: {
                            RemoteImage(url: p.pics.first).photoCap().clipShape(RoundedRectangle(cornerRadius: 22)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain).accessibilityLabel(L("Open \(p.displayName)'s full profile"))
                        HStack(spacing: 8) { Text(p.nameAge).font(Fonts.headline()).foregroundColor(Brand.text); if p.isDemo { DemoTag() } }
                        ActiveBadge(p: p)
                        let place = placeOf(p.city, p.province, p.country)
                        if !place.isEmpty { Muted(place) }
                        FitBox(p: p)
                        LinkButton("See \(p.displayName)'s full profile") { state.go(.profile(p, matchId: nil)) }
                    }
                }
                HStack(spacing: 12) {
                    SoftButton("✕  Pass", enabled: !busy, full: true) { answer(p, "pass") }
                    BigButton("♥  Yes", enabled: !busy) { answer(p, "like") }
                }
                .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Spacer().frame(height: 30)
                        let wait = state.discoverWaits && state.me?.demo != true
                        Title(i > 0 ? "Nice! \(i) answered" : wait ? "Matching opens soon" : "You have seen everyone for now")
                        Text(L(i > 0 ? "You said yes to \(yes). When someone says yes back, it's a match." : wait ? "Take the chemistry quiz now, so you are ready the moment it opens." : "New members join every day. Check back soon."))
                            .font(Fonts.title()).foregroundColor(Brand.text)
                        if i > 0 { BigButton("See my matches") { state.home(.matches) } }
                        SoftButton("Chemistry quiz", full: true) { state.go(.quiz) }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .task {
            if list != nil { return }
            if let s = try? await Api.siteStatus() { state.site = s }
            let ex = Extras.load()
            do { list = try await Api.discover(sameCity: false).filter { fitsFilters($0, state.me, ex) } }
            catch { state.fail(error, "Could not load profiles"); list = [] }
        }
    }

    private func answer(_ p: PublicProfile, _ kind: String) {
        if busy { return }
        busy = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            do {
                var mid: String?
                var saved = false
                if kind == "like" { (mid, saved) = try await Likes.shared.likeOrSave(p) } else { mid = try await Api.swipe(p.id, kind) }
                if kind == "like" && !saved { yes += 1 }
                i += 1
                if let m = mid { state.matchPop = MatchPopInfo(p: p, matchId: m) }
            } catch { state.fail(error, "That did not save") }
            busy = false
        }
    }
}

/// Today's picks: up to 5 people from Discover, best chemistry first, new each day.
struct PicksStrip: View {
    let picks: [PublicProfile]
    @ObservedObject var quiz = Quiz.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 8) {
                Text(L("Today's picks for you")).font(Fonts.title()).foregroundColor(Brand.text)
                if quiz.mine == nil { LinkButton("Better picks: take the quiz") { AppState.shared.go(.quiz) } }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(picks) { p in
                        Button { AppState.shared.go(.profile(p, matchId: nil)) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                RemoteImage(url: p.pics.first).frame(width: 110, height: 137)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.nameAge).font(Fonts.bold(15)).foregroundColor(Brand.text).lineLimit(1)
                                    if let c = p.chemistry { Text(L("\(c)% \(chemWord(c))")).font(Fonts.smallBold()).foregroundColor(Brand.pink).lineLimit(1) }
                                }.padding(6)
                            }
                            .frame(width: 110)
                            .background(Brand.card2).clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain).accessibilityLabel(p.nameAge)
                    }
                }
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 18).fill(Brand.card))
    }
}
