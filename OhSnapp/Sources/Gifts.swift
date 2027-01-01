import SwiftUI
import UIKit
import Supabase

// Gifts you earn (no money) and the wishlist link: same rules as the website and Android (supabase/018_gifts.sql).
// Gifts cannot be bought. Members earn gift credits by using Oh Snapp, credits are never worth money,
// and a gift can only go to a match. A wishlist link is seen only by matches, with a safety reminder first.

struct Gift: Hashable, Identifiable { let kind: String; let emoji: String; let name: String; let cost: Int; var id: String { kind } }

/// Same list as gift_catalog() in the database and GIFTS on the website.
let GIFTS: [Gift] = [
    Gift(kind: "rose", emoji: "🌹", name: "Rose", cost: 1), Gift(kind: "coffee", emoji: "☕", name: "Coffee date", cost: 1),
    Gift(kind: "heart", emoji: "🧡", name: "Copper heart", cost: 2), Gift(kind: "spark", emoji: "✨", name: "Spark", cost: 2),
    Gift(kind: "crown", emoji: "👑", name: "Crown", cost: 5),
]
/// A chat line for a gift starts with the gift's emoji.
func giftOf(_ body: String) -> Gift { GIFTS.first { body.hasPrefix($0.emoji) } ?? Gift(kind: "", emoji: "🎁", name: "Gift", cost: 0) }

/// Same rule as wishlist_ok() in the database: https links to known gift sites only (short links hide where they go).
let wishlistPattern = #"^https://([a-z0-9-]+\.)*(throne\.com|amazon\.(ca|com|co\.uk|com\.au|de|fr|com\.mx)|etsy\.com|target\.com|walmart\.(ca|com)|bestbuy\.(ca|com)|sephora\.(ca|com)|indigo\.ca|myregistry\.com|giftster\.com)(/[^\s<>"'`]*)?$"#
func wishlistOK(_ url: String) -> Bool { url.range(of: wishlistPattern, options: [.regularExpression, .caseInsensitive]) != nil }
func siteOf(_ url: String) -> String { (URL(string: url)?.host ?? "").replacingOccurrences(of: "www.", with: "") }

struct GiftEarned: Decodable, Hashable { var welcome: Bool? ; var verified: Bool?; var quiz: Bool?; var invites: Int? }
struct GiftWallet: Decodable, Hashable {
    var on: Bool?
    var balance: Int = 0
    var daily: Int?
    var cap: Int?
    var gotToday: Bool?
    var earned: GiftEarned?
    var received: Int?
    var sent: Int?
    var receivedByKind: [String: Int]?
}

/// A gift line inside a chat bubble.
struct GiftBubble: View {
    let body0: String
    let mine: Bool
    let otherName: String
    var body: some View {
        let g = giftOf(body0)
        HStack(spacing: 10) {
            Text(g.emoji).font(.system(size: 30)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L(g.name)).font(Fonts.bold(17)).foregroundColor(Brand.text)
                Text(mine ? L("You sent a gift") : otherName + " " + L("sent you a gift")).font(Fonts.body()).foregroundColor(Brand.text)
            }
        }
    }
}

/// Pick a gift for a match. Greyed out when there are not enough credits.
struct GiftSheet: View {
    let to: String
    let matchId: String
    let sent: () async -> Void
    let close: () -> Void
    @State private var w: GiftWallet?
    @State private var failed = false
    @State private var busy = false
    var body: some View {
        SheetFrame(L("Send a gift to") + " " + to, titleVerbatim: true, cancel: "Close", close: close) {
            if failed { Muted("Gifts are not available yet.") }
            else if let w {
                if w.on == false { Muted("Gifts are switched off for now.") }
                else {
                    Text(L("Your gift credits:") + " \(w.balance)").font(Fonts.body(17)).foregroundColor(Brand.text)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(GIFTS) { g in
                            let can = w.balance >= g.cost && !busy
                            Button { send(g) } label: {
                                VStack(spacing: 4) {
                                    Text(g.emoji).font(.system(size: 32))
                                    Text(L(g.name)).font(Fonts.bold(15)).foregroundColor(Brand.text).multilineTextAlignment(.center)
                                    Text("\(g.cost) " + L(g.cost == 1 ? "credit" : "credits")).font(Fonts.small()).foregroundColor(Brand.muted)
                                }
                                .frame(maxWidth: .infinity, minHeight: 104).padding(8)
                                .background(RoundedRectangle(cornerRadius: 16).fill(Brand.card2))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Brand.line, lineWidth: 1))
                                .opacity(can ? 1 : 0.45)
                            }
                            .buttonStyle(.plain).disabled(!can)
                            .accessibilityLabel(L("Send a gift") + ": " + L(g.name))
                        }
                    }
                }
            } else { SkelBox(height: 120) }
            Para("Gifts are free. You earn gift credits by using Oh Snapp. They can never be bought, sold or turned into money.", font: Fonts.small(), color: Brand.muted)
            LinkButton("How to earn more") { close(); AppState.shared.home(.me) }
        }
        .task { do { w = try await Api.giftWallet() } catch { failed = true } }
    }
    private func send(_ g: Gift) {
        busy = true
        Task {
            do { try await Api.sendGift(matchId, g.kind); AppState.shared.toast("Gift sent"); await sent(); close() }
            catch { AppState.shared.fail(error, "Gift not sent"); if let x = try? await Api.giftWallet() { w = x } }
            busy = false
        }
    }
}

/// Opening a match's wishlist: a reminder first, because the link goes to another site.
struct WishlistSheet: View {
    let url: String
    let name: String
    let report: () -> Void
    let close: () -> Void
    var body: some View {
        SheetFrame(L("Open the wishlist of") + " " + name + "?", titleVerbatim: true, confirm: "Open wishlist", onConfirm: { close(); openLink(url) }, close: close) {
            Para(L("This opens") + " " + siteOf(url) + ", " + L("outside Oh Snapp. Buying a gift is always optional, and Oh Snapp is not part of it."), verbatim: true)
            Para("Never send money, gift cards or crypto to someone you have not met. If someone pushes you to buy things, report them.", font: Fonts.bold())
            SoftButton(L("Report") + " " + name, full: true) { close(); report() }
        }
    }
}

/// On a match's profile: Send a gift, and their wishlist if they added one.
struct ProfileGiftsRow: View {
    @EnvironmentObject var state: AppState
    let p: PublicProfile
    let matchId: String
    let report: () -> Void
    @State private var wish: String?
    @State private var gift = false
    @State private var open = false
    var body: some View {
        FlowLayout(spacing: 8) {
            SoftButton("🎁 " + L("Send a gift")) { gift = true }
            if wish != nil { SoftButton("See their wishlist") { open = true } }
        }
        .task(id: matchId) { if let u = try? await Api.matchWishlist(matchId), wishlistOK(u) { wish = u } }
        .sheet(isPresented: $gift) {
            GiftSheet(to: p.displayName, matchId: matchId, sent: {
                let row = (try? await Api.matches())?.first { $0.matchId == matchId }
                state.go(.chat(row ?? MatchRow(matchId: matchId, createdAt: nowIso(), other: p)))
            }, close: { gift = false }).environmentObject(state)
        }
        .sheet(isPresented: $open) {
            if let u = wish { WishlistSheet(url: u, name: p.displayName, report: report, close: { open = false }) }
        }
    }
}

/// Me > Gifts: credits, ways to earn them, gifts received, and my wishlist link.
struct GiftsCard: View {
    @EnvironmentObject var state: AppState
    @State private var w: GiftWallet?
    @State private var failed = false
    @State private var link = ""
    @State private var linkErr: String?
    @State private var busy = false
    var body: some View {
        CardBox {
            Text("🎁 " + L("Gifts")).font(Fonts.title()).foregroundColor(Brand.text)
            if failed { Muted("Available after the database update.") }
            else if let x = w {
                if x.on == false { Muted("Gifts are switched off for now.") }
                else {
                    Text(L("Your gift credits:") + " \(x.balance)").font(Fonts.title(20)).foregroundColor(Brand.text)
                    Muted("Send a rose, a coffee or a crown to your matches from the chat. Gifts are free: you earn credits by using Oh Snapp. They can never be bought, sold or turned into money.")
                    FieldLabel("Ways to earn gift credits")
                    way(x.earned?.welcome == true, "Finish your profile with a photo", "3") { state.go(.editProfile) }
                    way(x.gotToday == true, x.gotToday == true ? "Visit Oh Snapp each day (today's credit is in)" : "Visit Oh Snapp each day", "\(x.daily ?? 1)")
                    way(x.earned?.verified == true, "Get verified", "5") { openLink(Config.siteURL + "#me") }
                    way(x.earned?.quiz == true, "Take the chemistry quiz", "2") { state.go(.quiz) }
                    way((x.earned?.invites ?? 0) >= 10, "Invite friends who join, up to 10 friends", "2") { state.go(.invite) }
                    Text(L("Daily credits pause once you have {} credits.").replacingOccurrences(of: "{}", with: "\(x.cap ?? 30)")).font(Fonts.small()).foregroundColor(Brand.muted)
                    if let n = x.earned?.invites, n > 0 { Text(L("Friends counted so far: {}").replacingOccurrences(of: "{}", with: "\(n)")).font(Fonts.small()).foregroundColor(Brand.muted) }
                    FieldLabel("Gifts you received")
                    let got = GIFTS.filter { (x.receivedByKind?[$0.kind] ?? 0) > 0 }
                    if got.isEmpty { Muted("No gifts yet. They show up here and in your chats.") }
                    else { Text(got.map { "\($0.emoji) ×\(x.receivedByKind?[$0.kind] ?? 0)" }.joined(separator: "   ")).font(.system(size: 20)) }
                }
            } else { SkelBox(height: 80) }
            FieldLabel("Your wishlist link (optional)")
            Muted("Only your matches can see it. Use a wishlist on Throne, Amazon, Etsy, Target, Walmart, Best Buy, Sephora, Indigo, MyRegistry or Giftster. Never put your home address on a list; Throne keeps it hidden for you.")
            Field(label: "Wishlist link", text: $link, hint: "https://throne.com/yourname", error: linkErr, keyboard: .URL, maxLen: 300)
            FlowLayout(spacing: 8) {
                BigButton("Save link", enabled: !busy) { saveTapped() }.frame(width: 180)
                if state.me?.wishlistUrl != nil { SoftButton("Remove link", enabled: !busy) { save(nil) } }
            }
        }
        .task {
            link = state.me?.wishlistUrl ?? ""
            do { w = try await Api.giftWallet() } catch { failed = true }
        }
    }
    /// Unfinished ways link straight to the task, like the website (Jay, Dec 22).
    @ViewBuilder private func way(_ done: Bool, _ text: String, _ amount: String, go: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            Text(done ? "✓" : "○").foregroundColor(done ? Brand.good : Brand.muted).frame(width: 22)
            if !done, let go {
                Button(action: go) {
                    Text(L(text)).font(Fonts.body()).underline().foregroundColor(Brand.pink).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isLink)
            } else {
                Text(L(text)).font(Fonts.body()).foregroundColor(done ? Brand.text : Brand.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("+" + amount).font(Fonts.bold()).foregroundColor(Brand.pink)
        }
    }
    private func saveTapped() {
        let v = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { if state.me?.wishlistUrl != nil { save(nil) } else { linkErr = L("Paste the link to your wishlist.") }; return }
        if !wishlistOK(v) { linkErr = L("Use the full https:// link to your list on one of these sites. Short links (like amzn.to) are not allowed because they hide where they go."); return }
        save(v)
    }
    private func save(_ v: String?) {
        busy = true
        Task {
            do {
                try await Api.updateSettings(["wishlist_url": .str(v)]); await state.reloadMe(); link = v ?? ""; linkErr = nil
                state.toast(v != nil ? "Wishlist link saved. Only your matches can see it." : "Wishlist link removed")
            } catch { state.fail(error, "Not saved") }
            busy = false
        }
    }
}
