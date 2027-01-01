import SwiftUI
import PhotosUI
import Supabase

// VIP photos (v52, Jay Dec 17 2026), same rules as the website and Android Vip.kt (supabase/050_vip_photos.sql):
// any photo except the main one can be made VIP. VIP photos leave the public profile and live in the private
// bucket "vip"; only the owner, people the owner allows, and moderators can open them. Anyone can ask to see
// them, without a match. The owner allows, says not now, or takes access away at any time (they are not told).

let vipGold = Color(red: 1, green: 0.83, blue: 0.42)

struct VipPhoto: Decodable, Hashable { var id: Int64 = 0; var path: String = ""; var url: String? }
struct MyVip: Decodable { var max: Int? = 6; var photos: [VipPhoto] = []; var allowed: Int? = 0; var pending: Int? = 0 }
struct VipStatus: Decodable { var count: Int = 0; var status: String = "none"; var photos: [VipPhoto] = [] }
struct VipAsk: Decodable, Identifiable, Hashable {
    var id: String = ""; var displayName: String = ""; var photo: String?; var community: String?
    var status: String = "pending"; var age: Int?; var city: String?
}

@MainActor
final class Vip: ObservableObject {
    static let shared = Vip()
    /// New requests not seen yet (counted on the Matches tab).
    @Published var unseen = 0

    private static var bucket: StorageFileApi { Api.client.storage.from("vip") }
    private static func text(_ d: Data) -> String? {
        let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return s.isEmpty || s == "null" ? nil : s
    }
    private static func sign(_ list: [VipPhoto]) async -> [VipPhoto] {
        var out: [VipPhoto] = []
        for var x in list { if let u = try? await bucket.createSignedURL(path: x.path, expiresIn: 3600) { x.url = u.absoluteString; out.append(x) } }
        return out
    }
    private static func fetch(_ url: String) async throws -> Data {
        guard let u = URL(string: url) else { throw ApiError(message: "That photo could not be opened.") }
        return try await URLSession.shared.data(from: u).0
    }
    static func mine() async throws -> MyVip {
        var v = try jsonIn.decode(MyVip.self, from: try await Api.rpcPublicData("my_vip", nil)); v.photos = await sign(v.photos); return v
    }
    static func status(_ owner: String) async throws -> VipStatus {
        var v = try jsonIn.decode(VipStatus.self, from: try await Api.rpcPublicData("vip_status", ["p_owner": .string(owner)])); v.photos = await sign(v.photos); return v
    }
    private static func upload(_ jpeg: Data) async throws -> String {
        guard let me = Api.uid else { throw ApiError(message: "Please sign in again") }
        let path = "\(me)/\(UUID().uuidString.lowercased()).jpg"
        try await bucket.upload(path, data: jpeg, options: FileOptions(contentType: "image/jpeg", upsert: false))
        return path
    }
    static func add(_ jpeg: Data) async throws {
        let path = try await upload(jpeg)
        do { _ = try await Api.rpcPublicData("vip_add", ["p_path": .string(path)]) } catch { _ = try? await bucket.remove(paths: [path]); throw error }
    }
    /// Move one of my public photos (never the main one: the database refuses it) into VIP.
    static func fromPublic(_ url: String) async throws {
        let path = try await upload(try await fetch(url))
        do { _ = try await Api.rpcPublicData("vip_add", ["p_path": .string(path), "p_from_url": .string(url)]) } catch { _ = try? await bucket.remove(paths: [path]); throw error }
        await Api.removePhoto(url)
    }
    /// Make a VIP photo public again (added at the end of my photos). Returns its new public address.
    static func makePublic(_ x: VipPhoto) async throws -> String {
        let signed = try await bucket.createSignedURL(path: x.path, expiresIn: 600)
        let url = try await Api.uploadPhoto(try await fetch(signed.absoluteString))
        do {
            if let old = text(try await Api.rpcPublicData("vip_make_public", ["p_id": .integer(Int(x.id)), "p_url": .string(url)])) { _ = try? await bucket.remove(paths: [old]) }
        } catch { await Api.removePhoto(url); throw error }
        return url
    }
    static func delete(_ id: Int64) async throws {
        if let old = text(try await Api.rpcPublicData("vip_delete", ["p_id": .integer(Int(id))])) { _ = try? await bucket.remove(paths: [old]) }
    }
    static func request(_ owner: String) async throws -> String { text(try await Api.rpcPublicData("vip_request", ["p_owner": .string(owner)])) ?? "pending" }
    static func requests() async throws -> [VipAsk] { try jsonIn.decode([VipAsk].self, from: try await Api.rpcPublicData("vip_requests", nil)) }
    static func answer(_ viewer: String, _ allow: Bool) async throws { _ = try await Api.rpcPublicData("vip_answer", ["p_viewer": .string(viewer), "p_allow": .bool(allow)]) }
    static func revoke(_ viewer: String) async throws { _ = try await Api.rpcPublicData("vip_revoke", ["p_viewer": .string(viewer)]) }
    func refreshUnseen() async {
        guard Api.uid != nil else { unseen = 0; return }
        if let d = try? await Api.rpcPublicData("vip_unseen", nil), let n = Int(Vip.text(d) ?? "0") { unseen = n }
    }
    func markSeen() async { _ = try? await Api.rpcPublicData("vip_mark_seen", nil); unseen = 0 }
    static func adminRemove(_ id: Int64) async throws {
        if let old = text(try await Api.rpcPublicData("admin_remove_vip_photo", ["p_id": .integer(Int(id)), "p_note": .string("")])) { _ = try? await bucket.remove(paths: [old]) }
    }
    /// Closing my account: delete my VIP files before the rows go.
    static func deleteMyFiles() async {
        if let d = try? await Api.rpcPublicData("my_vip_files", nil), let files = try? JSONDecoder().decode([String].self, from: d), !files.isEmpty {
            _ = try? await bucket.remove(paths: files)
        }
    }
}

struct VipLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        HStack(spacing: 6) { Image(systemName: "lock.fill"); Text(L(text)) }.font(Fonts.title()).foregroundColor(vipGold)
    }
}

/// The small "VIP" button on a public photo (never on the main one).
struct VipPhotoButton: View {
    let url: String
    @Binding var photos: [String]
    var onMoved: () -> Void = {}
    @State private var busy = false
    var body: some View {
        Button {
            guard photos.first != url else { return }
            busy = true
            Task {
                do { try await Vip.fromPublic(url); photos.removeAll { $0 == url }; await AppState.shared.reloadMe(); AppState.shared.toast("Moved to your VIP photos. Only people you allow can see it.") }
                catch { AppState.shared.fail(error, "Not moved") }
                busy = false; onMoved()
            }
        } label: {
            HStack(spacing: 4) { Image(systemName: "lock.fill"); if busy { ProgressView().controlSize(.mini).tint(vipGold) }; Text(busy ? L("Moving…") : "VIP") }
                .font(Fonts.smallBold(12)).foregroundColor(vipGold).padding(.horizontal, 10).frame(minHeight: 34)
                .background(Capsule().fill(Color.black.opacity(0.72))).overlay(Capsule().stroke(vipGold.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain).disabled(busy).accessibilityLabel(L("Make this photo VIP (private)"))
    }
}

/// Edit profile, Photos part: my VIP photos (add, make public, delete).
struct VipEditSection: View {
    @Binding var photos: [String]
    var reloadKey: Int
    @EnvironmentObject var state: AppState
    @State private var v: MyVip?
    @State private var busy = false
    @State private var sure: Int64?
    @State private var moving: Int64?   // the tile being moved or deleted: shows "Moving…" at once
    @State private var pick: [PhotosPickerItem] = []
    @State private var reload = 0
    var body: some View {
        Group {
            if let x = v {
                VStack(alignment: .leading, spacing: 8) {
                    VipLabel("VIP photos (private)")
                    Text(L("Only people you allow can see these. Anyone can ask, even without a match. Your main photo is always public.") + " " + L("Up to \(x.max ?? 6) VIP photos."))
                        .font(Fonts.body()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(x.photos, id: \.id) { p in cell(p) }
                        if x.photos.count < (x.max ?? 6) {
                            PhotosPicker(selection: $pick, maxSelectionCount: 1, matching: .images) {
                                ZStack { RoundedRectangle(cornerRadius: 14).fill(Brand.card)
                                    if busy { ProgressView().tint(vipGold) } else { Image(systemName: "plus").font(.system(size: 26, weight: .semibold)).foregroundColor(vipGold) } }
                                .aspectRatio(0.75, contentMode: .fit)
                            }
                            .disabled(busy).accessibilityLabel(L("Add a VIP photo"))
                        }
                    }
                    LinkButton("Who can see my VIP photos" + ((x.pending ?? 0) > 0 ? " · " + L("\(x.pending ?? 0) waiting") : ""), color: vipGold) { state.go(.vipAccess) }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18).fill(vipGold.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(vipGold.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .padding(.top, 14)
            }
        }
        .task(id: "\(reload)-\(reloadKey)") { do { v = try await Vip.mine() } catch { Api.logError("\(error)", "VIP photos not loaded"); v = MyVip() } }
        .onChange(of: pick) { items in
            guard let item = items.first else { return }
            pick = []; busy = true
            Task {
                do { guard let data = try await item.loadTransferable(type: Data.self) else { busy = false; return }
                     try await Vip.add(try shrinkPhoto(data)); state.toast("VIP photo added. Only people you allow can see it.") }
                catch { state.fail(error, "Photo not uploaded") }
                busy = false; reload += 1
            }
        }
    }
    @ViewBuilder private func cell(_ p: VipPhoto) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Brand.card)
            RemoteImage(url: p.url).clipShape(RoundedRectangle(cornerRadius: 14)).opacity(moving == p.id ? 0.45 : 1).accessibilityLabel(L("VIP photo"))
            VStack {
                HStack { Spacer()
                    Button {
                        if sure != p.id { sure = p.id; state.toast("Tap × again to delete this VIP photo for good."); return }
                        busy = true; moving = p.id
                        Task { do { try await Vip.delete(p.id); v?.photos.removeAll { $0.id == p.id }; state.toast("VIP photo deleted") } catch { state.fail(error, "Not deleted") }; busy = false; moving = nil; sure = nil; reload += 1 }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                            .frame(width: 30, height: 30).background(SwiftUI.Circle().fill(sure == p.id ? Color(red: 0.7, green: 0.07, blue: 0.25) : Brand.bg.opacity(0.8))).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).disabled(busy).accessibilityLabel(L("Delete this VIP photo"))
                }
                Spacer()
                Button {
                    if photos.count >= 4 { state.toast("You already have 4 public photos. Remove one first."); return }
                    busy = true; moving = p.id
                    Task {
                        do { let u = try await Vip.makePublic(p); if !photos.contains(u) { photos.append(u) }; v?.photos.removeAll { $0.id == p.id }; state.toast("This photo is public again."); await state.reloadMe() }
                        catch { state.fail(error, "Not moved") }
                        busy = false; moving = nil; reload += 1
                    }
                } label: {
                    HStack(spacing: 4) { if moving == p.id { ProgressView().controlSize(.mini).tint(.white) }; Text(L(moving == p.id ? "Moving…" : "Make public")) }.font(Fonts.smallBold(12)).foregroundColor(.white).padding(.horizontal, 10).frame(minHeight: 34)
                        .background(Capsule().fill(Color.black.opacity(0.72)))
                }
                .buttonStyle(.plain).disabled(busy).padding(.bottom, 6)
            }
        }
        .aspectRatio(0.75, contentMode: .fit)
    }
}

/// Someone's full profile: locked tiles + "Ask to see", or the photos when allowed (always for the owner and admins).
struct VipProfileSection: View {
    let p: PublicProfile
    @EnvironmentObject var state: AppState
    @State private var v: VipStatus?
    @State private var reload = 0
    @State private var box: LightboxStart?
    @State private var busy = false
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    var body: some View {
        Group {
            if let x = v, x.count > 0 {
                CardBox {
                    VipLabel("VIP photos (\(x.count))")
                    if !x.photos.isEmpty {
                        if x.status == "own" { Muted("Only people you allow can see these.") }
                        else if x.status == "allowed" { Text(L("Shared with you by") + " " + p.displayName + ".").font(Fonts.body()).foregroundColor(Brand.muted) }
                        else { Muted("Admin view: members see these only if the owner allows.") }
                        LazyVGrid(columns: cols, spacing: 8) {
                            ForEach(Array(x.photos.enumerated()), id: \.offset) { k, ph in
                                VStack(spacing: 6) {
                                    Button { box = LightboxStart(id: k) } label: {
                                        RemoteImage(url: ph.url).aspectRatio(0.8, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain).accessibilityLabel(L("Open VIP photo \(k + 1)"))
                                    if state.me?.admin == true && x.status != "own" {
                                        LinkButton("Remove this photo", color: Brand.muted) {
                                            busy = true
                                            Task { do { try await Vip.adminRemove(ph.id); state.toast("Photo removed. The member has been asked for a new one.") } catch { state.fail(error, "Not removed") }; busy = false; reload += 1 }
                                        }
                                    }
                                }
                            }
                        }
                        if x.status == "own" { LinkButton("Requests and access", color: vipGold) { state.go(.vipAccess) } }
                    } else {
                        Text(p.displayName + " " + L("keeps these photos for people they choose. You do not need to be a match to ask.")).font(Fonts.body()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true)
                        LazyVGrid(columns: cols, spacing: 8) {
                            ForEach(0..<min(x.count, 6), id: \.self) { _ in
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Brand.pinkFill.opacity(0.35), Color(red: 0.16, green: 0.08, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    Image(systemName: "lock.fill").font(.system(size: 24)).foregroundColor(vipGold)
                                }
                                .aspectRatio(0.8, contentMode: .fit).overlay(RoundedRectangle(cornerRadius: 12).stroke(vipGold.opacity(0.3), lineWidth: 1))
                                .accessibilityHidden(true)
                            }
                        }
                        if x.status == "pending" {
                            Text(L("Request sent.") + " " + p.displayName + " " + L("decides who sees them.")).font(Fonts.body()).foregroundColor(Brand.muted)
                        } else {
                            SoftButton("Ask to see VIP photos", enabled: !busy) {
                                busy = true
                                Task {
                                    do { let st = try await Vip.request(p.id); state.toast(st == "allowed" ? "You can already see these." : "Request sent. You will see the photos here if they say yes.") }
                                    catch { state.fail(error, "Request not sent") }
                                    busy = false; reload += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(p.id)-\(reload)") { do { v = try await Vip.status(p.id) } catch { Api.logError("\(error)", "VIP status not loaded") } }
        .fullScreenCover(item: $box) { s in Lightbox(photos: (v?.photos ?? []).compactMap { $0.url }, name: p.displayName, i: s.id) { box = nil } }
    }
}

/// Me: short summary with links.
struct VipCard: View {
    @EnvironmentObject var state: AppState
    @State private var v: MyVip?
    var body: some View {
        CardBox {
            VipLabel("VIP photos")
            if let x = v {
                let n = x.photos.count
                Text((n > 0 ? L("You have \(n) VIP \(n == 1 ? "photo" : "photos"). \(x.allowed ?? 0) can see them.") : L("Keep some photos private and choose who sees them. Tap VIP on any photo except your main one."))
                     + ((x.pending ?? 0) > 0 ? " " + L("\(x.pending ?? 0) waiting") : ""))
                    .font(Fonts.body()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if n > 0 { SoftButton("Manage VIP photos") { state.go(.editProfile) } } else { SoftButton("Add VIP photos") { state.go(.editProfile) } }
                    SoftButton("Requests and access") { state.go(.vipAccess) }
                }
            } else { Muted("Loading…") }
        }
        .task { do { v = try await Vip.mine() } catch { Api.logError("\(error)", "VIP photos not loaded") } }
    }
}

/// Matches: people waiting for an answer.
struct VipAskBanner: View {
    var reloadKey: Int
    @EnvironmentObject var state: AppState
    @State private var pend: [VipAsk] = []
    var body: some View {
        Group {
            if !pend.isEmpty {
                Button { state.go(.vipAccess) } label: {
                    HStack(spacing: 10) {
                        HStack(spacing: -10) { ForEach(pend.prefix(3)) { r in Avatar(url: r.photo, size: 40) } }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L(pend.count == 1 ? "1 person asked to see your VIP photos" : "\(pend.count) people asked to see your VIP photos")).font(Fonts.bold()).foregroundColor(Brand.text)
                            Muted("Tap to say yes or not now.")
                        }
                        Spacer()
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 18).fill(Brand.card)).overlay(RoundedRectangle(cornerRadius: 18).stroke(vipGold.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: reloadKey) { pend = ((try? await Vip.requests()) ?? []).filter { $0.status == "pending" } }
    }
}

/// Who asked and who can see my VIP photos.
struct VipAccessScreen: View {
    @EnvironmentObject var state: AppState
    @State private var list: [VipAsk]?
    @State private var mine: MyVip?
    @State private var reload = 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BackButton()
                HStack(spacing: 8) { Image(systemName: "lock.fill").foregroundColor(vipGold); Title("VIP photos") }
                Muted("Your VIP photos are private. Only people you allow can see them. Anyone can ask, even without a match. You can take access away at any time, and they are not told.")
                if let m = mine, m.photos.isEmpty {
                    CardBox {
                        Muted("You have no VIP photos yet. Open Edit profile, then tap VIP on any photo except your main one, or add a new VIP photo.")
                        BigButton("Add VIP photos") { state.go(.editProfile) }
                    }
                } else { SoftButton("Manage VIP photos") { state.go(.editProfile) } }
                if let l = list {
                    let pend = l.filter { $0.status == "pending" }, ok = l.filter { $0.status == "allowed" }
                    SectionLine(pend.isEmpty ? "Asking to see them" : L("Asking to see them") + " (\(pend.count))")
                    if pend.isEmpty { Muted("No requests right now. When someone asks, they show up here and on Matches.") }
                    ForEach(pend) { r in row(r) {
                        BigButton("Allow") { act({ try await Vip.answer(r.id, true) }, "Allowed. They can see your VIP photos now.") }
                        SoftButton("Not now") { act({ try await Vip.answer(r.id, false) }, "Done. They are not told.") }
                    } }
                    SectionLine(ok.isEmpty ? "Can see them" : L("Can see them") + " (\(ok.count))")
                    if ok.isEmpty { Muted("Nobody yet.") }
                    ForEach(ok) { r in row(r) { SoftButton("Remove access") { act({ try await Vip.revoke(r.id) }, "Access removed. They are not told.") } } }
                } else { SkeletonRows() }
            }
            .padding(16)
        }
        .background(Brand.bg)
        .task(id: reload) {
            do { list = try await Vip.requests() } catch { state.fail(error, "Could not load"); list = list ?? [] }
            mine = try? await Vip.mine()
            await Vip.shared.markSeen()
        }
    }
    private func act(_ what: @escaping () async throws -> Void, _ msg: String) {
        Task { do { try await what(); state.toast(msg) } catch { state.fail(error, "Not saved") }; reload += 1 }
    }
    @ViewBuilder private func row<B: View>(_ r: VipAsk, @ViewBuilder _ buttons: () -> B) -> some View {
        CardBox {
            Button {
                var p = PublicProfile(); p.id = r.id; p.displayName = r.displayName; p.photos = r.photo.map { [$0] }
                state.go(.profile(p, matchId: nil))
            } label: {
                HStack(spacing: 12) {
                    Avatar(url: r.photo, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.displayName + (r.age.map { ", \($0)" } ?? "")).font(Fonts.bold()).foregroundColor(Brand.text)
                        Text([Lists.communityShort[r.community].map { L($0) }, r.city].compactMap { $0 }.joined(separator: " · ")).font(Fonts.small()).foregroundColor(Brand.muted)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) { buttons() }
        }
    }
}
