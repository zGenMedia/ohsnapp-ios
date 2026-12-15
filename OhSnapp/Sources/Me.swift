import SwiftUI
import Supabase
import UIKit
import CoreImage.CIFilterBuiltins

// MARK: - Me

struct MeScreen: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var quiz = Quiz.shared
    @ObservedObject var fr = Fr.shared
    @State private var signOutAsk = false

    var body: some View {
        ScrollView {
            if let p = state.me {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Title("Me")
                        Spacer()
                        SoftButton("Edit profile") { state.go(.editProfile) }
                    }
                    .padding(.top, 10)
                    if let n = p.photoNotice, !n.isEmpty {
                        CardBox {
                            Text(L("A note from our moderators")).font(Fonts.title()).foregroundColor(Brand.text)
                            Muted(n)
                            SoftButton("Update my photos") { state.go(.editProfile) }
                        }
                    }
                    ZStack(alignment: .bottomLeading) {
                        PhotoGallery(photos: p.pics, name: L("you"), swipe: true, dotsOnTop: true, tapZoneHeight: 0.7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName + (ageOf(p.birthdate).map { ", \($0)" } ?? "")).font(Fonts.headline()).foregroundColor(Brand.text)
                            Text(placeOf(p.city, p.province, p.country)).font(Fonts.body()).foregroundColor(Brand.text)
                            if p.verifiedAt != nil { Text(L("✓ Verified")).font(Fonts.bold()).foregroundColor(Brand.good) }
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Brand.bg.opacity(0.67))
                        .allowsHitTesting(false)
                    }
                    .photoCap(0.9)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    CardBox {
                        Text(L("Who you are looking for")).font(Fonts.title()).foregroundColor(Brand.text)
                        let look = p.looking.compactMap { Lists.look[$0] }.map { L($0) }.joined(separator: ", ")
                        let genders = p.shows.compactMap { Lists.genders[$0] }.map { L($0) }.joined(separator: ", ")
                        Text("\(look) · \(genders) · \(L("ages \(p.minAge)–\(p.maxAge)"))").font(Fonts.body()).foregroundColor(Brand.muted)
                    }
                    if p.consentSensitiveAt == nil {
                        CardBox {
                            Text(L("Your profile is hidden from Discover")).font(Fonts.title()).foregroundColor(Brand.text)
                            Muted("Matching needs your consent to use your community and preferences. Turn it back on whenever you like.")
                            SoftButton("Open Privacy centre") { state.go(.privacy) }
                        }
                    }
                    CardBox {
                        Text(L(p.priv ? "Your profile is private" : "Your profile is public")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted(p.priv ? "You do not appear in Discover. Only people you show interest in, and your matches, can see your profile."
                              : "Members who fit what you are looking for can see you in Discover.")
                        SoftButton(p.priv ? "Make my profile public" : "Make my profile private") {
                            setting(["is_private": .bool(!p.priv)], !p.priv ? "Your profile is now private" : "Your profile is now public")
                        }
                    }
                    CardBox {
                        Text(L("Chemistry quiz")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted(quiz.mine != nil ? "Done. You see a chemistry score on profiles. Retake it any time."
                              : "20 quick questions, about 2 minutes. Then every profile shows how well you fit.")
                        if quiz.mine != nil { SoftButton("Retake the quiz") { state.go(.quiz) } }
                        else { BigButton("Take the quiz") { state.go(.quiz) } }
                    }
                    CardBox {
                        Text(L("Online status and views")).font(Fonts.title()).foregroundColor(Brand.text)
                        ToggleRow(title: "Show when I'm online", detail: "Others see \"Online now\" or \"Active today\" on my profile.", isOn: !(p.hideActive ?? false)) { on in
                            setting(["hide_active": .bool(!on)], on ? "Others can see when you are online" : "Your online status is hidden")
                        }
                        ToggleRow(title: "Browse privately", detail: "People I look at won't see me in their \"Viewed you\" list.", isOn: p.browsePrivate ?? false) { on in
                            setting(["browse_private": .bool(on)], on ? "You are browsing privately" : "People you look at can see you in Viewed you")
                        }
                    }
                    CodeCard()
                    StatsCard()
                    GiftsCard()
                    PassportCard()
                    CardBox {
                        Text(L("Invite your people")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted("Share your personal link or QR code. More members means more people to meet.")
                        BigButton("Invite friends") { state.go(.invite) }
                    }
                    SoftButton("Privacy centre", full: true) { state.go(.privacy) }
                    SoftButton("Safety tips", full: true) { openLink(Config.siteURL + "#safety") }
                    SoftButton("Photo check for a Verified badge (on the website)", full: true) { openLink(Config.siteURL + "#me") }
                    if p.admin { SoftButton("Admin (on the website)", full: true) { openLink(Config.siteURL + "#admin") } }
                    Button { fr.set(fr.on ? "en" : "fr") } label: {
                        Label { Text(verbatim: fr.otherName) } icon: { Image(systemName: "globe") }
                            .font(Fonts.bold()).foregroundColor(Brand.text)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 24).fill(Brand.card2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(fr.on ? "English" : "Français")
                    SoftButton("Sign out", full: true) { signOutAsk = true }
                    HStack(spacing: 18) {
                        LinkButton("Privacy") { openLink(Config.siteURL + "#privacy") }
                        LinkButton("Terms") { openLink(Config.siteURL + "#terms") }
                        LinkButton("Guidelines") { openLink(Config.siteURL + "#guidelines") }
                    }
                    Button { openLink("https://zgenmedia.com") } label: {
                        Text(L("Oh Snapp \(Config.version) · developed by zGenMedia")).font(Fonts.small()).foregroundColor(Brand.muted)
                    }
                    .buttonStyle(.plain)
                    Spacer().frame(height: 12)
                }
                .padding(.horizontal, 16)
            }
        }
        .task { await state.reloadMe(); await quiz.load() }
        .alert(L("Sign out?"), isPresented: $signOutAsk) {
            Button(L("Sign out"), role: .destructive) { Task { await state.signOut() } }
            Button(L("Stay"), role: .cancel) {}
        } message: { Text(L("You can sign back in any time with your email and password.")) }
    }

    private func setting(_ patch: Row, _ msg: String) {
        Task {
            do { try await Api.updateSettings(patch); await state.reloadMe(); state.toast(msg) }
            catch { state.fail(error, "Not saved") }
        }
    }
}

// MARK: - Invite

func qrImage(_ text: String) -> UIImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    f.correctionLevel = "M"
    guard let out = f.outputImage else { return nil }
    let colored = out.applyingFilter("CIFalseColor", parameters: [
        "inputColor0": CIColor(red: 0.047, green: 0.035, blue: 0.067), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
    ])
    let big = colored.transformed(by: CGAffineTransform(scaleX: 20, y: 20))
    guard let cg = CIContext().createCGImage(big, from: big.extent) else { return nil }
    return UIImage(cgImage: cg)
}

struct InviteScreen: View {
    @EnvironmentObject var state: AppState
    @State private var c: InviteCircle?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BackButton()
                Title("Invite your people")
                Muted("Oh Snapp grows by word of mouth. Share your link or let a friend scan your code.")
                if let st = c { content(st) } else { ProgressView().tint(Brand.pink).frame(maxWidth: .infinity) }
            }
            .padding(16)
        }
        .task {
            do { c = try await Api.circle() } catch { state.fail(error, "Could not load your invite link"); c = InviteCircle() }
        }
    }

    @ViewBuilder func content(_ st: InviteCircle) -> some View {
        let isVip = st.vip ?? false
        let left = st.vipLeft ?? 0
        let cap = st.vipCap ?? 0
        let vipOpen = isVip && st.vipCode != nil && left > 0
        let code = (vipOpen ? st.vipCode : st.code) ?? ""
        let link = Config.siteURL + "?ref=" + code
        let msg = vipOpen ? L("I have a VIP invite to Oh Snapp, the app where redheads and Black singles meet. Only \(cap) VIP places exist. Here is yours: \(link)")
                          : L("I'm on Oh Snapp, the app where redheads and Black singles meet. Join me: \(link)")
        if isVip {
            CardBox {
                Text(L("You are a VIP founding member")).font(Fonts.title()).foregroundColor(Brand.warn)
                let who = (st.fromTeam ?? false) ? L("You were invited by the Oh Snapp team. ")
                    : st.invitedBy.map { L("You were invited by \($0.displayName ?? ""). ") } ?? ""
                let rest = vipOpen ? L("The link below is a VIP invite: the people you bring in become VIPs too. \(left) of \(cap) VIP places are left.")
                    : L("All VIP places are now taken, so your link below is a regular invite.")
                Text(who + L("VIP membership is by invitation only and stays free. ") + rest).font(Fonts.body()).foregroundColor(Brand.muted)
            }
        }
        if !code.isEmpty, let qr = qrImage(link) {
            Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                .frame(width: 260, height: 260).clipShape(RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity)
                .accessibilityLabel(L("QR code for your invite link"))
        }
        Text(link).font(Fonts.bold(17)).foregroundColor(Brand.text).textSelection(.enabled)
        if let u = URL(string: link) {
            ShareLink(item: u, subject: Text(L("Share your Oh Snapp invite")), message: Text(msg)) {
                Text(L("Share my invite")).font(Fonts.bold(17)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 26).fill(Brand.pinkFill))
            }
        }
        SoftButton("Copy link", full: true) { UIPasteboard.general.string = link; state.toast("Link copied") }
        LinkPreviewCard(code: code)
        CardBox {
            Text(L("Your circle")).font(Fonts.title()).foregroundColor(Brand.text)
            if let by = st.invitedBy { Muted("Invited you: \(by.displayName ?? "")") }
            let invited = st.invited ?? []
            if invited.isEmpty { Muted("People you bring in show up here.") }
            else {
                Muted("People you brought in (\(invited.count))")
                FlowLayout(spacing: 12) {
                    ForEach(Array(invited.enumerated()), id: \.offset) { _, f in
                        VStack(spacing: 4) {
                            Avatar(url: f.photo, size: 52)
                            Text((f.displayName ?? "") + ((f.vip ?? false) ? " · VIP" : "")).font(Fonts.small()).foregroundColor(Brand.text)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Privacy centre

private let consentNames = ["sensitive_profile": "Matching on community", "location": "Distance", "news_email": "News emails", "verification_photo": "Photo check"]

/// The phone's Share sheet for a file (Save to Files, AirDrop, Mail...).
struct ShareFile: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct SharedFile: Identifiable { let url: URL; var id: String { url.path } }

struct PrivacyScreen: View {
    @EnvironmentObject var state: AppState
    @State private var busy = false
    @State private var showLog = false
    @State private var log: [ConsentRow]?
    @State private var reqs: [PrivacyRequest]?
    @State private var kind = "access"
    @State private var details = ""
    @State private var sending = false
    @State private var howOpen = false
    @State private var file: SharedFile?

    var body: some View {
        ScrollView {
            if let p = state.me {
                VStack(alignment: .leading, spacing: 12) {
                    BackButton()
                    Title("Privacy centre")
                    Muted("Your information, your choices. Changes save right away.")
                    CardBox {
                        Text(L("Your consents")).font(Fonts.title()).foregroundColor(Brand.text)
                        ToggleRow(title: "Matching on my community and preferences",
                                  detail: "Sensitive information. Needed to appear in Discover. Turning it off hides your profile from Discover; your matches and chats stay.",
                                  isOn: p.consentSensitiveAt != nil) { on in
                            setting("consent_sensitive_at", on, on ? "You are back in Discover" : "Consent withdrawn. Your profile is hidden from Discover.")
                        }
                        ToggleRow(title: "Distance",
                                  detail: p.locOn ? "On, using a rough position. Turn it off to delete your position." : "Off. Turn it on in Edit profile.",
                                  isOn: p.locOn, enabled: p.locOn) { on in
                            if !on {
                                patch(["location_on": .bool(false), "lat": .null, "lng": .null, "location_source": .null, "show_distance": .bool(false), "max_km": .null],
                                      "Distance is off and your position is deleted")
                            }
                        }
                        ToggleRow(title: "News and events by email", detail: "Optional.", isOn: p.newsOptInAt != nil) { on in
                            setting("news_opt_in_at", on, on ? "Subscribed to news" : "Unsubscribed from news")
                        }
                    }
                    CardBox {
                        Button { showLog.toggle() } label: {
                            HStack {
                                Text(L("Consent history")).font(Fonts.bold()).foregroundColor(Brand.pink)
                                Spacer()
                                Image(systemName: showLog ? "chevron.up" : "chevron.down").foregroundColor(Brand.pink)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if showLog {
                            if let l = log {
                                if l.isEmpty { Muted("Nothing yet.") }
                                ForEach(Array(l.enumerated()), id: \.offset) { _, c in
                                    Text("\(shortDate(c.at)): \(L(consentNames[c.purpose] ?? c.purpose)) \(L(c.granted ? "on" : "off"))")
                                        .font(Fonts.body()).foregroundColor(Brand.text)
                                }
                            } else { Muted("Loading…") }
                        }
                    }
                    CardBox {
                        Text(L("Download my data")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted("A file with everything we hold about you: profile, likes, matches, messages, posts, consents and requests. Photos are listed as links.")
                        SoftButton(busy ? "Preparing…" : "Download my data", enabled: !busy) { download() }
                    }
                    CardBox {
                        Text(L("Ask us something or make a request")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted("We answer within 30 days. You can also ask for a person to review how matching treats you.")
                        PickField(label: "What do you need?", options: Lists.requestKinds.items, value: kind) { kind = $0 ?? "access" }
                        Field(label: "Details", text: $details, hint: "Tell us what you need", maxLen: 2000, multiline: true, minLines: 3)
                        BigButton(sending ? "Sending…" : "Send request", enabled: !sending) { sendRequest() }
                        if let r = reqs, !r.isEmpty {
                            Text(L("Your requests")).font(Fonts.bold()).foregroundColor(Brand.text).padding(.top, 8)
                            ForEach(Array(r.enumerated()), id: \.offset) { _, x in
                                VStack(alignment: .leading, spacing: 2) {
                                    let status = ["open": "Received", "in_progress": "In progress", "done": "Answered"][x.status ?? ""] ?? (x.status ?? "")
                                    Text("\(L(Lists.requestKinds[x.kind] ?? x.kind)) · \(L(status)) · \(L("sent \(shortDate(x.createdAt, withTime: false))"))")
                                        .font(Fonts.bold()).foregroundColor(Brand.text)
                                    if let resp = x.response, !resp.isEmpty { Text(resp).font(Fonts.body()).foregroundColor(Brand.muted) }
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                    CardBox {
                        Text(L("Who to contact")).font(Fonts.title()).foregroundColor(Brand.text)
                        Muted("Privacy Officer, zGenMedia: privacy@ohsnapp.ca. If you are not satisfied with our answer, you can complain to the Office of the Privacy Commissioner of Canada, or in Quebec to the Commission d'accès à l'information.")
                        SoftButton("Email privacy@ohsnapp.ca", full: true) { openLink("mailto:privacy@ohsnapp.ca") }
                        SoftButton("Privacy policy", full: true) { openLink(Config.siteURL + "#privacy") }
                        SoftButton("How matching works", full: true) { howOpen = true }
                    }
                    CloseAccountCard()
                    Spacer().frame(height: 12)
                }
                .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: "\(state.me?.consentSensitiveAt ?? "")|\(state.me?.newsOptInAt ?? "")|\(state.me?.locOn ?? false)") {
            do { log = try await Api.consents() } catch { Api.logError("\(error)", "consents not loaded"); log = [] }
        }
        .task {
            do { reqs = try await Api.myRequests() } catch { Api.logError("\(error)", "requests not loaded"); reqs = [] }
        }
        .sheet(isPresented: $howOpen) { HowSheet { howOpen = false } }
        .sheet(item: $file) { f in ShareFile(url: f.url) }
    }

    private func setting(_ key: String, _ on: Bool, _ msg: String) { patch([key: on ? .string(nowIso()) : .null], msg) }

    private func patch(_ row: Row, _ msg: String) {
        Task {
            do { try await Api.updateSettings(row); await state.reloadMe(); state.toast(msg) }
            catch { state.fail(error, "Not saved") }
        }
    }

    private func download() {
        busy = true
        Task {
            do {
                let data = try await Api.exportData()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("oh-snapp-my-data.json")
                try Data(data.utf8).write(to: url, options: [.atomic, .completeFileProtection])
                file = SharedFile(url: url)
            } catch { state.fail(error, "Download did not finish") }
            busy = false
        }
    }

    private func sendRequest() {
        sending = true
        Task {
            do {
                try await Api.fileRequest(kind: kind, details: details.trimmingCharacters(in: .whitespacesAndNewlines))
                details = ""
                state.toast("Request sent. We will answer within 30 days.")
                reqs = try await Api.myRequests()
            } catch { state.fail(error, "Request not sent") }
            sending = false
        }
    }
}
