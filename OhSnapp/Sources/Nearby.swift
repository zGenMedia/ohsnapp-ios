import SwiftUI

// Nearby board (website v44, Jay Dec 17 2026): a Pinterest-style wall of people in an area, with a change-area picker.
// Same who-sees-whom rules as Discover (board_near() in supabase/033). The area lives on this phone only: changing it
// tells nobody and changes nothing on the profile (Passport is the one that says "visiting"). Distances shown are
// always from my own place, never from the area picked.

/// Same suggestions as the website (DATE_IDEAS in app.js); French comes from fr.json.
let DATE_IDEAS = ["Coffee and a walk", "Brunch", "Jerk chicken spot", "Art gallery", "Live music", "Comedy show", "Cooking class", "Rooftop drinks",
                  "Board game café", "Picnic in the park", "Bookstore browse", "Karaoke", "Night market", "Museum day", "Dancing"]
private let BOARD_KM = [10, 25, 50, 100, 250, 0]
private let SHAPES: [CGFloat] = [0.68, 0.8, 0.68, 1, 0.8, 0.68, 0.8, 1] // pin heights vary like a real board; faces stay in view

/// c = the city looked at (any place in the Canada + US list), or nil for my area. Saved on this phone only.
struct BoardArea: Equatable { var c: City?; var km: Int }
func boardArea() -> BoardArea {
    let km = Prefs.d.object(forKey: "board_km") as? Int ?? 50
    if let s = Prefs.d.string(forKey: "board_place") {
        let p = s.components(separatedBy: "|")
        if p.count == 4, let lat = Double(p[2]), let lng = Double(p[3]) { return BoardArea(c: City(name: p[0], region: p[1], lat: lat, lng: lng), km: km) }
    }
    let k = Prefs.d.object(forKey: "board_city") as? Int // older app versions saved a list number
    return BoardArea(c: (k != nil && k! >= 0 && k! < ALL_CITIES.count) ? ALL_CITIES[k!] : nil, km: km)
}
func saveBoardArea(_ a: BoardArea) {
    Prefs.set("board_place", a.c.map { "\($0.name)|\($0.region)|\($0.lat)|\($0.lng)" }); Prefs.set("board_city", nil); Prefs.set("board_km", a.km)
}

struct NearbyScreen: View {
    @EnvironmentObject var state: AppState
    @State private var area = boardArea()
    @State private var items: [PublicProfile] = []
    @State private var offset = 0
    @State private var done = false
    @State private var busy = false
    @State private var picking = false
    @State private var passport = false
    @State private var liked = Set<String>()
    // Order (034): online now, active today, active yesterday, then the rest. Worked out once when the board opens;
    // it only changes when the member taps Refresh (Jay: no auto-updating).
    @State private var gen = 0
    @State private var at = ISO8601DateFormatter().string(from: Date())

    private var city: City? { area.c }
    private var label: String {
        if let c = city { return cityLabel(c) }
        if let me = state.me, travelActive(me), let t = me.travelCity { return t }
        return state.me?.city ?? L("my area")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Title("People nearby")
                HStack(spacing: 8) {
                    Chip("📍 \(label) · \(area.km > 0 ? "\(area.km) km" : L("anywhere"))", selected: true, verbatim: true) { picking = true }
                    Chip("Refresh") { gen += 1 }
                    Chip("Swipe one by one") { state.tab = .discover }
                }
                Muted("Everyone near you at a glance. Tap a photo to see the whole profile, or the heart to like.")
                if state.discoverWaits && !(state.me?.demo ?? false) {
                    FoundingCard()
                } else {
                    let cols = columns()
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(0..<2, id: \.self) { c in
                            LazyVStack(spacing: 10) {
                                ForEach(cols[c], id: \.1.id) { k, p in
                                    pin(p, ratio: SHAPES[k % SHAPES.count], k: k)
                                        .onAppear { if k >= items.count - 6 { Task { await more() } } }
                                }
                            }
                        }
                    }
                    VStack(spacing: 10) {
                        if busy { Muted("Loading…") }
                        else if done && items.isEmpty {
                            Title("Nobody here yet"); Muted("Try a wider distance or another city. New people join every day.")
                            BigButton("Change area") { picking = true }
                        } else if done {
                            Muted("That's everyone in this area for now.")
                            SoftButton("Look in a wider area") { picking = true }
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 18)
                }
            }
            .padding(16)
        }
        .task(id: BoardLoad(area: area, gen: gen)) { items = []; offset = 0; done = false; at = ISO8601DateFormatter().string(from: Date()); await more() }
        .sheet(isPresented: $picking) {
            AreaSheet(area: area, close: { picking = false }, usePassport: { picking = false; passport = true }) { a in
                saveBoardArea(a); area = a; picking = false
            }
        }
        .sheet(isPresented: $passport) { PassportSheet { passport = false } }
    }

    /// Two columns, each pin going to the shorter one, like a Pinterest board.
    private func columns() -> [[(Int, PublicProfile)]] {
        var cols: [[(Int, PublicProfile)]] = [[], []]
        var h: [CGFloat] = [0, 0]
        for (k, p) in items.enumerated() {
            let c = h[0] <= h[1] ? 0 : 1
            cols[c].append((k, p)); h[c] += 1 / SHAPES[k % SHAPES.count] + 0.45
        }
        return cols
    }

    private func more() async {
        if busy || done || (state.discoverWaits && !(state.me?.demo ?? false)) { return }
        busy = true
        defer { busy = false }
        do {
            let c = city
            let raw = try await Api.board(lat: c?.lat, lng: c?.lng, city: c?.name, km: area.km, offset: offset, at: at)
            offset += raw.count; if raw.count < 24 { done = true }
            let ex = Extras.load()
            let have = Set(items.map(\.id))
            items += raw.filter { p in var q = p; q.distanceKm = nil; return fitsFilters(q, state.me, ex) && !have.contains(p.id) }
        } catch { done = true; state.fail(error, "Could not load people nearby") }
    }

    @ViewBuilder private func pin(_ p: PublicProfile, ratio: CGFloat, k: Int) -> some View {
        let on = p.myChoice == "like" || liked.contains(p.id)
        VStack(alignment: .leading, spacing: 0) {
            Button { state.go(.profile(p, matchId: nil)) } label: {
                ZStack(alignment: .bottomLeading) {
                    PinPhotos(urls: Array(p.pics.prefix(6)), ratio: ratio, k: k)
                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                    if let a = activeLabel(p) {
                        Text(L(a)).font(Fonts.smallBold(12)).foregroundColor(a == "Online now" ? Brand.good : .white)
                            .padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.62)))
                            .padding(.leading, 10).padding(.top, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: p.nameAge + (p.isVerified ? " ✓" : "")).font(Fonts.title(15)).foregroundColor(.white).lineLimit(1)
                        let dist = p.distanceKm.map { $0 <= 5 ? L("within 5 km") : L("about \($0) km away") }
                        Text(verbatim: [p.city, dist].compactMap { $0 }.joined(separator: " · ")).font(Fonts.small(13)).foregroundColor(Color(hex: 0xF1E6E3)).lineLimit(1)
                    }.padding(10)
                }
            }
            .buttonStyle(.plain).accessibilityLabel(L("Open profile") + ": " + p.displayName)
            .overlay(alignment: .topTrailing) {
                Button { like(p) } label: {
                    Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                        .frame(width: 44, height: 44).background(Circle().fill(on ? Brand.pinkFill : Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain).padding(6).accessibilityLabel((on ? L("Liked") : L("Like")) + ": " + p.displayName)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let s = Lists.communityShort[p.community] { Text(L(s)).font(Fonts.smallBold(13)).foregroundColor(Brand.pink) }
                if let idea = p.dateIdeas?.first {
                    Text(L("Date idea")).font(Fonts.small(12)).foregroundColor(Brand.muted)
                    Text(verbatim: idea).font(Fonts.bold(14)).foregroundColor(Brand.text)
                } else if let a = p.promptA, !a.isEmpty {
                    Text(L(p.promptQ ?? "")).font(Fonts.small(12)).foregroundColor(Brand.muted)
                    Text(verbatim: a).font(Fonts.bold(14)).foregroundColor(Brand.text).lineLimit(3)
                }
            }.padding(10)
        }
        .background(Brand.card).clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line, lineWidth: 1))
    }

    private func like(_ p: PublicProfile) {
        if p.myChoice == "like" || liked.contains(p.id) { return }
        Task {
            do {
                let (mid, saved) = try await Likes.shared.likeOrSave(p)
                if !saved { liked.insert(p.id) }
                if let m = mid { state.matchPop = MatchPopInfo(p: p, matchId: m) }
                else if !saved { state.toast("Liked. If \(p.displayName) likes you back, it is a match.") }
            } catch { state.fail(error, "That did not save") }
        }
    }
}

private struct BoardLoad: Equatable { let area: BoardArea; let gen: Int }

/// Jay (Dec 17): each card slides to the person's next photo on its own and loops. Cards take turns (staggered),
/// only cards on screen run (the task stops when a card scrolls away), the list never scrolls by itself, and it
/// stays still when Reduce Motion is on.
private struct PinPhotos: View {
    let urls: [String]
    let ratio: CGFloat
    let k: Int
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                    if i == shown { RemoteImage(url: u).transition(.opacity) }
                }
                if urls.isEmpty { RemoteImage(url: nil) }
            }
            .aspectRatio(ratio, contentMode: .fit).clipped()
            if urls.count > 1 {
                HStack(spacing: 4) {
                    ForEach(urls.indices, id: \.self) { n in
                        RoundedRectangle(cornerRadius: 2).fill(n == shown ? Color.white : Color.white.opacity(0.38)).frame(height: 3)
                    }
                }.padding(.horizontal, 10).padding(.top, 4)
            }
        }
        .task(id: urls) {
            guard urls.count > 1, !still else { return }
            try? await Task.sleep(nanoseconds: UInt64(1_300_000_000 * (k % 3 + 1)))
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_900_000_000)
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 0.7)) { shown = (shown + 1) % urls.count }
            }
        }
    }
}

private struct AreaSheet: View {
    @State var k: City?
    @State var km: Int
    let close: () -> Void
    let usePassport: () -> Void
    let save: (BoardArea) -> Void
    @EnvironmentObject var state: AppState
    init(area: BoardArea, close: @escaping () -> Void, usePassport: @escaping () -> Void, save: @escaping (BoardArea) -> Void) {
        _k = State(initialValue: area.c); _km = State(initialValue: area.km); self.close = close; self.usePassport = usePassport; self.save = save
    }
    var body: some View {
        SheetFrame("Change area", confirm: "Show people there", onConfirm: { save(BoardArea(c: k, km: km)) }, close: close) {
            Muted("Look around any city. Only you see this: your profile does not change and nobody is told. Going there? Use Passport so locals know you are visiting.")
            Chip("My area", selected: k == nil) { k = nil }
            PlaceSearch(label: "Area", picked: k) { k = $0 }
            PickField(label: "Within", options: BOARD_KM.map { ("\($0)", $0 > 0 ? "\($0) km" : L("Anywhere")) }, value: "\(km)", verbatimOptions: true) { v in if let n = Int(v ?? "") { km = n } }
            LinkButton((state.me.map(travelActive) ?? false) ? "Change or turn off Passport" : "Use Passport instead") { usePassport() }
        }
    }
}

/// Date ideas on a full profile: tap one to suggest it (with a request, or in the chat when you already match).
struct DateIdeasCard: View {
    let p: PublicProfile
    let mine: Bool
    let pick: (String) -> Void
    var body: some View {
        let ideas = (p.dateIdeas ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !ideas.isEmpty {
            CardBox {
                Text(L("Date ideas")).font(Fonts.title()).foregroundColor(Brand.text)
                if !mine { Muted("Tap one to suggest it.") }
                FlowLayout(spacing: 8) {
                    ForEach(ideas, id: \.self) { idea in Chip(idea, verbatim: true) { if !mine { pick(idea) } } } // member's own words
                }
            }
        }
    }
}
