import SwiftUI
import PhotosUI
import Supabase
import UIKit

// MARK: - Matches

struct MatchesScreen: View {
    @EnvironmentObject var state: AppState
    @State private var list: [MatchRow]?
    @State private var saved: [SwipeRow] = []
    @State private var passed: [SwipeRow] = []
    @State private var showPassed = false
    @State private var likes: [PublicProfile] = []
    @State private var viewers: [PublicProfile] = []
    @State private var how = false
    @State private var reload = 0
    @State private var pages = 1
    @ObservedObject private var inbox = Inbox.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack {
                    Title("Matches")
                    Spacer()
                    Chip("How matching works") { how = true }
                }
                .padding(.vertical, 10)
                if let l = list { sections(l) } else { SkeletonRows() }
                Spacer().frame(height: 16)
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await load() }
        .task(id: reload) { await load() }
        .onChange(of: inbox.tick) { _ in Task { await load() } }
        .sheet(isPresented: $how) { HowSheet { how = false } }
    }

    private func load() async {
        Task { await Inbox.shared.refresh() }
        do { list = try await Api.matches() } catch { state.fail(error, "Could not load matches"); list = list ?? [] }
        do { likes = try await Api.whoLikesMe() } catch { Api.logError("\(error)", "likes not loaded") }
        do { viewers = try await Api.whoViewedMe() } catch { Api.logError("\(error)", "views not loaded") }
        if let s = try? await Api.mySwipes("save"), let p = try? await Api.mySwipes("pass") { saved = s; passed = p }
    }

    @ViewBuilder func sections(_ l: [MatchRow]) -> some View {
        let me = Api.uid
        let fresh = l.filter { $0.lastBody == nil }
        // Newest chats on top; older ones a page at a time.
        let talking = l.filter { $0.lastBody != nil }.sorted { (parseDate($0.lastAt) ?? .distantPast) > (parseDate($1.lastAt) ?? .distantPast) }
        AlertAsk()
        VipAskBanner(reloadKey: inbox.tick)
        SectionLine(likes.isEmpty ? "Likes you" : "Likes you (\(likes.count))")
        Muted(likes.isEmpty ? "When someone likes you, they show up here first, so you can like them back for an instant match."
              : "These people already like you. Open a profile and like them back: it's an instant match.")
        if !likes.isEmpty { LikesGrid(people: likes) }
        SectionLine(viewers.isEmpty ? "Viewed you" : "Viewed you (\(viewers.count))")
        Muted(viewers.isEmpty ? "When someone opens your profile, they show up here."
              : "People who opened your profile in the last 30 days. Like them back if you are curious too.")
        if !viewers.isEmpty {
            LikesGrid(people: viewers) { x in let a = ago(x.viewedAt); return a == "now" ? L("Just now") : a.isEmpty ? "" : L("\(a) ago") }
        }
        if l.isEmpty {
            CardBox {
                Text(L("Your matches will appear here")).font(Fonts.title()).foregroundColor(Brand.text)
                Muted("Like people in Discover. When someone you like likes you back, it's a match and you can chat.")
                SoftButton("Go to Discover") { state.tab = .discover }
            }
        }
        if !fresh.isEmpty {
            SectionLine("New matches")
            Muted("Say hi first. Tap a photo to open the chat.")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(fresh, id: \.matchId) { m in
                        Button { state.go(.chat(m)) } label: {
                            VStack(spacing: 4) {
                                Avatar(url: m.other.pics.first, size: 72)
                                Text(m.other.displayName).font(Fonts.body()).foregroundColor(Brand.text).lineLimit(1)
                            }.frame(maxWidth: 84)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        if !talking.isEmpty {
            SectionLine("Messages")
            if inbox.rules.keepDays > 0 { Muted("Messages disappear \(inbox.rules.keepDays) days after they are sent.") }
            ForEach(talking.prefix(15 * pages), id: \.matchId) { m in
                let n = m.unread ?? 0
                let body = m.lastBody ?? ""
                Button { state.go(.chat(m)) } label: {
                    HStack(spacing: 12) {
                        Avatar(url: m.other.pics.first, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.other.displayName).font(Fonts.bold(17)).foregroundColor(Brand.text)
                            Text((m.chatOff == true ? L("Chat off") + " · " : "") + (m.lastSender == me ? L("You: ") : "") + (isSnapLine(body) ? L(body) : body))
                                .font(n > 0 ? Fonts.bold(16) : Fonts.body()).foregroundColor(n > 0 ? Brand.text : Brand.muted).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(L(ago(m.lastAt))).font(Fonts.small()).foregroundColor(Brand.muted)
                            if n > 0 {
                                Text(n > 99 ? "99+" : "\(n)").font(Fonts.bold(13)).foregroundColor(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 1).background(Capsule().fill(Brand.pinkFill))
                                    .accessibilityLabel(L(n == 1 ? "1 unread message" : "\(n) unread messages"))
                            }
                        }
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 16).fill(Brand.card))
                }.buttonStyle(.plain)
            }
            if talking.count > 15 * pages { SoftButton("Show older chats (\(talking.count - 15 * pages))", full: true) { pages += 1 } }
        }
        if !saved.isEmpty {
            SectionLine("Saved")
            Muted("People you saved by swiping up. Decide whenever you are ready.")
            ForEach(saved, id: \.other.id) { s in
                PersonRow(p: s.other) {
                    SoftButton("Interested") {
                        Task {
                            do {
                                if let mid = try await Api.swipe(s.other.id, "like") { state.matchPop = MatchPopInfo(p: s.other, matchId: mid) }
                                else { state.toast("Noted. If they are interested too, it is a match.") }
                                reload += 1
                            } catch { state.fail(error, "That did not save") }
                        }
                    }
                    SoftButton("Not interested") {
                        Task { do { _ = try await Api.swipe(s.other.id, "pass"); reload += 1 } catch { state.fail(error, "That did not save") } }
                    }
                }
            }
        }
        if !passed.isEmpty {
            LinkButton("People you passed on (\(passed.count)) \(showPassed ? "▲" : "▼")") { showPassed.toggle() }
            if showPassed {
                ForEach(passed, id: \.other.id) { s in
                    PersonRow(p: s.other) {
                        SoftButton("Bring back") {
                            Task {
                                do { try await Api.undoPass(s.other.id); state.toast("Brought back. Look for them in Discover."); reload += 1 }
                                catch { state.fail(error, "Could not undo") }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PersonRow<Actions: View>: View {
    let p: PublicProfile
    let actions: Actions
    init(p: PublicProfile, @ViewBuilder actions: () -> Actions) { self.p = p; self.actions = actions() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { AppState.shared.go(.profile(p, matchId: nil)) } label: {
                HStack(spacing: 12) {
                    Avatar(url: p.pics.first, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) { Text(p.nameAge).font(Fonts.bold(17)).foregroundColor(Brand.text); if p.isDemo { DemoTag() } }
                        Muted(placeOf(p.city, p.province, p.country))
                    }
                    Spacer()
                }
            }.buttonStyle(.plain)
            FlowLayout(spacing: 6) { actions }
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 16).fill(Brand.card))
    }
}

// MARK: - Chat

struct ChatScreen: View {
    let m: MatchRow
    @EnvironmentObject var state: AppState
    @ObservedObject private var inbox = Inbox.shared
    @State private var msgs: [Message] = []
    @State private var text = ""
    @State private var sending = false
    @State private var check: [String]?
    @State private var more: PublicProfile?
    @State private var shown = Set<Int64>()
    @State private var stop: (() async -> Void)?
    // v37: the message I am answering, chat turned off with this person, the message just jumped to.
    @State private var replyTo: Message?
    @State private var off = false
    @State private var flash: Int64?
    @State private var drag: [Int64: CGFloat] = [:]
    // View-once photos and videos: where each stands, the one picked to send, the one open now.
    @State private var snapSt: [Int64: SnapState] = [:]
    @State private var snapItem: PhotosPickerItem?
    @State private var snapData: SnapPick?
    @State private var videoPick: VideoPick?
    @State private var snapOpen: SnapOpen?
    @State private var giftOpen = false

    var body: some View {
        let me = Api.uid
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { state.back() } label: { Image(systemName: "chevron.left").font(.system(size: 20, weight: .bold)).foregroundColor(Brand.text).frame(width: 44, height: 44) }
                    .accessibilityLabel(L("Back"))
                Button { state.go(.profile(m.other, matchId: m.matchId)) } label: {
                    HStack(spacing: 10) {
                        Avatar(url: m.other.pics.first, size: 40)
                        Text(m.other.displayName).font(Fonts.title()).foregroundColor(Brand.text)
                        Spacer()
                    }
                }.buttonStyle(.plain)
                KebabButton(name: m.other.displayName) { more = m.other }
            }
            .padding(8).background(Brand.card)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        let a = ago(m.createdAt)
                        Text(L(a == "now" || a.isEmpty ? "You matched just now. Get to know each other here first, meet somewhere public, and keep money out of it."
                               : "You matched \(a) ago. Get to know each other here first, meet somewhere public, and keep money out of it."))
                            .font(Fonts.small()).foregroundColor(Brand.muted).padding(.top, 12).padding(.bottom, 4)
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "timer").foregroundColor(Brand.muted).accessibilityHidden(true)
                            Text(keepNote(inbox.rules)).font(Fonts.small()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 16).fill(Brand.card)).padding(.bottom, 6)
                        ForEach(msgs) { x in row(x, mine: x.sender == me, proxy: proxy).id(x.id) }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: msgs.count) { _ in if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            if off {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Chat is off.")).font(Fonts.bold(17)).foregroundColor(Brand.text)
                    Para([L("You look offline to \(m.other.displayName)."), L("Your visits to their profile stay private."),
                          L("Messages \(m.other.displayName) sends are held back until you turn chat on again.")].joined(separator: " "), verbatim: true)
                    BigButton("Turn chat back on") { chatOn() }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Brand.card)
            } else {
                if let q = replyTo {
                    HStack(spacing: 8) {
                        Rectangle().fill(Brand.pink).frame(width: 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(q.sender == me ? L("Replying to yourself") : L("Replying to") + " " + m.other.displayName).font(Fonts.bold(15)).foregroundColor(Brand.text)
                            Text(gist(q)).font(Fonts.small()).foregroundColor(Brand.muted).lineLimit(1)
                        }
                        Spacer()
                        Button { replyTo = nil } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundColor(Brand.muted).frame(width: 44, height: 44) }
                            .accessibilityLabel(L("Cancel reply"))
                    }
                    .padding(.leading, 12).frame(height: 52).background(Brand.card)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    Field(label: "Say hi to \(m.other.displayName)…", text: $text, maxLen: 2000, multiline: true)
                    Button { giftOpen = true } label: {
                        Image(systemName: "gift.fill").font(.system(size: 18, weight: .bold)).foregroundColor(Brand.text)
                            .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 14).fill(Brand.card))
                    }
                    .buttonStyle(.plain).accessibilityLabel(L("Send a gift"))
                    PhotosPicker(selection: $snapItem, matching: .any(of: [.images, .videos])) {
                        Image(systemName: "camera.fill").font(.system(size: 18, weight: .bold)).foregroundColor(Brand.text)
                            .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 14).fill(Brand.card))
                    }
                    .accessibilityLabel(L("Send a view-once photo or video"))
                    BigButton("Send", enabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending) {
                        let hits = flaggedWords(text)
                        if hits.isEmpty { sendNow() } else { check = hits }
                    }
                    .frame(width: 100)
                }
                .padding(10).background(Brand.bg)
            }
        }
        .wordCheck($check, post: false) { sendNow() }
        .moreMenu($more, matchId: m.matchId, chatOff: Binding(get: { off }, set: { v in
            off = v
            if v { replyTo = nil } else { Task { if let l = try? await Api.messages(m.matchId) { add(l) } } }
        })) { state.home(.matches) }
        .onChange(of: snapItem) { item in
            guard let item else { return }
            snapItem = nil
            let video = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            Task {
                if video {
                    if let v = try? await item.loadTransferable(type: PickedMovie.self) { videoPick = VideoPick(url: v.url) }
                    else { state.toast("This video cannot play on this device.") }
                } else if let d = try? await item.loadTransferable(type: Data.self) { snapData = SnapPick(data: d) }
                else { state.toast("This photo could not be opened. Try another one.") }
            }
        }
        .sheet(item: $snapData) { pick in
            SnapSendSheet(data: pick.data, to: m.other.displayName, send: { jpeg in
                try await Api.sendSnap(m.matchId, jpeg); add(try await Api.messages(m.matchId)); await loadSnaps()
            }, close: { snapData = nil })
        }
        .sheet(isPresented: $giftOpen) {
            GiftSheet(to: m.other.displayName, matchId: m.matchId, sent: { if let xs = try? await Api.messages(m.matchId) { add(xs) } }, close: { giftOpen = false })
                .environmentObject(state)
        }
        .sheet(item: $videoPick) { v in
            VideoSendSheet(url: v.url, to: m.other.displayName, send: { data in
                try await Api.sendSnapVideo(m.matchId, data); add(try await Api.messages(m.matchId)); await loadSnaps()
            }, close: { videoPick = nil })
        }
        .fullScreenCover(item: $snapOpen) { o in
            if o.video {
                VideoSnapViewer(url: o.url, path: o.path, snapId: o.snapId, from: m.other.displayName, report: { snapOpen = nil; more = m.other }) { snapOpen = nil }
            } else {
                SnapViewer(url: o.url, path: o.path, snapId: o.snapId, from: m.other.displayName, report: { snapOpen = nil; more = m.other }) { snapOpen = nil }
            }
        }
        .task {
            await loadSnaps()
            try? await Api.cleanSnaps()
        }
        .task {
            off = m.chatOff == true
            Inbox.shared.openChat = m.matchId
            if let d = state.draft { text = d; state.draft = nil }
            do { add(try await Api.messages(m.matchId)) } catch { state.fail(error, "Could not load messages") }
            await readNow()
            if stop == nil { stop = await Api.listen(m.matchId) { x in add([x]); Task { await readNow() } } }
        }
        .onChange(of: flash) { f in if f != nil { Task { try? await Task.sleep(nanoseconds: 1_400_000_000); flash = nil } } }
        .onDisappear {
            if Inbox.shared.openChat == m.matchId { Inbox.shared.openChat = nil }
            let s = stop; stop = nil; Task { await s?(); await Inbox.shared.refresh() }
        }
    }

    /// One message: the bubble, a reply button beside it, swipe right to reply.
    @ViewBuilder func row(_ x: Message, mine: Bool, proxy: ScrollViewProxy) -> some View {
        let dx = drag[x.id] ?? 0
        HStack(spacing: 4) {
            if mine { Spacer(minLength: 30); if !off { replyButton(x) } }
            bubble(x, mine: mine, proxy: proxy)
            if !mine { if !off { replyButton(x) }; Spacer(minLength: 30) }
        }
        .offset(x: dx)
        .simultaneousGesture(DragGesture(minimumDistance: 24)
            .onChanged { g in if abs(g.translation.width) > abs(g.translation.height) { drag[x.id] = min(max(g.translation.width, 0), 120) } }
            .onEnded { g in if g.translation.width > 80 && abs(g.translation.width) > abs(g.translation.height) { replyTo = x }; withAnimation { drag[x.id] = nil } }, including: off ? .subviews : .all)
    }
    private func replyButton(_ x: Message) -> some View {
        Button { replyTo = x } label: {
            Image(systemName: "arrowshape.turn.up.left").font(.system(size: 15, weight: .semibold)).foregroundColor(Brand.muted).frame(width: 36, height: 44)
        }
        .buttonStyle(.plain).accessibilityLabel(L("Reply"))
    }

    @ViewBuilder func bubble(_ x: Message, mine: Bool, proxy: ScrollViewProxy) -> some View {
        let me = Api.uid
        VStack(alignment: .leading, spacing: 4) {
            if let rid = x.replyTo {
                let q = msgs.first { $0.id == rid }
                Button {
                    if let q { withAnimation { proxy.scrollTo(q.id, anchor: .center) }; flash = q.id } else { state.toast("That message has disappeared.") }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(q == nil ? L("Reply") : q!.sender == me ? L("You") : m.other.displayName).font(Fonts.bold(14)).foregroundColor(.white)
                        Text(q == nil ? L("Original message not shown") : gist(q!)).font(Fonts.small()).foregroundColor(Color.white.opacity(0.87)).lineLimit(2)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.22)))
                }.buttonStyle(.plain)
            }
            if x.giftId != nil {
                GiftBubble(body0: x.body, mine: mine, otherName: m.other.displayName)
            } else if let sid = x.snapId {
                let st = snapSt[sid]
                let gone = st?.openedAt != nil || st?.deletedAt != nil
                let vid = kindOf(x) == "video"
                let icon = vid ? "🎬 " : "📸 "
                // Received messages with a word from the safety list are folded until you choose to see them.
                if mine { Text(icon + L(vid ? "View-once video" : "View-once photo") + " · " + L(gone ? "Opened" : "Not opened yet")).font(Fonts.body(17)).foregroundColor(Brand.text) }
                else if gone { Text(icon + L(vid ? "Video opened" : "Photo opened")).font(Fonts.body(17)).foregroundColor(Brand.muted) }
                else {
                    Button { openSnap(sid) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(icon + L(vid ? "Tap to watch" : "Tap to view")).font(Fonts.bold(17)).foregroundColor(Brand.text)
                            Text(L(vid ? "Plays once, then it is deleted" : "Opens once, then it is deleted")).font(Fonts.small()).foregroundColor(Brand.muted)
                        }
                    }.buttonStyle(.plain)
                }
            } else if held(x) {
                Text(L("Heads-up: this message has words from the safety list.")).font(Fonts.body()).foregroundColor(Brand.muted)
                LinkButton("Show message") { shown.insert(x.id) }
            } else {
                Text(x.body).font(Fonts.body(17)).foregroundColor(Brand.text).textSelection(.enabled)
            }
            let left = leftNote(x.createdAt, inbox.rules)
            Text(clock(x.createdAt) + (left.map { " · " + $0 } ?? "")).font(Fonts.small()).foregroundColor(mine ? Color.white.opacity(0.87) : Brand.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 18).fill(mine ? Brand.pinkFill : Brand.card2))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Brand.pink, lineWidth: flash == x.id ? 3 : 0))
        .frame(maxWidth: 290, alignment: mine ? .trailing : .leading)
    }

    private func held(_ x: Message) -> Bool { x.sender != Api.uid && x.snapId == nil && !shown.contains(x.id) && !flaggedWords(x.body).isEmpty }
    private func kindOf(_ x: Message) -> String { snapSt[x.snapId ?? -1]?.kind ?? (x.body.hasPrefix("🎬") ? "video" : "photo") }
    /// A short line for a quoted message.
    private func gist(_ x: Message) -> String {
        if x.giftId != nil { return L("Gift") }
        if x.snapId != nil { return L(kindOf(x) == "video" ? "View-once video" : "View-once photo") }
        if held(x) { return L("Message with words from the safety list") }
        return String(x.body.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(140))
    }

    private func add(_ xs: [Message]) {
        var all = msgs
        for x in xs where !all.contains(where: { $0.id == x.id }) { all.append(x) }
        msgs = all.sorted { $0.id < $1.id }
        if xs.contains(where: { $0.snapId != nil && snapSt[$0.snapId!] == nil }) { Task { await loadSnaps() } }
    }
    private func readNow() async { await Api.markRead(m.matchId); await Inbox.shared.refresh() }
    private func loadSnaps() async {
        if let l = try? await Api.snapStatus(m.matchId) { for s in l { snapSt[s.id] = s } }
    }
    private func openSnap(_ id: Int64) {
        Task {
            do { let (u, p, v) = try await Api.openSnap(id); snapOpen = SnapOpen(url: u, path: p, snapId: id, video: v) }
            catch { state.toast(friendly(error)) }
            var s = snapSt[id] ?? SnapState(id: id); s.openedAt = nowIso(); snapSt[id] = s
        }
    }
    private func chatOn() {
        Task {
            do {
                try await Api.setChatOff(m.other.id, off: false); off = false
                state.toast("Chat is on again with \(m.other.displayName)")
                add(try await Api.messages(m.matchId))
            } catch { state.fail(error, "Not saved") }
        }
    }

    private func sendNow() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        let rt = replyTo
        text = ""; replyTo = nil; sending = true
        Task {
            do { try await Api.send(m.matchId, t, replyTo: rt?.id); add(try await Api.messages(m.matchId)) }
            catch { text = t; replyTo = rt; state.fail(error, "Message not sent") }
            sending = false
        }
    }
}

// MARK: - Lounge

struct LoungeScreen: View {
    @EnvironmentObject var state: AppState
    @State private var feed: [FeedPost]?
    @State private var text = ""
    @State private var busy = false
    @State private var reload = 0
    @State private var removeId: Int64?
    @State private var check: [String]?
    @State private var more: PublicProfile?
    @State private var shown = Set<Int64>()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Title("The Lounge").padding(.top, 10)
                HStack(spacing: 8) {
                    Chip("Posts", selected: !state.meetups) { state.meetups = false }
                    Chip("Meet-ups", selected: state.meetups) { state.meetups = true }
                }
                if state.meetups {
                    MeetupsPanel()
                } else {
                    posts
                }
                Spacer().frame(height: 16)
            }
            .padding(.horizontal, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .task(id: reload) { await load() }
        .wordCheck($check, post: true) { postNow() }
        .alert(L("Remove this post?"), isPresented: Binding(get: { removeId != nil }, set: { if !$0 { removeId = nil } })) {
            Button(L("Remove"), role: .destructive) {
                let id = removeId; removeId = nil
                Task { if let id { do { try await Api.deletePost(id); reload += 1 } catch { state.fail(error, "Not removed") } } }
            }
            Button(L("Keep it"), role: .cancel) { removeId = nil }
        }
        .moreMenu($more) { reload += 1 }
    }

    private func load() async {
        do { feed = try await Api.feed() } catch { state.fail(error, "Could not load the Lounge"); feed = feed ?? [] }
    }

    @ViewBuilder var posts: some View {
        Muted("Culture, events and conversation for the whole community. Be kind, be you. Moderators keep it a good space.")
        CardBox {
            Field(label: "Post to the Lounge", text: $text, hint: "\(text.count) / 600", maxLen: 600, multiline: true, minLines: 2)
            BigButton(busy ? "Posting…" : "Post", enabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !busy) {
                let hits = flaggedWords(text)
                if hits.isEmpty { postNow() } else { check = hits }
            }
        }
        if let f = feed {
            if f.isEmpty { Muted("Be the first to say hello.") }
            ForEach(f) { po in postCard(po) }
        } else {
            SkeletonRows(n: 3)
        }
    }

    @ViewBuilder func postCard(_ po: FeedPost) -> some View {
        let mine = po.mine == true
        let authorId = po.author.id ?? ""
        let author = PublicProfile.stub(id: authorId, name: po.author.displayName, community: po.author.community, photo: po.author.photo)
        CardBox {
            HStack(spacing: 10) {
                Avatar(url: po.author.photo, size: 40)
                Button { if !mine && !authorId.isEmpty { state.go(.profile(author, matchId: nil)) } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(po.author.displayName ?? "").font(Fonts.bold(17)).foregroundColor(mine ? Brand.text : Brand.pink)
                        Text([Lists.communityShort[po.author.community].map { L($0) }, L(ago(po.createdAt))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Fonts.small()).foregroundColor(Brand.muted)
                    }
                }
                .buttonStyle(.plain).disabled(mine || authorId.isEmpty)
                Spacer()
                if mine { LinkButton("Remove", color: Brand.muted) { removeId = po.id } }
                else if !authorId.isEmpty { KebabButton(name: po.author.displayName ?? "") { more = author } }
            }
            if !mine && !shown.contains(po.id) && !flaggedWords(po.body).isEmpty {
                Muted("Heads-up: this post has words from the safety list.")
                LinkButton("Show post") { shown.insert(po.id) }
            } else {
                Text(po.body).font(Fonts.body(17)).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    private func postNow() {
        busy = true
        Task {
            do { try await Api.post(text.trimmingCharacters(in: .whitespacesAndNewlines)); text = ""; reload += 1 }
            catch { state.fail(error, "Post failed") }
            busy = false
        }
    }
}
