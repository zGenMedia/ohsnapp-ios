import SwiftUI
import Supabase
import PhotosUI
import UIKit

func minAge(_ province: String?) -> Int {
    switch province {
    case "BC", "NB", "NL", "NS", "NT", "NU", "YT", "AL", "NE": return 19
    case "MS": return 21
    default: return 18
    }
}

func ageOf(_ birth: String?) -> Int? {
    guard let b = birth, b.count >= 10 else { return nil }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    guard let d = f.date(from: String(b.prefix(10))) else { return nil }
    return Calendar.current.dateComponents([.year], from: d, to: Date()).year
}

private let musicRe = try? NSRegularExpression(pattern:
    "^https://(open\\.spotify\\.com|music\\.apple\\.com|(www\\.|music\\.|m\\.)?youtube\\.com|youtu\\.be|soundcloud\\.com|[a-z0-9-]+\\.bandcamp\\.com|(www\\.)?tidal\\.com|(www\\.)?deezer\\.com|music\\.amazon\\.(com|ca))/[^\\s<>\"]{1,250}$")

func isMusicURL(_ s: String) -> Bool {
    guard let re = musicRe else { return false }
    return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
}

/// Make a photo small enough to upload quickly (longest side 1080 px), turned the right way up.
func shrinkPhoto(_ data: Data) throws -> Data {
    guard let img = UIImage(data: data) else { throw ApiError(message: L("This photo could not be opened. Try another one.")) }
    let scale = min(1, 1080 / max(img.size.width, img.size.height))
    let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
    let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
    let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    guard let jpg = out.jpegData(compressionQuality: 0.85) else { throw ApiError(message: L("This photo could not be opened. Try another one.")) }
    return jpg
}

private struct Problem { let step: Int; let key: String; let msg: String }

/// Join set-up (5 short steps) and Edit profile (one part at a time). Same rules as the website.
struct ProfileForm: View {
    let isNew: Bool
    @EnvironmentObject var state: AppState

    @State private var loaded = false
    @State private var p0 = MyProfile()
    @State private var name = ""
    @State private var country = "Canada"
    @State private var province: String?
    @State private var region: String?
    @State private var ethnicity: [String] = []
    @State private var city = ""
    @State private var birth = ""
    @State private var gender: String?
    @State private var community: String?
    @State private var selfDesc = ""
    @State private var looking: [String] = []
    @State private var showMe: [String] = []
    @State private var ageMin = "21"
    @State private var ageMax = "45"
    @State private var intent: String? = "dating"
    @State private var photos: [String] = []
    @State private var vipTick = 0
    @State private var uploading = false
    @State private var pick: [PhotosPickerItem] = []
    // Main photo (v47, same as the website): framed around the face; with no face found we ask for one.
    @State private var noFace: Set<String> = []
    @State private var coverOk: Set<String> = []
    @State private var pendingNoFace: Data? = nil
    @State private var bio = ""
    @State private var promptQ = Lists.prompts.first ?? ""
    @State private var promptA = ""
    @State private var ideas = ["", "", ""]
    @State private var listenText = ""
    @State private var listenUrl = ""
    @State private var occupation = ""
    @State private var education: String?
    @State private var height = ""
    @State private var langs: [String] = []
    @State private var interests: [String] = []
    @State private var hasKids: String?
    @State private var wantsKids: String?
    @State private var drinking: String?
    @State private var smoking: String?
    @State private var heard: String?
    @State private var nearCity: City?
    @State private var nearOn = false
    @State private var placesReady = Places.shared.cached != nil
    @State private var maxKm: Int?
    @State private var showDist = false
    @State private var isPrivate = false
    @State private var showActive = true
    @State private var browsePriv = false
    @State private var consent = false
    @State private var news = false
    @State private var step = 1
    @State private var shown: [Problem] = []
    @State private var saving = false
    @State private var top = UUID()

    private var home: Bool { Lists.homeCountries.contains(country) }
    private var regions: Pairs { country == "United States" ? Lists.usStates : Lists.provinces }
    private let steps = ["The basics", "Your community", "Your photos", "Your profile", "Last step"]
    private let editTabs: [(Int, String)] = [(3, "Photos"), (1, "Basics"), (4, "About me"), (2, "Community"), (5, "Privacy")]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Color.clear.frame(height: 0).id(top)
                        if !isNew { BackButton() }
                        Title(isNew ? "Set up your profile" : "Edit profile")
                        if !isNew {
                            Muted("Pick a part to change. Save keeps changes from every part.")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) { ForEach(editTabs, id: \.0) { n, label in Chip(label, selected: step == n) { step = n; shown = [] } } }
                            }
                        } else {
                            Text(L("Step \(step) of 5: \(L(steps[step - 1]))")).font(Fonts.body()).foregroundColor(Brand.muted)
                            ProgressView(value: Double(step), total: 5).tint(Brand.pink)
                        }
                        if !shown.isEmpty {
                            Text(L(shown.count == 1 ? "One thing is still needed. It is marked below." : "\(shown.count) things are still needed. They are marked below."))
                                .font(Fonts.body(17)).foregroundColor(Brand.error)
                        }
                        Group {
                            switch step {
                            case 1: basics
                            case 2: communityPart
                            case 3: photosPart
                            case 4: aboutPart
                            default: privacyPart
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: step) { _ in proxy.scrollTo(top, anchor: .top); shown = shown.filter { $0.step == step } }
                .onChange(of: shown.count) { n in if n > 0 { withAnimation { proxy.scrollTo(top, anchor: .top) } } }
            }
            HStack(spacing: 10) {
                if isNew && step > 1 { SoftButton("Back") { step -= 1; shown = [] }.frame(maxWidth: 130) }
                if isNew && step < 5 {
                    BigButton("Next", enabled: !uploading) {
                        let here = problems().filter { $0.step == step }
                        shown = here
                        if here.isEmpty { step += 1 }
                    }
                } else {
                    BigButton(saving ? "Saving…" : isNew ? "Start meeting people" : "Save changes", enabled: !saving && !uploading) { save() }
                }
            }
            .padding(16).background(Brand.bg)
        }
        .background(Brand.bg.ignoresSafeArea())
        .onAppear(perform: load)
        .onChange(of: pick) { items in addPhotos(items) }
    }

    // MARK: parts

    @ViewBuilder private var basics: some View {
        SectionTitle("About you")
        Field(label: "First name or nickname", text: $name, error: err("name"), maxLen: 40, contentType: .givenName)
        PickField(label: "Country", options: (Lists.homeCountries + Lists.otherCountries).map { ($0, $0) }, value: country) { country = $0 ?? "Canada"; province = nil; region = nil }
        let otherRegions = home ? [] : Regions.of(country)
        if !otherRegions.isEmpty {
            PickField(label: "State, province or region (optional)", options: [("", L("Choose…"))] + otherRegions.map { ($0, $0) }, value: region ?? "", verbatimOptions: true) { region = ($0 ?? "").isEmpty ? nil : $0 }
        }
        if !home { Muted("Oh Snapp is open in Canada and the United States today. You can join now, and we open your country when enough people there have joined.") }
        if home {
            PickField(label: country == "United States" ? "State" : "Province or territory", options: regions.items, value: province, error: err("province")) { province = $0 }
        }
        Field(label: "City or town", text: $city, hint: home ? "Start typing, e.g. Scarborough" : nil, error: err("city"), maxLen: 60, contentType: .addressCity)
        // Suggestions as you type, from the province or state picked (website: cityBox); tapping one fills an empty province.
        let citySug = (home && placesReady && !city.trimmingCharacters(in: .whitespaces).isEmpty)
            ? Places.shared.find(city, regions: regionsOf(country, province), max: 6).filter { $0.name != city || $0.region != province } : []
        if !citySug.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(citySug, id: \.self) { c in Chip(cityLabel(c), verbatim: true) { city = c.name; if province == nil { province = c.region } } }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Birthday")
            if birth.isEmpty {
                SoftButton("Add your birthday") { birth = dayKey(Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()) }
            } else {
                DatePicker(L("Birthday"), selection: birthDate, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.compact).labelsHidden().environment(\.locale, Fr.shared.locale).tint(Brand.pink)
            }
            if let e = err("birth") { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
            else { Muted("Only your age is shown. You must be an adult where you live: 18 in most places, 19 in some provinces and states, 21 in Mississippi.") }
        }
        FieldLabel("I am a")
        ChoiceChips(options: Lists.genders, selected: Set([gender].compactMap { $0 }), error: err("gender")) { gender = $0 }
    }

    @ViewBuilder private var communityPart: some View {
        SectionTitle("Your community")
        Muted("Oh Snapp connects redheads and the Black community. Which describes you?")
        ChoiceChips(options: Lists.community, selected: Set([community].compactMap { $0 }), error: err("community")) { k in
            community = k
            if looking.isEmpty { looking = k == "redhead" ? ["black"] : k == "black" ? ["redhead"] : ["redhead", "black"] }
        }
        Field(label: "In your own words (optional)", text: $selfDesc, hint: "Your background, your hair, how you describe yourself. For example: Irish-Jamaican, copper curls.", maxLen: 80)
        FieldLabel("Ethnicity (optional, up to 4)")
        ChoiceChips(options: Lists.ethnicity, selected: Set(ethnicity)) { k in
            if let i = ethnicity.firstIndex(of: k) { ethnicity.remove(at: i) } else if ethnicity.count < 4 { ethnicity.append(k) } else { AppState.shared.toast("Choose up to 4.") }
        }
        Muted("Shown on your profile. Leave it blank if you would rather not say.")
        SectionTitle("Who you want to meet")
        FieldLabel("Show me")
        ChoiceChips(options: Lists.look, selected: Set(looking), error: err("looking")) { toggle(&looking, $0) }
        FieldLabel("Genders")
        ChoiceChips(options: Lists.genders, selected: Set(showMe), error: err("showMe")) { toggle(&showMe, $0) }
        HStack(alignment: .top, spacing: 12) {
            Field(label: "Age from", text: digits($ageMin), error: err("ages"), keyboard: .numberPad, maxLen: 2)
            Field(label: "to", text: digits($ageMax), keyboard: .numberPad, maxLen: 2)
        }
        PickField(label: "Looking for", options: Lists.intents.items, value: intent) { intent = $0 ?? "dating" }
    }

    @ViewBuilder private var photosPart: some View {
        SectionTitle("Photos")
        Muted("Add 1 to 4 clear photos of you. Your first photo is your main one: it must show your face, and we frame it around you.")
        HStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { i in photoSlot(i) }
        }
        if let e = err("photos") { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        if photos.count > 1 {
            Muted("To change the order, hold a photo and drag it. The first one is your main photo.")
            LinkButton("Make the last photo my main one") { let last = photos.removeLast(); photos.insert(last, at: 0); recheckCover() }
        }
        if !isNew { VipEditSection(photos: $photos, reloadKey: vipTick) }
        if pendingNoFace != nil || (!photos.isEmpty && noFace.contains(photos[0])) {
            CardBox {
                Text(L("Please add a photo of your face")).font(Fonts.bold()).foregroundColor(Brand.text)
                Muted(pendingNoFace != nil
                      ? "We could not find a face in that photo. Your main photo is the first thing people see, so it needs to show your face: looking at the camera, in good light, no sunglasses. We frame it around you for you."
                      : "We could not find a face in your main photo. Your main photo is the first thing people see, so it needs to show your face: looking at the camera, in good light, no sunglasses. We frame it around you for you.")
                PhotosPicker(selection: $pick, maxSelectionCount: 1, matching: .images) {
                    Text(L("Choose a photo of my face")).font(Fonts.bold()).foregroundColor(.white).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 54).padding(.horizontal, 12)
                        .background(Capsule().fill(uploading || photos.count >= 4 ? Brand.line : Brand.pinkFill))
                }
                .disabled(uploading || photos.count >= 4)
            }
        }
    }

    @ViewBuilder private func photoSlot(_ i: Int) -> some View {
        let url = i < photos.count ? photos[i] : nil
        let frame = RoundedRectangle(cornerRadius: 16)
        ZStack {
            frame.fill(Brand.card)
            if let url {
                RemoteImage(url: url).clipShape(frame).contentShape(frame).draggable("ohsnapp-photo:\(i)").accessibilityLabel(L("Photo \(i + 1)"))
                VStack {
                    HStack {
                        Spacer()
                        Button { pendingNoFace = nil; photos.remove(at: i); if i == 0 { recheckCover() } } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(width: 30, height: 30).background(SwiftUI.Circle().fill(Brand.bg.opacity(0.8)))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(L("Remove photo \(i + 1)"))
                    }
                    Spacer()
                    if i > 0 && !isNew { VipPhotoButton(url: url, photos: $photos, onMoved: { vipTick += 1 }).padding(.bottom, 6) }
                    if i == 0 {
                        HStack {
                            Text(L("Main")).font(Fonts.smallBold(12)).foregroundColor(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Brand.pinkFill)
                            Spacer()
                        }
                    }
                }
            } else if uploading && i == photos.count {
                ProgressView().tint(Brand.pink)
            } else if i == photos.count {
                PhotosPicker(selection: $pick, maxSelectionCount: max(1, 4 - photos.count), matching: .images) {
                    Image(systemName: "plus").font(.system(size: 26, weight: .semibold)).foregroundColor(Brand.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .accessibilityLabel(L("Add a photo"))
            } else {
                Image(systemName: "plus").font(.system(size: 26)).foregroundColor(Brand.line)
            }
        }
        .aspectRatio(0.75, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(frame)
        .overlay(frame.stroke(err("photos") != nil ? Brand.error : Brand.line, lineWidth: 1))
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first, s.hasPrefix("ohsnapp-photo:"), let from = Int(s.dropFirst(14)) else { return false }
            movePhoto(from, to: min(i, photos.count - 1)); return true
        }
    }

    /// Rearranging, same as the website: hold a photo, drag it to its new place. A new first photo is checked for a face.
    private func movePhoto(_ from: Int, to: Int) {
        guard from != to, photos.indices.contains(from), photos.indices.contains(to) else { return }
        let main = photos[0]
        photos.insert(photos.remove(at: from), at: to)
        if photos[0] != main { pendingNoFace = nil; recheckCover() }
    }

    @ViewBuilder private var aboutPart: some View {
        SectionTitle("Your profile")
        Field(label: "Bio", text: $bio, hint: "A few lines about you", maxLen: 500, multiline: true, minLines: 3)
        PickField(label: "Pick a prompt", options: Lists.prompts.map { ($0, $0) }, value: promptQ) { promptQ = $0 ?? (Lists.prompts.first ?? "") }
        Field(label: "Your answer", text: $promptA, maxLen: 200)
        SectionTitle("Date ideas (optional)")
        Muted("Up to three first dates you would enjoy. People can tap one to suggest it. Pick from the list or write your own.")
        ForEach(0..<3, id: \.self) { k in Field(label: ["Date idea 1", "Date idea 2", "Date idea 3"][k], text: $ideas[k], hint: k == 0 ? "e.g. Coffee and a walk" : nil, maxLen: 60) }
        FlowLayout(spacing: 8) {
            ForEach(DATE_IDEAS.filter { s in !ideas.contains { $0.caseInsensitiveCompare(L(s)) == .orderedSame } }.prefix(8), id: \.self) { s in
                Chip(s) { if let k = ideas.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) { ideas[k] = L(s) } }
            }
        }
        SectionTitle("Listening now (optional)")
        Field(label: "Song, artist or playlist", text: $listenText, hint: "For example: SZA, Saturn", maxLen: 120)
        Field(label: "Link (optional)", text: $listenUrl, hint: "A Spotify, Apple Music, YouTube, SoundCloud, Bandcamp, Tidal, Deezer or Amazon Music link",
              error: err("listenUrl"), keyboard: .URL, maxLen: 300)
        SectionTitle("More about you (optional)")
        Muted("Every question here is optional, and you can change or clear it any time.")
        Field(label: "Work", text: $occupation, hint: "For example: nurse, student, chef", maxLen: 60, contentType: .jobTitle)
        PickField(label: "Education", options: Lists.education.items, value: education) { education = $0 }
        Field(label: "Height in cm", text: digits($height), hint: heightHint, error: err("height"), keyboard: .numberPad, maxLen: 3)
        FieldLabel("Languages I speak")
        ChoiceChips(options: Pairs(items: Lists.langs.items + Lists.langsMore.items.filter { langs.contains($0.0) }), selected: Set(langs), error: err("langs")) { toggle(&langs, $0) }
        // The wider list: a chosen language becomes a ticked chip above and leaves this list.
        PickField(label: "Add another language", options: Lists.langsMore.items.filter { !langs.contains($0.0) }.sorted { L($0.1).localizedCompare(L($1.1)) == .orderedAscending }, value: nil) { k in
            if let k, !langs.contains(k) { langs.append(k) } }
        FieldLabel("Interests (pick up to 10)")
        ChoiceChips(options: Lists.interests, selected: Set(interests), error: err("interests")) { toggle(&interests, $0) }
        PickField(label: "Kids", options: Lists.hasKids.items, value: hasKids) { hasKids = $0 }
        PickField(label: "Future kids", options: Lists.wantsKids.items, value: wantsKids) { wantsKids = $0 }
        PickField(label: "Drinking", options: Lists.drinking.items, value: drinking) { drinking = $0 }
        PickField(label: "Smoking", options: Lists.smoking.items, value: smoking) { smoking = $0 }
        PickField(label: "How did you hear about Oh Snapp?", options: Lists.heard.items, value: heard) { heard = $0 }
        Muted("Only our team sees that last answer. It helps us find more people like you.")
    }

    @ViewBuilder private var privacyPart: some View {
        SectionTitle("Distance (optional)")
        Muted("Off unless you turn it on. When it is on, we keep only the position of the city you pick, to sort people by distance.")
        Chip("Off: use my city only", selected: !nearOn) { nearOn = false }
        Chip("Pick the nearest city", selected: nearOn) {
            nearOn = true
            if nearCity == nil { nearCity = Places.shared.find(city, regions: regionsOf(country, province), max: 1).first.flatMap { fold($0.name) == fold(city) ? $0 : nil } }
        }
        if nearOn { PlaceSearch(label: "Nearest city", picked: nearCity) { nearCity = $0 } }
        if nearOn && nearCity != nil {
            PickField(label: "Show people", options: Lists.km.map { ($0.0.map { "\($0)" } ?? "", $0.1) }, value: maxKm.map { "\($0)" } ?? "") { maxKm = $0.flatMap { Int($0) } }
            CheckRow($showDist) { Para("Show others roughly how far away I am (rounded to 5 km)") }
        }
        SectionTitle("Who can see you")
        CheckRow($isPrivate) { Para("Private profile. Keep me out of Discover. Only people I show interest in, and my matches, can see my profile.") }
        CheckRow($showActive) { Para("Show when I'm online. Others see \"Online now\" or \"Active today\" on my profile.") }
        CheckRow($browsePriv) { Para("Browse privately. People I look at won't see me in their \"Viewed you\" list.") }
        SectionTitle("Your consent")
        CheckRow($consent, error: err("consent") != nil) {
            Para("Required to appear in Discover: I agree that Oh Snapp uses my community, how I describe my background, my gender and who I want to meet to match me, and shows my community and background on my profile. This can reveal racial or ethnic origin and sexual orientation, which is sensitive information. Oh Snapp never sells it, and I can withdraw this consent any time in the Privacy centre.")
        }
        if let e = err("consent") { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        CheckRow($news) { Para("Optional: email me Oh Snapp news and events. I can unsubscribe any time.") }
        HStack(spacing: 16) {
            LinkButton("Privacy policy") { openLink(Config.siteURL + "#privacy") }
            LinkButton("How matching works") { openLink(Config.siteURL + "#matching") }
        }
    }

    // MARK: helpers

    private var heightHint: String {
        if let h = Int(height), (120...230).contains(h) {
            let i = Int((Double(h) / 2.54).rounded())
            return "\(h) cm is \(i / 12)′\(i % 12)″"
        }
        return "170 cm is about 5′7″."
    }

    private var birthDate: Binding<Date> {
        Binding(get: {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            return f.date(from: birth) ?? Date()
        }, set: { birth = dayKey($0) })
    }

    private func digits(_ b: Binding<String>) -> Binding<String> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0.filter(\.isNumber) })
    }

    private func toggle(_ list: inout [String], _ k: String) {
        if let i = list.firstIndex(of: k) { list.remove(at: i) } else { list.append(k) }
    }

    private func err(_ key: String) -> String? { shown.first { $0.key == key }?.msg }

    private func load() {
        Places.shared.load { placesReady = true }
        guard !loaded else { return }
        loaded = true
        let p = state.me ?? MyProfile()
        p0 = p
        name = p.displayName
        country = p.homeCountry
        province = p.province
        region = p.region
        ethnicity = p.ethnicity ?? []
        city = p.city ?? ""
        birth = String((p.birthdate ?? "").prefix(10))
        gender = p.gender
        community = p.community
        selfDesc = p.selfDescribed ?? ""
        looking = p.looking
        showMe = p.shows
        ageMin = "\(p.minAge)"; ageMax = "\(p.maxAge)"
        intent = p.intent ?? "dating"
        photos = p.pics
        bio = p.bio ?? ""
        promptQ = p.promptQ ?? (Lists.prompts.first ?? "")
        promptA = p.promptA ?? ""
        ideas = (0..<3).map { k in (p.dateIdeas ?? []).count > k ? p.dateIdeas![k] : "" }
        listenText = p.listeningText ?? ""
        listenUrl = p.listeningUrl ?? ""
        occupation = p.occupation ?? ""
        education = p.education
        height = p.heightCm.map { "\($0)" } ?? ""
        langs = p.languages ?? []
        interests = p.interests ?? []
        hasKids = p.hasKids; wantsKids = p.wantsKids; drinking = p.drinking; smoking = p.smoking; heard = p.heardFrom
        if p.locOn, let c = Places.shared.at(p.lat, p.lng) ?? ALL_CITIES.first(where: { $0.lat == p.lat && $0.lng == p.lng }) { nearCity = c; nearOn = true }
        maxKm = p.maxKm
        showDist = p.showDistance ?? false
        isPrivate = p.priv
        showActive = !(p.hideActive ?? false)
        browsePriv = p.browsePrivate ?? false
        consent = p.consentSensitiveAt != nil
        news = p.newsOptInAt != nil
        step = isNew ? 1 : 3
    }

    private func addPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pick = []
        uploading = true
        pendingNoFace = nil
        Task {
            for item in items where photos.count < 4 {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                    let jpg = try shrinkPhoto(data)
                    let cover = photos.isEmpty || noFace.contains(photos[0])
                    let r = cover ? await prepCover(jpg) : CoverResult(face: nil, jpeg: jpg)
                    if cover && r.face == false && photos.isEmpty { pendingNoFace = jpg; continue }
                    let u = try await Api.uploadPhoto(r.jpeg ?? jpg)
                    if cover && r.face != false && !photos.isEmpty { photos.insert(u, at: 0) } else { photos.append(u) }
                    if cover && r.face == true { coverOk.insert(u); state.toast("Main photo framed around your face") }
                } catch { state.fail(error, "Photo not added") }
            }
            uploading = false
        }
    }

    /// The main photo changed to one that was never checked (first removed, or another made the main one).
    private func recheckCover() {
        guard let u = photos.first, !coverOk.contains(u), !noFace.contains(u) else { return }
        coverOk.insert(u)
        Task {
            guard let r = await prepCoverUrl(u) else { return }
            guard photos.first == u else { coverOk.remove(u); return } // moved away meanwhile: check it if it comes back
            if r.face == false { noFace.insert(u) }
            else if r.face == true, let j = r.jpeg, let nu = try? await Api.uploadPhoto(j), photos.first == u { photos[0] = nu; coverOk.insert(nu) }
        }
    }

    private func problems() -> [Problem] {
        var out: [Problem] = []
        if name.trimmingCharacters(in: .whitespaces).count < 2 { out.append(Problem(step: 1, key: "name", msg: "Add your name")) }
        if home && province == nil { out.append(Problem(step: 1, key: "province", msg: country == "United States" ? "Choose your state" : "Choose your province or territory")) }
        if city.trimmingCharacters(in: .whitespaces).isEmpty { out.append(Problem(step: 1, key: "city", msg: "Add your city or town")) }
        if let age = ageOf(birth) {
            if age < minAge(province) { out.append(Problem(step: 1, key: "birth", msg: "You must be \(minAge(province)) or older to join where you live")) }
        } else { out.append(Problem(step: 1, key: "birth", msg: "Add your birthday")) }
        if gender == nil { out.append(Problem(step: 1, key: "gender", msg: "Choose one")) }
        if community == nil { out.append(Problem(step: 2, key: "community", msg: "Choose the one that fits you best")) }
        if looking.isEmpty { out.append(Problem(step: 2, key: "looking", msg: "Choose who you want to meet")) }
        if showMe.isEmpty { out.append(Problem(step: 2, key: "showMe", msg: "Choose at least one")) }
        if let a = Int(ageMin), let b = Int(ageMax), a >= 18, b <= 99, a <= b {} else { out.append(Problem(step: 2, key: "ages", msg: "Check your age range (18 to 99)")) }
        if photos.isEmpty { out.append(Problem(step: 3, key: "photos", msg: "Add at least one photo")) }
        else if noFace.contains(photos[0]) { out.append(Problem(step: 3, key: "photos", msg: "Your main photo needs to show your face")) }
        let u = listenUrl.trimmingCharacters(in: .whitespaces)
        if !u.isEmpty && !isMusicURL(u) { out.append(Problem(step: 4, key: "listenUrl", msg: "Paste a link from Spotify, Apple Music, YouTube, SoundCloud, Bandcamp, Tidal, Deezer or Amazon Music, or leave it empty")) }
        if !height.isEmpty, (Int(height).map { !(120...230).contains($0) } ?? true) { out.append(Problem(step: 4, key: "height", msg: "Enter a height between 120 and 230 cm, or leave it empty")) }
        if interests.count > 10 { out.append(Problem(step: 4, key: "interests", msg: "Pick up to 10 interests")) }
        if langs.count > 8 { out.append(Problem(step: 4, key: "langs", msg: "Pick up to 8 languages")) }
        if isNew && !consent { out.append(Problem(step: 5, key: "consent", msg: "Tick this box so we can match you")) }
        return out
    }

    private func opt(_ s: String) -> AnyJSON { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? .null : .string(t) }

    private func save() {
        let found = problems()
        if let first = found.first {
            step = first.step
            shown = found.filter { $0.step == first.step }
            return
        }
        let c = nearOn ? nearCity : nil
        // Built one field at a time (a single big literal is slow for the compiler to check).
        var row: Row = [:]
        row["display_name"] = .string(name.trimmingCharacters(in: .whitespaces))
        row["birthdate"] = .string(birth)
        row["gender"] = .str(gender)
        row["show_me"] = .list(showMe)
        row["community"] = .str(community)
        row["self_described"] = opt(selfDesc)
        row["looking_for"] = .list(looking)
        row["intent"] = .string(intent ?? "dating")
        row["age_min"] = .int(Int(ageMin))
        row["age_max"] = .int(Int(ageMax))
        row["city"] = .string(city.trimmingCharacters(in: .whitespaces))
        row["country"] = .string(country)
        row["province"] = home ? AnyJSON.str(province) : AnyJSON.null
        row["region"] = home ? AnyJSON.null : AnyJSON.str(region)
        row["ethnicity"] = .list(ethnicity)
        row["bio"] = opt(bio)
        row["prompt_q"] = .string(promptQ)
        row["prompt_a"] = opt(promptA)
        var seen = Set<String>()
        row["date_ideas"] = .list(ideas.map { String($0.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespaces).prefix(60)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted })
        row["photos"] = .list(photos)
        row["consent_sensitive_at"] = consent ? AnyJSON.string(p0.consentSensitiveAt ?? nowIso()) : AnyJSON.null
        row["news_opt_in_at"] = news ? AnyJSON.string(p0.newsOptInAt ?? nowIso()) : AnyJSON.null
        row["location_on"] = .bool(c != nil)
        row["lat"] = .dbl(c?.lat)
        row["lng"] = .dbl(c?.lng)
        row["location_source"] = c != nil ? AnyJSON.string("city") : AnyJSON.null
        row["max_km"] = c != nil ? AnyJSON.int(maxKm) : AnyJSON.null
        row["show_distance"] = .bool(c != nil && showDist)
        row["is_private"] = .bool(isPrivate)
        row["hide_active"] = .bool(!showActive)
        row["browse_private"] = .bool(browsePriv)
        row["listening_text"] = opt(listenText)
        row["listening_url"] = opt(listenUrl)
        row["occupation"] = opt(occupation)
        row["education"] = .str(education)
        row["height_cm"] = .int(Int(height))
        row["languages"] = .list(langs)
        row["interests"] = .list(interests)
        row["has_kids"] = .str(hasKids)
        row["wants_kids"] = .str(wantsKids)
        row["drinking"] = .str(drinking)
        row["smoking"] = .str(smoking)
        row["heard_from"] = .str(heard)
        saving = true
        Task {
            do {
                let removed = p0.pics.filter { !photos.contains($0) }
                try await Api.saveProfile(row, isNew: isNew)
                for u in removed { await Api.removePhoto(u) }
                var vip = false
                if isNew, let ref = Prefs.string("ref") {
                    await Api.claimInvite(ref); Prefs.set("ref", nil); vip = ref.hasPrefix("vip")
                }
                await state.reloadMe()
                if isNew {
                    state.toast("Welcome to Oh Snapp!")
                    state.home(.discover)
                    if vip { state.go(.invite) }
                } else { state.toast("Profile saved"); state.back() }
            } catch { state.fail(error, "Profile not saved") }
            saving = false
        }
    }
}
