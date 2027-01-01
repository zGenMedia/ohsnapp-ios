import SwiftUI
import UIKit

func placeOf(_ city: String?, _ province: String?, _ country: String?, _ otherRegion: String? = nil) -> String {
    let region: String? = province.flatMap { Lists.provinces[$0] ?? Lists.usStates[$0] }
        ?? country.flatMap { Lists.homeCountries.contains($0) ? nil : [otherRegion.flatMap { $0.isEmpty ? nil : $0 }, L($0)].compactMap { $0 }.joined(separator: ", ") }
    return [city.flatMap { $0.isEmpty ? nil : $0 }, region.map { L($0) }].compactMap { $0 }.joined(separator: ", ")
}

/// Next profiles for the deck: new people first; when there are none, a second look (passed on or saved, seen longest
/// ago first) minus anyone already seen again this round. Never repeats someone still waiting in the deck.
@MainActor
func nextBatch(_ skip: [PublicProfile]) async throws -> [PublicProfile] {
    let ex = Extras.load(), have = Set(skip.map(\.id)), d = Deck.shared, me = AppState.shared.me
    let fresh = try await Api.discover(sameCity: d.sameCity).filter { fitsFilters($0, me, ex) && !have.contains($0.id) }
    if !fresh.isEmpty { return fresh }
    return try await Api.discover(sameCity: d.sameCity, again: true).filter { fitsFilters($0, me, ex) && !have.contains($0.id) && !d.seenAgain.contains($0.id) }
}

struct DiscoverScreen: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var deck = Deck.shared
    @ObservedObject var likesState = Likes.shared
    @ObservedObject var quiz = Quiz.shared
    @State private var waiting: CountryStatus?
    @State private var likes: [PublicProfile] = []
    @State private var filters = false
    @State private var how = false
    @State private var more: PublicProfile?
    @State private var passport = false
    @State private var picks: [PublicProfile] = []

    var body: some View {
        if let me = state.me { content(me) } else { Color.clear }
    }

    @ViewBuilder func content(_ me: MyProfile) -> some View {
        let away = travelActive(me)
        let open = (!state.discoverWaits || me.demo) && waiting == nil
        let f = Extras.load()
        VStack(alignment: .leading, spacing: 0) {
            Title("Discover").padding(.top, 10).padding(.horizontal, 16)
            if open {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(f.count > 0 ? "Filters (\(f.count))" : "Filters", selected: f.count > 0) { filters = true }
                        Chip("How matching works") { how = true }
                        Chip("Quick yes or no") { state.go(.quick) }
                        Chip(quiz.mine == nil ? "Take the chemistry quiz" : "Chemistry quiz", selected: quiz.mine == nil) { state.go(.quiz) }
                        let place = (away ? me.travelCity?.components(separatedBy: ",").first : me.city) ?? "my city"
                        Chip("Only \(place)", selected: deck.sameCity) { deck.sameCity.toggle(); deck.reset() }
                        Chip(away ? "✈ Passport: \(me.travelCity?.components(separatedBy: ",").first ?? "")" : "✈ Passport", selected: away) { passport = true }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                if me.consentSensitiveAt == nil {
                    CardBox {
                        Text(L("Your profile is hidden from Discover")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted("Matching needs your consent to use your community and preferences. Turn it back on whenever you like.")
                        SoftButton("Open Privacy centre") { state.go(.privacy) }
                    }
                }
                if let note = me.photoNotice, !note.isEmpty {
                    CardBox { Text(L("A note from our moderators")).font(Fonts.title()).foregroundColor(Brand.text); Para(note, verbatim: true, color: Brand.muted) }
                }
                if open, let list = deck.list, deck.idx < list.count {
                    cardArea(list, deck.idx)
                } else {
                    if open && !likes.isEmpty { LikesBar(likes: likes) }
                    if open && !picks.isEmpty && deck.idx == 0 { PicksStrip(picks: picks) }
                    deckArea(me)
                }
            }
            .padding(.horizontal, 16)
        }
        .task { await start(me) }
        .task(id: deck.list == nil) { await loadDeck(me) }
        .sheet(isPresented: $filters) { FilterSheet { filters = false }.environmentObject(state) }
        .sheet(isPresented: $how) { HowSheet { how = false } }
        .sheet(isPresented: $passport) { PassportSheet { passport = false }.environmentObject(state) }
        .moreMenu($more) { [p = more] in if deck.list?.indices.contains(deck.idx) == true, deck.list?[deck.idx].id == p?.id { deck.idx += 1 } }
    }

    /// The card and its buttons always fill the screen at full length, like the website. The likes bar and today's
    /// picks sit below them (v55), so they can never squash the photo into a thin strip.
    @ViewBuilder func cardArea(_ list: [PublicProfile], _ idx: Int) -> some View {
        let p = list[idx]
        let limited = likesState.status.map { !$0.isUnlimited } ?? false
        GeometryReader { g in
            let below: CGFloat = 92 + (limited ? 34 : 0)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if p.secondLook == true {
                        Text(L("Second look: you've seen everyone new, so here are people you passed on or saved.")).font(Fonts.body()).foregroundColor(Brand.pink)
                    }
                    SwipeCard(p: p, onSwipe: { act(p, $0) }, onOpen: { state.go(.profile(p, matchId: nil)) }, onMore: { more = p })
                        .id(p.id)
                        .frame(height: max(360, g.size.height - below))
                    HStack {
                        Spacer()
                        RoundAction(icon: "arrow.uturn.backward", label: "Bring back the last person you passed", small: true, enabled: deck.lastPassed != nil) { undo(list, idx) }
                        Spacer()
                        RoundAction(icon: "xmark", label: "Pass on \(p.displayName)") { act(p, "pass") }
                        Spacer()
                        RoundAction(icon: "bookmark.fill", label: "Save \(p.displayName) for later", small: true) { act(p, "save") }
                        Spacer()
                        RoundAction(icon: "heart.fill", label: "Like \(p.displayName)", primary: true) { act(p, "like") }
                        Spacer()
                    }
                    .padding(.vertical, 10)
                    if let s = likesState.status, !s.isUnlimited {
                        let left = s.left ?? 0
                        Text(left > 0 ? L("\(left) \(left == 1 ? "like" : "likes") left today") : L("Out of likes until \(likesState.refill()). Keep swiping: right saves them for later."))
                            .font(Fonts.body()).foregroundColor(left > 0 ? Brand.text : Brand.pink).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.bottom, 8)
                    }
                    // v55 (like the website): the likes bar and today's picks come after the card, so the person is the first thing you see.
                    if !likes.isEmpty { LikesBar(likes: likes) }
                    if !picks.isEmpty && idx == 0 { PicksStrip(picks: picks) }
                }
            }
        }
    }

    @ViewBuilder func deckArea(_ me: MyProfile) -> some View {
        let d = deck.list
        let idx = deck.idx
        if d == nil {
            SkeletonCard().padding(.bottom, 16)
        } else if state.discoverWaits && !me.demo {
            FoundingCard()
        } else if let w = waiting {
            WaitingCard(country: me.homeCountry, cs: w)
        } else if let list = d, idx >= list.count {
            caughtUp
        }
    }

    var caughtUp: some View {
        ScrollView {
            VStack(spacing: 12) {
                let round = !deck.seenAgain.isEmpty
                Spacer().frame(height: 30)
                Text(L(round ? "You've seen everyone for now" : "You're all caught up")).font(Fonts.headline()).foregroundColor(Brand.text).multilineTextAlignment(.center)
                Muted(round ? "New members join every day. Go round again to take another look at the people you passed on."
                      : "New members join every day. Check back soon, change your filters, or invite friends to bring more people in.").multilineTextAlignment(.center)
                BigButton("Go round again") { deck.reset() }
                SoftButton("Filters") { filters = true }
                SoftButton("Invite friends") { state.go(.invite) }
                if let lp = deck.lastPassed {
                    SoftButton("Bring back \(lp.displayName)") {
                        deck.lastPassed = nil
                        Task { do { try await Api.undoPass(lp.id); deck.reset() } catch { state.fail(error, "Could not undo") } }
                    }
                }
            }
        }
    }

    private func start(_ me: MyProfile) async {
        // Back from a full profile: keep my place, minus anyone I just answered there.
        if let l = deck.list, !deck.done.isEmpty {
            deck.list = l.enumerated().filter { $0.offset < deck.idx || !deck.done.contains($0.element.id) }.map(\.element)
            deck.done.removeAll()
        }
        if !Prefs.bool("howto_seen") { Prefs.set("howto_seen", true); how = true }
        do { likes = try await Api.whoLikesMe() } catch { Api.logError("\(error)", "likes not loaded"); likes = [] }
        let ex = Extras.load()
        do { picks = try await Api.dailyPicks().filter { fitsFilters($0, state.me, ex) } } catch { Api.logError("\(error)", "daily picks not loaded"); picks = [] }
    }

    private func loadDeck(_ me: MyProfile) async {
        if deck.list != nil { return }
        deck.idx = 0
        if let s = try? await Api.siteStatus() { state.site = s }
        if state.discoverWaits && !me.demo { deck.list = []; return }
        let c = me.homeCountry
        if !Lists.homeCountries.contains(c) {
            let cs = try? await Api.countryStatus(c)
            if cs?.open != true { waiting = cs ?? CountryStatus(open: false, members: 1, goal: 100); deck.list = []; return }
        }
        await likesState.refresh()
        do { deck.list = try await nextBatch([]) } catch { state.fail(error, "Could not load profiles"); deck.list = [] }
    }

    private func act(_ p: PublicProfile, _ kind: String) {
        // A small buzz so every like, pass or save feels answered right away.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        deck.idx += 1
        if kind == "pass" { deck.lastPassed = p }
        if p.secondLook == true { deck.seenAgain.insert(p.id) }
        Task {
            do {
                var mid: String?
                if kind == "like" { mid = try await likesState.likeOrSave(p).0 } else { mid = try await Api.swipe(p.id, kind) }
                if let m = mid, kind == "like" { state.matchPop = MatchPopInfo(p: p, matchId: m) }
                else if kind == "save" { state.toast("Saved. Find \(p.displayName) in Matches whenever you are ready.") }
                guard let l = deck.list else { return }
                // Endless: near the end, add new people, or a second look when there is nobody new.
                if deck.idx >= l.count - 2 {
                    let extra = try await nextBatch(Array(l.dropFirst(min(deck.idx, l.count))))
                    deck.list = (deck.list ?? l) + extra
                }
            } catch { state.fail(error, "That did not save") }
        }
    }

    private func undo(_ list: [PublicProfile], _ idx: Int) {
        guard let back = deck.lastPassed else { return }
        deck.lastPassed = nil
        Task {
            do { try await Api.undoPass(back.id); deck.list = Array(list.prefix(idx)) + [back] + Array(list.dropFirst(idx)) }
            catch { state.fail(error, "Could not undo") }
        }
    }
}

/// Discover before matching opens. Clear within a glance: the first visit is a short welcome; after that, one plain
/// line saying we are growing and will email them. "Email me" reuses the news opt-in (news_opt_in_at, consent-logged).
struct FoundingCard: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var quiz = Quiz.shared
    @State private var first = !Prefs.bool("discover_welcome_seen")
    @State private var busy = false
    var body: some View {
        let me = state.me
        let onList = me?.newsOptInAt != nil
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if first {
                    let name = (me?.displayName ?? "").isEmpty ? "" : ", \(me?.displayName ?? "")"
                    Text(L("Welcome to Oh Snapp\(name)!")).font(Fonts.headline(26)).foregroundColor(Brand.text)
                    Text(L("You're one of our founding members. Matching opens soon, so there are no profiles to see here yet.")).font(Fonts.title()).foregroundColor(Brand.text)
                } else {
                    Text(L("We're not there yet, but we're growing.")).font(Fonts.headline(26)).foregroundColor(Brand.text)
                }
                Text(L(onList ? "We'll email you when matching is running at full capacity." : "Want a heads-up when matching is running at full capacity?"))
                    .font(Fonts.title()).foregroundColor(Brand.pink)
                if !onList {
                    BigButton(busy ? "Saving…" : "Yes, email me") {
                        if busy { return }
                        busy = true
                        Task {
                            do { try await Api.updateSettings(["news_opt_in_at": .string(nowIso())]); await state.reloadMe(); state.toast("Done. We'll email you.") }
                            catch { state.fail(error, "Not saved") }
                            busy = false
                        }
                    }
                }
                let goal = state.site.goal ?? 0, members = state.site.members ?? 0
                if goal > 0 && members >= 10 { // same as the website: no tiny numbers for the very first members
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Brand.line)
                            Capsule().fill(Brand.gradient).frame(width: g.size.width * min(1, max(0.02, CGFloat(members) / CGFloat(goal))))
                        }
                    }.frame(height: 12)
                    Text(L("\(members) of \(goal) founding members so far")).font(Fonts.bold()).foregroundColor(Brand.text)
                }
                Muted("While we grow: invite friends, add more about you, and say hello in the Lounge.")
                if quiz.mine == nil { BigButton("Take the chemistry quiz") { state.go(.quiz) } }
                SoftButton("Invite friends", full: true) { state.go(.invite) }
                SoftButton("Add more about me", full: true) { state.go(.editProfile) }
                SoftButton("Visit the Lounge", full: true) { state.tab = .lounge }
                if onList { Muted("Change this any time in Me > Privacy centre.") }
            }
            .padding(.top, 6)
        }
        .onAppear { Prefs.set("discover_welcome_seen", true) }
    }
}

struct WaitingCard: View {
    let country: String
    let cs: CountryStatus
    @EnvironmentObject var state: AppState
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                CardBox {
                    Text(L("You are on the list for \(country)")).font(Fonts.headline()).foregroundColor(Brand.text)
                    Muted("Oh Snapp is open in Canada and the United States today. We open each new country when \(cs.goal ?? 100) people there have joined.")
                    Text(L("\(cs.members ?? 0) of \(cs.goal ?? 100) so far in \(country).")).font(Fonts.bold()).foregroundColor(Brand.text)
                    Muted("Invite friends near you to open it sooner. Your profile is saved and ready.")
                }
                BigButton("Invite friends") { state.go(.invite) }
                SoftButton("Visit the Lounge", full: true) { state.tab = .lounge }
            }
        }
    }
}

/// Drag right = like, left = pass, up = save. Tap the name or "See full profile" for everything. On wide screens
/// (iPads, phones on their side) the photo and the details sit side by side, so the photo never hides the name.
struct SwipeCard: View {
    let p: PublicProfile
    let onSwipe: (String) -> Void
    let onOpen: () -> Void
    let onMore: () -> Void
    @State private var drag: CGSize = .zero
    @State private var gone = false

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 600
            ZStack(alignment: .topTrailing) {
                if wide {
                    HStack(spacing: 0) {
                        PhotoGallery(photos: p.pics, name: p.displayName, dotsOnTop: true).frame(width: g.size.width * 0.45)
                        ScrollView { VStack(alignment: .leading, spacing: 6) { CardInfo(p: p, onOpen: onOpen, bioLines: 8) }.padding(20).padding(.top, 44) }
                    }
                } else {
                    PhotoGallery(photos: p.pics, name: p.displayName, dotsOnTop: true, tapZoneHeight: 0.55)
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: Brand.bg.opacity(0.93), location: 1)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 4) { Spacer(); CardInfo(p: p, onOpen: onOpen, bioLines: 2) }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }
                KebabButton(name: p.displayName, action: onMore).padding(10)
                if abs(drag.width) > 60 || drag.height < -80 {
                    let (t, c): (String, Color) = drag.width > 60 ? ("LIKE", Brand.good) : drag.width < -60 ? ("PASS", Brand.muted) : ("SAVE", Brand.warn)
                    Text(L(t)).font(Fonts.headline()).foregroundColor(c)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(c, lineWidth: 3))
                        .frame(maxWidth: .infinity).padding(.top, 24)
                }
            }
            .background(Brand.card)
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .offset(drag)
            .rotationEffect(.degrees(Double(drag.width) / 40 * 0.8))
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in if !gone { drag = v.translation } }
                    .onEnded { v in
                        let x = v.translation.width, y = v.translation.height
                        if x > 120 { fly(CGSize(width: 1600, height: y), "like") }
                        else if x < -120 { fly(CGSize(width: -1600, height: y), "pass") }
                        else if y < -140 { fly(CGSize(width: x, height: -2200), "save") }
                        else { withAnimation(.spring()) { drag = .zero } }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: L("Like \(p.displayName)")) { onSwipe("like") }
            .accessibilityAction(named: L("Pass on \(p.displayName)")) { onSwipe("pass") }
            .accessibilityAction(named: L("Save \(p.displayName) for later")) { onSwipe("save") }
        }
    }

    private func fly(_ to: CGSize, _ kind: String) {
        gone = true
        withAnimation(.easeIn(duration: 0.22)) { drag = to }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { onSwipe(kind) }
    }
}

struct CardInfo: View {
    let p: PublicProfile
    let onOpen: () -> Void
    let bioLines: Int
    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text(p.nameAge).font(Fonts.headline()).foregroundColor(Brand.text).multilineTextAlignment(.leading)
                if p.isDemo { DemoTag() }
                if p.isVerified { VerifiedTag() }
            }
        }
        .buttonStyle(.plain).accessibilityLabel(L("Open \(p.displayName)'s full profile"))
        ActiveBadge(p: p)
        let dist = p.distanceKm.map { $0 <= 5 ? " · " + L("within 5 km") : " · " + L("about \($0) km away") } ?? ""
        let place = placeOf(p.city, p.province, p.country) + dist
        if !place.isEmpty { Text(place).font(Fonts.body()).foregroundColor(Brand.text) }
        Text([Lists.communityShort[p.community].map { L($0) }, p.selfDescribed.flatMap { $0.isEmpty ? nil : $0 }, Lists.intents[p.intent].map { L($0) }]
            .compactMap { $0 }.joined(separator: " · ")).font(Fonts.body()).foregroundColor(Brand.muted)
        FitBox(p: p, compact: bioLines <= 2)
        if let b = p.bio, !b.isEmpty { Text(b).font(Fonts.body()).foregroundColor(Brand.text).lineLimit(bioLines) }
        if bioLines > 2, let a = p.promptA, !a.isEmpty {
            Text(L(p.promptQ ?? "")).font(Fonts.bold(15)).foregroundColor(Brand.pink)
            Text(a).font(Fonts.body()).foregroundColor(Brand.text).lineLimit(3)
        }
        let n = p.pics.count
        Button(action: onOpen) {
            Text(L("See \(p.displayName)'s full profile") + (n > 1 ? " · " + L("\(n) photos") : ""))
                .font(Fonts.bold()).foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(Brand.pink.opacity(0.33))).overlay(Capsule().stroke(Brand.pink, lineWidth: 1))
        }
        .buttonStyle(.plain).padding(.top, 6)
    }
}
