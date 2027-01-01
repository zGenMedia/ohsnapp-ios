import SwiftUI
import PhotosUI
import Supabase
import UIKit

// v62: the photo check (Verified badge), password, sign out everywhere and recent sign-ins, same as Me on the website.

struct VerifyLatest: Decodable { var status: String?; var pose: String? }
struct VerifyState: Decodable { var verified: Bool?; var latest: VerifyLatest? }
struct VerifyStart: Decodable { var pose: String }
struct SignInRow: Decodable { var at: String; var ip: String?; var userAgent: String?; var thisDevice: Bool? }

enum AccountSafety {
    static func verification() async throws -> VerifyState { try await Api.rpcPublic("my_verification", nil, as: VerifyState.self) }
    static func startCheck() async throws -> String { try await Api.rpcPublic("start_verification", ["p_consent": .bool(true)], as: VerifyStart.self).pose }
    static func sendCheck(_ jpeg: Data) async throws {
        guard let id = Api.uid else { throw ApiError(message: L("Please sign in again")) }
        let path = "\(id)/\(UUID().uuidString.lowercased()).jpg"
        try await Api.client.storage.from("verify").upload(path, data: jpeg, options: FileOptions(contentType: "image/jpeg", upsert: false))
        do { _ = try await Api.rpcPublicData("submit_verification", ["p_path": .string(path)]) }
        catch { _ = try? await Api.client.storage.from("verify").remove(paths: [path]); throw error }
    }
    static func changePassword(_ pw: String) async throws { _ = try await Api.client.auth.update(user: UserAttributes(password: pw)) }
    static func signIns() async throws -> [SignInRow] { try await Api.rpcPublic("my_signins", nil, as: [SignInRow].self) }

    /// Same names as the website: "Chrome · Windows", "Oh Snapp iPhone app".
    static func device(_ ua: String?) -> String {
        let u = ua ?? ""
        func has(_ re: String) -> Bool { u.range(of: re, options: .regularExpression) != nil }
        if u.isEmpty { return L("Device not recorded") }
        if has("(?i)ktor|okhttp|supabase-kt|ohsnapp-android") { return L("Oh Snapp Android app") }
        if has("CFNetwork|supabase-swift") { return L("Oh Snapp iPhone app") }
        let systems = [("iPhone", "iPhone"), ("iPad", "iPad"), ("Android", "Android"), ("CrOS", "Chromebook"), ("Windows", "Windows"), ("Macintosh|Mac OS X", "Mac"), ("Linux", "Linux")]
        let browsers = [("FBAN|FBAV|FB_IAB", "Facebook"), ("Instagram", "Instagram"), ("EdgA?/|EdgiOS", "Edge"), ("OPR/|Opera", "Opera"), ("SamsungBrowser", "Samsung Internet"),
                        ("FxiOS|Firefox/", "Firefox"), ("CriOS|Chrome/", "Chrome"), ("Safari/", "Safari")]
        let found = [browsers, systems].compactMap { list in list.first { has($0.0) }?.1 }
        return found.isEmpty ? L("Other device") : found.joined(separator: " · ")
    }
}

/// Approximate place of an address, from the same files the website uses (no outside service sees the address).
@MainActor
enum GeoPlace {
    private struct Block: Decodable { let s: String; let i: [Int]; let l: [String] }
    private struct Index: Decodable { let v: String; let four: [String]; let six: [String]; enum CodingKeys: String, CodingKey { case v, four = "4", six = "6" } }
    private static var index: Index?

    private static func load<T: Decodable>(_ path: String, as t: T.Type) async throws -> T {
        guard let url = URL(string: Config.siteURL + "geo/" + path) else { throw URLError(.badURL) }
        let (d, r) = try await URLSession.shared.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: d)
    }
    private static func last(_ a: [UInt64], _ x: UInt64) -> Int? {
        var lo = 0, hi = a.count - 1; var ans: Int?
        while lo <= hi { let mid = (lo + hi) / 2; if a[mid] <= x { ans = mid; lo = mid + 1 } else { hi = mid - 1 } }
        return ans
    }
    /// IPv4: the whole number. IPv6: its /64 network (the first 8 bytes).
    private static func number(_ ip: String) -> (six: Bool, value: UInt64)? {
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 { return (false, UInt64(UInt32(bigEndian: v4.s_addr))) }
        if inet_pton(AF_INET6, ip, &v6) == 1 { return (true, withUnsafeBytes(of: &v6) { $0.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } }) }
        return nil
    }
    static func of(_ ip: String) async throws -> String? {
        guard let n = number(ip) else { return nil }
        let idx: Index
        if let i = index { idx = i } else { idx = try await load("index.json", as: Index.self); index = idx }
        let starts = (n.six ? idx.six : idx.four).map { UInt64($0, radix: 16) ?? 0 }
        guard let k = last(starts, n.value) else { return nil }
        let b = try await load("\(idx.v)/\(n.six ? "6" : "4")/\(k).json", as: Block.self)
        var at: UInt64 = 0
        let inner = b.s.split(separator: ",", omittingEmptySubsequences: false).map { h -> UInt64 in at = at &+ (UInt64(h, radix: 16) ?? 0); return at }
        guard let j = last(inner, n.value - starts[k]), j < b.i.count, b.i[j] >= 0, b.i[j] < b.l.count else { return nil }
        let p = b.l[b.i[j]].split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let cc = p.first, !cc.isEmpty, cc != "ZZ" else { return nil }
        let country = Fr.shared.locale.localizedString(forRegionCode: cc) ?? cc
        return [p.count > 2 ? p[2] : "", p.count > 1 ? p[1] : "", country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Me: photo check for the Verified badge.
struct VerifyCard: View {
    @State private var v: VerifyState?
    @State private var bad = false
    @State private var open = false
    @State private var reload = 0
    var body: some View {
        CardBox {
            if let s = v {
                let st = s.latest?.status
                if s.verified == true {
                    Text(L("✓ Verified")).font(Fonts.title()).foregroundColor(Brand.good)
                    Muted("A moderator checked your photo. Your profile shows the Verified badge.")
                } else if st == "submitted" {
                    heading("Photo check sent")
                    Muted("A moderator will compare it with your profile photos, usually within a day or two. The photo is deleted as soon as they decide.")
                } else {
                    heading("Get verified")
                    Muted(st == "retry" ? "The last photo was hard to compare with your profile photos. Try again in good light, with your face and the pose clearly visible."
                          : "Show members you are who your photos say. Take one photo doing a simple pose and a moderator compares it with your profile photos.")
                    BigButton("Start photo check") { open = true }
                }
            } else {
                heading("Get verified")
                Muted(bad ? "Could not load" : "Loading…")
                if bad { SoftButton("Try again") { reload += 1 } }
            }
        }
        .task(id: reload) {
            do { v = try await AccountSafety.verification(); bad = false } catch { bad = true; Api.logError("\(error)", "photo check not loaded") }
        }
        .sheet(isPresented: $open) { VerifySheet(close: { open = false }, sent: { open = false; reload += 1 }).environmentObject(AppState.shared) }
    }
    private func heading(_ t: String) -> some View { Text(L(t)).font(Fonts.title()).foregroundColor(Brand.text) }
}

private struct VerifySheet: View {
    let close: () -> Void
    let sent: () -> Void
    @EnvironmentObject var state: AppState
    @State private var agree = false
    @State private var tried = false
    @State private var pose: String?
    @State private var busy = false
    @State private var camera = false
    @State private var pick: PhotosPickerItem?
    @State private var note: String?

    var body: some View {
        SheetFrame(pose == nil ? "Photo check" : "Your pose", confirm: pose == nil ? "Show me my pose" : nil, confirmEnabled: !busy,
                   cancel: pose == nil ? "Not now" : "Cancel", onConfirm: { start() }, close: { if !busy { close() } }) {
            if let p = pose {
                Text(L(p)).font(Fonts.title()).foregroundColor(Brand.text)
                Muted("Take a clear photo of your face doing this pose, in good light.")
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    BigButton(busy ? "Sending…" : "Take a photo", enabled: !busy) { camera = true }
                }
                PhotosPicker(selection: $pick, matching: .images) {
                    Text(L("Choose a photo")).font(Fonts.bold()).foregroundColor(Brand.text).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(Brand.card2))
                }
                .disabled(busy)
            } else {
                Muted("How it works: you take one photo doing the pose we show you. A real moderator compares it by eye with your profile photos. We do not use face-recognition software, and the photo is never shown to members. It is deleted as soon as the moderator decides, and at the latest after 30 days.")
                CheckRow($agree, error: tried && !agree) {
                    Para("I agree that Oh Snapp's moderators may view this photo only to confirm my profile photos are of me.")
                }
            }
            if let n = note { Text(L(n)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
        .fullScreenCover(isPresented: $camera) { SelfieCamera { data in camera = false; if let data { send(data) } }.ignoresSafeArea() }
        .onChange(of: pick) { item in
            guard let item else { return }
            pick = nil
            Task {
                if let d = try? await item.loadTransferable(type: Data.self) { send(d) }
                else { note = "This photo could not be opened. Try another one." }
            }
        }
    }
    private func start() {
        tried = true; note = nil
        guard agree else { note = "Tick the box to agree to the photo check first"; return }
        busy = true
        Task {
            do { pose = try await AccountSafety.startCheck() } catch { note = "Photo check could not start"; Api.logError("\(error)", "photo check not started") }
            busy = false
        }
    }
    private func send(_ data: Data) {
        busy = true; note = nil
        Task {
            do { try await AccountSafety.sendCheck(try shrinkPhoto(data)); busy = false; state.toast("Sent. A moderator will take a look."); sent() }
            catch { busy = false; note = "Photo check not sent"; Api.logError("\(error)", "photo check not sent") }
        }
    }
}

/// The phone's own camera, front side first.
private struct SelfieCamera: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.front) { c.cameraDevice = .front }
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(_ d: @escaping (Data?) -> Void) { done = d }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

/// Me: password, sign out on every device, and my last 10 sign-ins.
struct SecurityCard: View {
    @EnvironmentObject var state: AppState
    @State private var rows: [SignInRow]?
    @State private var bad = false
    @State private var places: [String: String] = [:]
    @State private var pwOpen = false
    @State private var outAsk = false
    var body: some View {
        CardBox {
            Text(L("Sign-in and security")).font(Fonts.title()).foregroundColor(Brand.text)
            SoftButton("Change password", full: true) { pwOpen = true }
            SoftButton("Sign out on all devices", full: true) { outAsk = true }
            Text(L("Recent sign-ins")).font(Fonts.bold()).foregroundColor(Brand.text).padding(.top, 8)
            if let l = rows {
                if l.isEmpty { Muted("None recorded yet.") } else {
                    ForEach(Array(l.enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AccountSafety.device(r.userAgent) + (r.thisDevice == true ? " · " + L("This device") : "")).font(Fonts.bold()).foregroundColor(Brand.text)
                            Text(shortDate(r.at) + " · " + place(r.ip)).font(Fonts.body()).foregroundColor(Brand.muted)
                        }
                    }
                    Muted("Places are approximate. Don't recognize one? Change your password, then sign out on all devices.")
                    LinkButton("IP Geolocation by DB-IP") { openLink("https://db-ip.com") }
                }
            } else { Muted(bad ? "Could not load" : "Loading…") }
        }
        .task { await load() }
        .sheet(isPresented: $pwOpen) { PasswordSheet { pwOpen = false }.environmentObject(state) }
        .alert(L("Sign out on all devices"), isPresented: $outAsk) {
            Button(L("Sign out"), role: .destructive) { everywhere() }
            Button(L("Stay"), role: .cancel) {}
        } message: { Text(L("You can sign back in any time with your email and password.")) }
    }
    private func place(_ ip: String?) -> String { ip.map { places[$0] ?? L("Finding the place…") } ?? L("Place unknown") }
    private func load() async {
        guard rows == nil else { return }
        do { rows = try await AccountSafety.signIns() } catch { bad = true; Api.logError("\(error)", "sign-ins not loaded"); return }
        for ip in Set((rows ?? []).compactMap { $0.ip }) {
            do { places[ip] = try await GeoPlace.of(ip) ?? L("Place unknown") } catch { places[ip] = L("Place not available right now") }
        }
    }
    private func everywhere() {
        Task {
            do { await Push.shared.forget(); try await Api.client.auth.signOut(scope: .global); await state.signOut(); state.toast("You are signed out on all your devices") }
            catch { state.fail(error, "Could not sign out everywhere") }
        }
    }
}

private struct PasswordSheet: View {
    let close: () -> Void
    @EnvironmentObject var state: AppState
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var tried = false
    @State private var busy = false
    @State private var err: String?
    var body: some View {
        SheetFrame("Change password", confirm: "Save password", confirmEnabled: !busy, onConfirm: { save() }, close: { if !busy { close() } }) {
            Field(label: "New password", text: $pw, hint: "At least 8 characters.", error: tried && pw.count < 8 ? "Use at least 8 characters" : nil,
                  secure: true, maxLen: 72, contentType: .newPassword)
            Field(label: "Type it again", text: $pw2, error: tried && pw2 != pw ? "The two passwords are not the same" : nil,
                  secure: true, maxLen: 72, contentType: .newPassword)
            if let e = err { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
    }
    private func save() {
        tried = true; err = nil
        guard pw.count >= 8, pw == pw2 else { return }
        busy = true
        Task {
            do { try await AccountSafety.changePassword(pw); busy = false; state.toast("Password updated"); close() }
            catch { busy = false; err = friendly(error) }
        }
    }
}
