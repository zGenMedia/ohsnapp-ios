import SwiftUI
import Supabase

// Passport (travel), meet-ups by area, and the gentle close-account flow (same as the website and Android).

let ALL_CITIES: [City] = (Lists.cities + Lists.usCities).sorted { fold($0.name) < fold($1.name) }
func cityLabel(_ c: City) -> String { "\(c.name), \(c.region)" }

/// Lower case without accents, so "montreal" finds "Montréal".
func fold(_ t: String) -> String {
    t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
}

func todayKey(plus days: Int = 0) -> String {
    dayKey(Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date())
}

func travelActive(_ p: MyProfile?) -> Bool {
    guard let p, let c = p.travelCity, !c.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
    return String((p.travelUntil ?? "").prefix(10)) >= todayKey()
}

/// The city that matches your Passport city, or else your home city (nil if none matches).
func homeCityIdx(_ me: MyProfile?) -> Int? {
    guard let me else { return nil }
    if travelActive(me), let k = ALL_CITIES.firstIndex(where: { cityLabel($0) == me.travelCity }) { return k }
    let city = (me.city ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    if let k = ALL_CITIES.firstIndex(where: { $0.name.lowercased() == city && $0.region == me.province }) { return k }
    return ALL_CITIES.firstIndex { $0.name.lowercased() == city }
}

/// A search box over the city list: the first match is picked as you type, or tap another one.
struct CitySearch: View {
    let label: String
    let picked: Int?
    let onPick: (Int?) -> Void
    @State private var q = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(label)
            Field(label: "Find a city", text: Binding(get: { q }, set: { v in
                q = v
                let f = fold(v)
                if !f.isEmpty, let k = ALL_CITIES.firstIndex(where: { fold(cityLabel($0)).contains(f) }) { onPick(k) }
            }), hint: "Type a city, for example Montréal")
            let f = fold(q)
            let hits = f.isEmpty ? [] : Array(ALL_CITIES.enumerated().filter { fold(cityLabel($0.element)).contains(f) }.prefix(8))
            if !hits.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(hits, id: \.offset) { k, c in Chip(cityLabel(c), selected: k == picked, verbatim: true) { onPick(k) } }
                }
            } else if !f.isEmpty {
                Muted("No city by that name yet. Try a nearby bigger city.")
            }
            if let k = picked, k < ALL_CITIES.count {
                Text(L("Chosen: \(cityLabel(ALL_CITIES[k]))")).font(Fonts.bold()).foregroundColor(Brand.pink)
            }
        }
    }
}

// MARK: - Passport

struct PassportSheet: View {
    let close: () -> Void
    @EnvironmentObject var state: AppState
    @State private var city: Int?
    @State private var until = todayKey(plus: 7)
    @State private var err: String?
    @State private var busy = false
    @State private var started = false

    var body: some View {
        let me = state.me
        let on = travelActive(me)
        SheetFrame("✈ Passport", confirm: on ? "Update my trip" : "Turn on Passport", confirmEnabled: !busy, onConfirm: confirm, close: close) {
            Muted("Going somewhere? Pick the city and the last day of your trip. Discover and Meet-ups then show people there, and your profile says you are visiting, so locals know. It switches off by itself after your trip.")
            CitySearch(label: "City you are visiting", picked: city) { city = $0 }
            PickField(label: "Last day of your trip", options: (0...30).map { let d = todayKey(plus: $0); return (d, dayText(d)) },
                      value: until, verbatimOptions: true) { if let v = $0 { until = v } }
            Muted("Up to 30 days from today.")
            if let e = err { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
            if on {
                SoftButton("I am back home: turn it off", enabled: !busy, full: true) {
                    save(["travel_city": .null, "travel_lat": .null, "travel_lng": .null, "travel_until": .null], "Welcome home. Passport is off.")
                }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            if on, let me {
                city = ALL_CITIES.firstIndex { cityLabel($0) == me.travelCity }
                until = String((me.travelUntil ?? todayKey(plus: 7)).prefix(10))
            }
        }
    }

    private func confirm() {
        guard let k = city, k < ALL_CITIES.count else { err = "Choose the city you are visiting."; return }
        let c = ALL_CITIES[k]
        save(["travel_city": .string(cityLabel(c)), "travel_lat": .double(c.lat), "travel_lng": .double(c.lng), "travel_until": .string(until)],
             "Passport is on. Have a great trip!")
    }

    private func save(_ patch: Row, _ msg: String) {
        busy = true
        Task {
            do { try await Api.updateSettings(patch); await state.reloadMe(); Deck.shared.reset(); state.toast(msg); close() }
            catch { busy = false; err = friendly(error); state.fail(error, "Passport not saved") }
        }
    }
}

/// Me screen card.
struct PassportCard: View {
    @EnvironmentObject var state: AppState
    @State private var open = false
    var body: some View {
        let p = state.me
        CardBox {
            Text(L("✈ Passport")).font(Fonts.title()).foregroundColor(Brand.text)
            if travelActive(p), let p {
                Muted("Your Passport is set to \(p.travelCity ?? "") until \(dayText(p.travelUntil)). Discover and Meet-ups show people there.")
            } else {
                Muted("Travelling soon? Use Passport to meet people and find meet-ups in another city before you land, for up to 30 days.")
            }
            SoftButton(travelActive(p) ? "Change or turn off" : "Turn on Passport") { open = true }
        }
        .sheet(isPresented: $open) { PassportSheet { open = false }.environmentObject(state) }
    }
}

// MARK: - Meet-ups

/// The area picked in Meet-ups (kept while the app is open). k = -1 means "not set yet".
final class MeetArea: ObservableObject {
    static let shared = MeetArea()
    @Published var k: Int? = -1
    @Published var km = 50
}

struct MeetupsPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var area = MeetArea.shared
    @State private var rows: [Meetup]?
    @State private var reload = 0
    @State private var plan = false
    @State private var cancel: Meetup?
    @State private var more: PublicProfile?

    private var city: City? { if let k = area.k, k >= 0, k < ALL_CITIES.count { return ALL_CITIES[k] }; return nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Muted("Group meet-ups planned by members: brunch, gallery nights, game nights, a walk by the water. Always in public places.")
            CardBox {
                PickField(label: "Area", options: [("", L("Everywhere"))] + ALL_CITIES.enumerated().map { ("\($0.offset)", cityLabel($0.element)) },
                          value: area.k.map { "\($0)" } ?? "", verbatimOptions: true) { area.k = $0.flatMap { Int($0) } }
                PickField(label: "Within", options: [10, 25, 50, 100, 250].map { ("\($0)", "\($0) km") }, value: "\(area.km)", verbatimOptions: true) {
                    area.km = $0.flatMap { Int($0) } ?? 50
                }
                if travelActive(state.me) { Muted("✈ Your Passport is set to \(state.me?.travelCity ?? ""), so meet-ups there show first.") }
            }
            HStack {
                Text(L("Coming up")).font(Fonts.title()).foregroundColor(Brand.text)
                Spacer()
                SoftButton("Plan a meet-up") { plan = true }
            }
            if let r = rows {
                if r.isEmpty {
                    CardBox {
                        Text(L(city != nil ? "No meet-ups in this area yet" : "No meet-ups yet")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted(city != nil ? "Be the first: plan a brunch or a gallery night and invite the community. Or try a wider distance."
                              : "Be the first: plan a brunch or a gallery night and invite the community.")
                    }
                } else {
                    ForEach(r) { m in
                        MeetupCard(m: m, showKm: city != nil, onGo: { on in go(m, on) }, onCancel: { cancel = m }, onMore: {
                            more = PublicProfile.stub(id: m.host?.id, name: m.host?.displayName, community: m.host?.community, photo: m.host?.photo, demo: m.host?.demo)
                        })
                    }
                }
            } else {
                SkeletonRows(n: 2)
            }
        }
        .task(id: "\(area.k ?? -2)-\(area.km)-\(reload)") {
            if area.k == -1 { area.k = homeCityIdx(state.me); return }
            rows = nil
            do { rows = try await Api.meetups(lat: city?.lat, lng: city?.lng, km: area.km) }
            catch { state.fail(error, "Could not load meet-ups"); rows = [] }
        }
        .sheet(isPresented: $plan) { MeetupSheet(close: { plan = false }) { reload += 1 }.environmentObject(state) }
        .alert(L("Cancel this meet-up?"), isPresented: Binding(get: { cancel != nil }, set: { if !$0 { cancel = nil } })) {
            Button(L(cancel?.mine == true ? "Cancel meet-up" : "Remove"), role: .destructive) {
                let m = cancel; cancel = nil
                Task {
                    guard let m else { return }
                    do { try await Api.deleteMeetup(m.id); state.toast("Meet-up cancelled"); reload += 1 } catch { state.fail(error, "That did not work") }
                }
            }
            Button(L("Keep it"), role: .cancel) { cancel = nil }
        } message: { Text(L("It disappears for everyone, including people who said they are going.")) }
        .moreMenu($more) { reload += 1 }
    }

    private func go(_ m: Meetup, _ on: Bool) {
        Task {
            do { try await Api.goMeetup(m.id, on: on); state.toast(on ? "You're going. Have fun!" : "Okay, you are off the list"); reload += 1 }
            catch { state.fail(error, "Not saved") }
        }
    }
}

struct MeetupCard: View {
    let m: Meetup
    let showKm: Bool
    let onGo: (Bool) -> Void
    let onCancel: () -> Void
    let onMore: () -> Void
    @EnvironmentObject var state: AppState

    private func fmt(_ d: Date?, _ template: String) -> String {
        guard let d else { return "" }
        let f = DateFormatter(); f.locale = Fr.shared.locale; f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    var body: some View {
        let t = parseDate(m.startsAt)
        let mine = m.mine == true
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text(fmt(t, "EEE").uppercased()).font(Fonts.smallBold(12))
                Text(t.map { "\(Calendar.current.component(.day, from: $0))" } ?? "").font(Fonts.headline(24))
                Text(fmt(t, "MMM").uppercased()).font(Fonts.smallBold(12))
            }
            .foregroundColor(.white).frame(width: 62).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 16).fill(Brand.gradient))
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 6) {
                Text(m.title ?? "").font(Fonts.title()).foregroundColor(Brand.text)
                let km: String? = showKm ? m.km.map { $0 <= 5 ? L("within 5 km") : L("about \($0) km away") } : nil
                Text([t.map { clock($0) }, m.place, m.city, km].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Fonts.body()).foregroundColor(Brand.muted)
                if let d = m.details, !d.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(d).font(Fonts.body()).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if mine {
                        Text(L("You are hosting")).font(Fonts.small()).foregroundColor(Brand.muted)
                    } else if let h = m.host {
                        Button {
                            state.go(.profile(PublicProfile.stub(id: h.id, name: h.displayName, community: h.community, photo: h.photo, demo: h.demo), matchId: nil))
                        } label: {
                            HStack(spacing: 6) {
                                Avatar(url: h.photo, size: 24)
                                Text(L("Hosted by \(h.displayName ?? "")")).font(Fonts.smallBold()).foregroundColor(Brand.text)
                            }
                        }.buttonStyle(.plain)
                    }
                    Text("· " + L("\(m.going ?? 0) going")).font(Fonts.small()).foregroundColor(Brand.muted)
                }
                HStack(spacing: 8) {
                    if !mine {
                        if m.iGo == true { SoftButton("You're going ✓") { onGo(false) } }
                        else { BigButton("I'm going") { onGo(true) } }
                    }
                    if mine || state.me?.admin == true { LinkButton(mine ? "Cancel meet-up" : "Remove", color: Brand.muted, action: onCancel) }
                    if !mine { KebabButton(name: m.host?.displayName ?? "", action: onMore) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(Brand.card))
    }
}

struct MeetupSheet: View {
    let close: () -> Void
    let after: () -> Void
    @EnvironmentObject var state: AppState
    @State private var title = ""
    @State private var place = ""
    @State private var city: Int? = nil
    @State private var day = todayKey(plus: 3)
    @State private var time = "19:00"
    @State private var details = ""
    @State private var err: String?
    @State private var busy = false
    @State private var check: [String]?
    @State private var started = false

    private static let times: [(String, String)] = (14...47).map { i in
        let k = String(format: "%02d:%02d", i / 2, (i % 2) * 30)
        var c = DateComponents(); c.hour = i / 2; c.minute = (i % 2) * 30
        let d = Calendar.current.date(from: c) ?? Date()
        return (k, clock(d))
    }

    var body: some View {
        SheetFrame("Plan a meet-up", confirm: "Post meet-up", confirmEnabled: !busy, onConfirm: confirm, close: close) {
            Muted("Group meet-ups in public places only: a café, a restaurant, a gallery, a park. Members in the area will see it in the Lounge.")
            Field(label: "What is it?", text: $title, hint: "For example: Sunday brunch for redheads and friends", maxLen: 80)
            Field(label: "Where (a public place)", text: $place, hint: "For example: Lady Marmalade, Queen St E", maxLen: 120)
            CitySearch(label: "City", picked: city) { city = $0 }
            PickField(label: "Day", options: (0...89).map { let d = todayKey(plus: $0); return (d, dayText(d)) }, value: day, verbatimOptions: true) { if let v = $0 { day = v } }
            PickField(label: "Time", options: MeetupSheet.times, value: time, verbatimOptions: true) { if let v = $0 { time = v } }
            Field(label: "Details (optional)", text: $details, hint: "Who it is for, how to find the group, anything to bring", maxLen: 600, multiline: true, minLines: 2)
            Muted("Safety: meet in a busy public place, tell a friend where you are going, and keep money out of it. Never share a home address.")
            if let e = err { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
        .wordCheck($check, post: true) { post() }
        .onAppear {
            guard !started else { return }
            started = true
            let k = MeetArea.shared.k
            city = (k != nil && k! >= 0) ? k : homeCityIdx(state.me)
        }
    }

    private var startDate: Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: "\(day) \(time)")
    }

    private func confirm() {
        if title.trimmingCharacters(in: .whitespaces).count < 3 { err = "Give your meet-up a short name."; return }
        if place.trimmingCharacters(in: .whitespaces).count < 2 { err = "Add the public place where you will meet."; return }
        if city == nil { err = "Choose the city."; return }
        if let s = startDate, s < Date() { err = "Pick a date and time in the future."; return }
        err = nil
        let hits = flaggedWords("\(title)\n\(details)")
        if hits.isEmpty { post() } else { check = hits }
    }

    private func post() {
        guard let k = city, k < ALL_CITIES.count, let s = startDate else { return }
        let c = ALL_CITIES[k]
        let iso = ISO8601DateFormatter().string(from: s)
        let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        Task {
            do {
                try await Api.addMeetup(title: title.trimmingCharacters(in: .whitespaces), details: d.isEmpty ? nil : d,
                                        place: place.trimmingCharacters(in: .whitespaces), city: c, startsAt: iso)
                state.toast("Meet-up posted"); close(); after()
            } catch { busy = false; err = friendly(error); state.fail(error, "Meet-up not posted") }
        }
    }
}

// MARK: - Closing an account

/// Made for someone who may be annoyed: one optional tap for why, no typing to confirm, tap again to finish.
struct CloseAccountCard: View {
    @EnvironmentObject var state: AppState
    @State private var open = false
    @State private var why: String?
    @State private var more = ""
    @State private var sure = false
    @State private var busy = false

    var body: some View {
        CardBox {
            Button { open.toggle() } label: {
                HStack {
                    Text(L("Close my account")).font(Fonts.title()).foregroundColor(Brand.text)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundColor(Brand.muted)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(L(open ? "Open" : "Closed"))
            if open, let p = state.me {
                Para("Sorry to see you go. Closing removes your profile, photos, matches, messages and posts right away.")
                Text(L("Mind telling us why?")).font(Fonts.bold()).foregroundColor(Brand.text)
                Muted("One tap, completely optional. We read every answer to make Oh Snapp better, and your name is not kept with it.")
                FlowLayout(spacing: 8) {
                    ForEach(Lists.exitReasons.items, id: \.0) { k, v in Chip(v, selected: why == k) { why = why == k ? nil : k } }
                }
                Field(label: "Anything we could do better? (optional)", text: $more, maxLen: 1000, multiline: true, minLines: 2)
                if !p.priv {
                    LinkButton("Just need a break? Make my profile private instead and keep your matches.") {
                        Task {
                            do { try await Api.updateSettings(["is_private": .bool(true)]); await state.reloadMe(); state.toast("Your profile is now private") }
                            catch { state.fail(error, "Not saved") }
                        }
                    }
                }
                BigButton(busy ? "Closing…" : sure ? "Tap again to close it for good" : "Close my account", enabled: !busy) {
                    if !sure { sure = true; return }
                    busy = true
                    Task {
                        let extra = more.trimmingCharacters(in: .whitespacesAndNewlines)
                        // Never block closing on the optional feedback.
                        if why != nil || !extra.isEmpty { try? await Api.leaveFeedback(reason: why ?? "other", details: extra.isEmpty ? nil : extra) }
                        do {
                            try await Api.deleteAccount(photos: p.photos ?? [])
                            state.me = nil
                            state.replaceAll(.welcome)
                            state.toast("Your account is closed. Thank you for being part of Oh Snapp. Take care!")
                        } catch { busy = false; state.fail(error, "Account not closed") }
                    }
                }
            }
        }
    }
}
