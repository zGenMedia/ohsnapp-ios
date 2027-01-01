import Foundation
import UIKit
import Supabase

/// Reads replies: snake_case columns become camelCase properties.
let jsonIn: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

typealias Row = [String: AnyJSON]

extension AnyJSON {
    static func str(_ s: String?) -> AnyJSON { s.map { .string($0) } ?? .null }
    static func int(_ i: Int?) -> AnyJSON { i.map { .integer($0) } ?? .null }
    static func dbl(_ d: Double?) -> AnyJSON { d.map { .double($0) } ?? .null }
    static func list(_ a: [String]) -> AnyJSON { .array(a.map { .string($0) }) }
}

struct ApiError: LocalizedError { let message: String; var errorDescription: String? { message } }

/// Everything the app reads or writes goes through here, to the same Supabase project the website uses.
enum Api {
    static let client = SupabaseClient(
        supabaseURL: Config.supabaseURL, supabaseKey: Config.supabaseKey,
        options: SupabaseClientOptions(auth: .init(emitLocalSessionAsInitialSession: true))
    )

    /// Waits for the saved sign-in (refreshing it if needed). Nil when signed out or the sign-in has ended.
    static func ready() async { _ = try? await client.auth.session }
    static var uid: String? { client.auth.currentUser?.id.uuidString.lowercased() }
    static var email: String? { client.auth.currentUser?.email }

    // MARK: helpers
    private static func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T { try jsonIn.decode(T.self, from: data) }
    /// The raw reply body of a query.
    private static func raw(_ b: PostgrestBuilder) async throws -> Data {
        let r: PostgrestResponse<Void> = try await b.execute()
        return r.data
    }
    private static func rpcData(_ fn: String, _ params: Row? = nil) async throws -> Data {
        if let params { return try await raw(try client.rpc(fn, params: params)) }
        return try await raw(try client.rpc(fn))
    }
    private static func rpc<T: Decodable>(_ fn: String, _ params: Row? = nil, as t: T.Type) async throws -> T {
        try decode(T.self, try await rpcData(fn, params))
    }
    /// For features kept in their own files (Alerts.swift).
    static func rpcPublic<T: Decodable>(_ fn: String, _ params: Row?, as t: T.Type) async throws -> T { try await rpc(fn, params, as: t) }
    static func rpcPublicData(_ fn: String, _ params: Row?) async throws -> Data { try await rpcData(fn, params) }
    /// Text of a reply that may be null (e.g. a match id).
    private static func scalar(_ data: Data) -> String? {
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "null" { return nil }
        return (try? JSONDecoder().decode(String.self, from: data)) ?? s.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    private static func me() throws -> String { guard let u = uid else { throw ApiError(message: "Please sign in again") }; return u }

    // MARK: account
    /// True when the account is ready (signed in), false when an email confirmation is needed first.
    /// captcha: the one-time token from the "I am human" check (Cloudflare Turnstile).
    static func signUp(email: String, password: String, captcha: String?) async throws -> Bool {
        let r = try await client.auth.signUp(email: email, password: password, captchaToken: captcha)
        return r.session != nil
    }
    static func signIn(email: String, password: String, captcha: String?) async throws {
        _ = try await client.auth.signIn(email: email, password: password, captchaToken: captcha)
    }
    static func signOut() async { try? await client.auth.signOut() }
    static func resetPassword(email: String, captcha: String?) async throws {
        try await client.auth.resetPasswordForEmail(email, redirectTo: URL(string: Config.siteURL + "#reset"), captchaToken: captcha)
    }

    // MARK: my profile
    static func myProfile() async throws -> MyProfile? {
        guard let id = uid else { return nil }
        let d = try await raw(client.from("profiles").select().eq("id", value: id).limit(1))
        return try decode([MyProfile].self, d).first
    }
    static func saveProfile(_ row: Row, isNew: Bool) async throws {
        let id = try me()
        if isNew { var r = row; r["id"] = .string(id); try await client.from("profiles").insert(r).execute() }
        else { try await client.from("profiles").update(row).eq("id", value: id).execute() }
    }
    static func updateSettings(_ patch: Row) async throws {
        guard let id = uid else { return }
        try await client.from("profiles").update(patch).eq("id", value: id).execute()
    }
    static func uploadPhoto(_ jpeg: Data) async throws -> String {
        let path = "\(try me())/\(UUID().uuidString.lowercased()).jpg"
        try await client.storage.from("photos").upload(path, data: jpeg, options: FileOptions(contentType: "image/jpeg", upsert: false))
        return try client.storage.from("photos").getPublicURL(path: path).absoluteString
    }
    static func removePhoto(_ url: String) async {
        guard let r = url.range(of: "/object/public/photos/") else { return }
        let path = String(url[r.upperBound...]).removingPercentEncoding ?? String(url[r.upperBound...])
        _ = try? await client.storage.from("photos").remove(paths: [path])
    }
    static func deleteAccount(photos: [String]) async throws {
        for p in photos { await removePhoto(p) }
        await Vip.deleteMyFiles()
        // View-once photos I sent that are still stored.
        if let d = try? await rpcData("my_snap_files"), let files = try? JSONDecoder().decode([String].self, from: d), !files.isEmpty {
            _ = try? await client.storage.from("snaps").remove(paths: files)
        }
        if let id = uid, let files = try? await client.storage.from("verify").list(path: id), !files.isEmpty {
            _ = try? await client.storage.from("verify").remove(paths: files.map { "\(id)/\($0.name)" })
        }
        _ = try await rpcData("delete_my_account")
        await signOut()
    }
    /// Everything we hold about me, as JSON text (adds quiz answers and profile views, like the website).
    static func exportData() async throws -> String {
        let base = try await rpcData("export_my_data")
        let gifts = try? await rpcData("export_my_gifts")
        guard let extra = try? await rpcData("export_my_engagement"),
              var a = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let b = try? JSONSerialization.jsonObject(with: extra) as? [String: Any] else {
            return String(decoding: base, as: UTF8.self)
        }
        a.merge(b) { x, _ in x }
        if let gifts, let g = try? JSONSerialization.jsonObject(with: gifts) as? [String: Any] { a.merge(g) { x, _ in x } }
        let out = (try? JSONSerialization.data(withJSONObject: a, options: [.prettyPrinted, .sortedKeys])) ?? base
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: site
    static func siteStatus() async throws -> SiteStatus { try await rpc("site_status", as: SiteStatus.self) }
    static func countryStatus(_ country: String) async throws -> CountryStatus {
        try await rpc("country_status", ["p_country": .string(country)], as: CountryStatus.self)
    }
    static func touch() async { _ = try? await rpcData("touch_active") }
    static func claimInvite(_ code: String) async { _ = try? await rpcData("claim_invite", ["p_code": .string(code)]) }
    static func circle() async throws -> InviteCircle { try await rpc("my_circle", as: InviteCircle.self) }
    /// Same crash and error log the website uses (client_errors table). No member text is sent.
    static func logError(_ message: String, _ where_: String) {
        Task.detached {
            _ = try? await rpcData("log_client_error", [
                "p_message": .string(String(message.prefix(500))), "p_source": .string(String(where_.prefix(300))),
                "p_page": "ios", "p_agent": .string("OhSnapp iOS \(Config.version) (\(UIDevice.current.systemVersion), \(deviceModel()))"),
            ])
        }
    }

    // MARK: discover
    /// again = true: a second look at people I passed on or saved, the ones I saw longest ago first.
    static func discover(sameCity: Bool, again: Bool = false) async throws -> [PublicProfile] {
        try await rpc("discover", ["p_limit": 20, "p_same_city": .bool(sameCity), "p_again": .bool(again)], as: [PublicProfile].self)
    }
    /// Nearby board (v44): people in an area (nil = my own area), km 0 = anywhere, 24 at a time.
    /// at = when the board was opened (034): the online / today / yesterday order stays put until Refresh.
    static func board(lat: Double?, lng: Double?, city: String?, km: Int, offset: Int, at: String? = nil) async throws -> [PublicProfile] {
        try await rpc("board_near", ["p_lat": .dbl(lat), "p_lng": .dbl(lng), "p_city": .str(city), "p_km": .integer(km), "p_offset": .integer(offset), "p_limit": 24, "p_at": .str(at)], as: [PublicProfile].self)
    }
    static func likeStatus() async throws -> LikeStatus { try await rpc("like_status", as: LikeStatus.self) }
    /// like / pass / save. Returns the match id when it is a match.
    static func swipe(_ target: String, _ kind: String) async throws -> String? {
        scalar(try await rpcData("swipe", ["p_target": .string(target), "p_kind": .string(kind)]))
    }
    /// People who liked me and are waiting for my answer.
    static func whoLikesMe() async throws -> [PublicProfile] { try await rpc("who_likes_me", as: [PublicProfile].self) }
    /// Everyone who likes me, matches and people I already answered too (the list behind the likes number).
    static func myLikes(_ offset: Int = 0, limit: Int = 60) async throws -> [PublicProfile] {
        try await rpc("my_likes", ["p_limit": .integer(limit), "p_offset": .integer(offset)], as: [PublicProfile].self)
    }
    /// One full profile plus where I stand with them. Nil when not available.
    static func profileView(_ id: String) async throws -> PublicProfile? {
        let d = try await rpcData("profile_view", ["p_id": .string(id)])
        if scalar(d) == nil { return nil }
        return try decode(PublicProfile.self, d)
    }
    static func undoPass(_ target: String) async throws { _ = try await rpcData("undo_pass", ["p_target": .string(target)]) }
    static func mySwipes(_ kind: String) async throws -> [SwipeRow] {
        try await rpc("my_swipes", ["p_kind": .string(kind), "p_limit": 50], as: [SwipeRow].self)
    }

    // MARK: matches & chat
    static func matches() async throws -> [MatchRow] { try await rpc("my_matches", as: [MatchRow].self) }
    static func messages(_ matchId: String) async throws -> [Message] {
        // Newest 500, shown oldest first (same as the website).
        let d = try await raw(client.from("messages").select().eq("match_id", value: matchId).order("created_at", ascending: false).limit(500))
        return try decode([Message].self, d).reversed()
    }
    static func send(_ matchId: String, _ body: String, replyTo: Int64? = nil) async throws {
        var row: Row = ["match_id": .string(matchId), "sender": .string(try me()), "body": .string(body)]
        if let replyTo { row["reply_to"] = .integer(Int(replyTo)) }
        try await client.from("messages").insert(row).execute()
    }
    // MARK: v37 chat: rules, unread, turn off chat
    static func chatRules() async -> ChatRules { (try? await rpc("chat_rules", as: ChatRules.self)) ?? ChatRules() }
    static func unread() async -> UnreadCount { (try? await rpc("unread_chats", as: UnreadCount.self)) ?? UnreadCount() }
    static func markRead(_ matchId: String) async { _ = try? await rpcData("mark_chat_read", ["p_match": .string(matchId)]) }
    static func setChatOff(_ other: String, off: Bool) async throws {
        _ = try await rpcData("set_chat_off", ["p_other": .string(other), "p_off": .bool(off)])
    }
    /// Any new message in any of my chats (RLS sends only mine). Returns a function that stops listening.
    static func inbox(onMessage: @escaping @MainActor (Message) -> Void) async -> (() async -> Void) {
        let ch = client.channel("inbox-\(UUID().uuidString.lowercased())")
        let stream = ch.postgresChange(InsertAction.self, schema: "public", table: "messages")
        let task = Task {
            for await a in stream {
                if let m = try? a.decodeRecord(as: Message.self, decoder: jsonIn) { await onMessage(m) }
            }
        }
        do { try await ch.subscribeWithError() } catch { logError("\(error)", "inbox live updates") }
        return { task.cancel(); await client.removeChannel(ch) }
    }
    /// Live messages for one chat. Returns a function that stops listening.
    static func listen(_ matchId: String, onMessage: @escaping @MainActor (Message) -> Void) async -> (() async -> Void) {
        let ch = client.channel("m-\(matchId)-\(UUID().uuidString.lowercased())")
        let stream = ch.postgresChange(InsertAction.self, schema: "public", table: "messages", filter: .eq("match_id", value: matchId))
        let task = Task {
            for await a in stream {
                if let m = try? a.decodeRecord(as: Message.self, decoder: jsonIn) { await onMessage(m) }
            }
        }
        do { try await ch.subscribeWithError() } catch { logError("\(error)", "chat live updates") }
        return { task.cancel(); await client.removeChannel(ch) }
    }
    static func unmatch(_ matchId: String) async throws { try await client.from("matches").delete().eq("id", value: matchId).execute() }
    static func block(_ other: String) async throws {
        try await client.from("blocks").insert(["blocker": .string(try me()), "blocked": .string(other)] as Row).execute()
    }
    static func report(_ other: String, reason: String, details: String?) async throws {
        try await client.from("reports").insert(["reporter": .string(try me()), "reported": .string(other), "reason": .string(reason), "details": .str(details)] as Row).execute()
    }

    // MARK: meet-ups
    static func meetups(lat: Double?, lng: Double?, km: Int) async throws -> [Meetup] {
        try await rpc("meetups_near", ["p_lat": .dbl(lat), "p_lng": .dbl(lng), "p_km": .integer(km)], as: [Meetup].self)
    }
    static func addMeetup(title: String, details: String?, place: String, city: City, startsAt: String) async throws {
        try await client.from("meetups").insert([
            "host": .string(try me()), "title": .string(title), "details": .str(details), "place": .string(place),
            "city": .string(cityLabel(city)), "lat": .double(city.lat), "lng": .double(city.lng), "starts_at": .string(startsAt),
        ] as Row).execute()
    }
    static func deleteMeetup(_ id: Int64) async throws { try await client.from("meetups").delete().eq("id", value: Int(id)).execute() }
    static func goMeetup(_ id: Int64, on: Bool) async throws {
        let u = try me()
        if on { try await client.from("meetup_going").insert(["meetup_id": .integer(Int(id)), "user_id": .string(u)] as Row).execute() }
        else { try await client.from("meetup_going").delete().eq("meetup_id", value: Int(id)).eq("user_id", value: u).execute() }
    }

    // MARK: chemistry quiz, picks, views
    /// My 20 quiz answers (0..3 each), or nil if I have not taken it.
    static func myQuiz() async throws -> [Int]? {
        let d = try await rpcData("my_quiz")
        if scalar(d) == nil { return nil }
        return try JSONDecoder().decode([Int].self, from: d)
    }
    static func saveQuiz(_ answers: [Int]) async throws {
        _ = try await rpcData("save_quiz", ["p_answers": .array(answers.map { .integer($0) })])
    }
    static func dailyPicks() async throws -> [PublicProfile] { try await rpc("daily_picks", as: [PublicProfile].self) }
    static func whoViewedMe() async throws -> [PublicProfile] { try await rpc("who_viewed_me", as: [PublicProfile].self) }
    static func recordView(_ id: String) async throws { _ = try await rpcData("record_view", ["p_id": .string(id)]) }

    // MARK: privacy centre (same calls as the website)
    static func consents() async throws -> [ConsentRow] {
        let d = try await raw(client.from("consent_log").select().eq("user_id", value: uid ?? "").order("at", ascending: false).limit(50))
        return try decode([ConsentRow].self, d)
    }
    static func myRequests() async throws -> [PrivacyRequest] {
        let d = try await raw(client.from("privacy_requests").select().eq("user_id", value: uid ?? "").order("created_at", ascending: false))
        return try decode([PrivacyRequest].self, d)
    }
    static func fileRequest(kind: String, details: String) async throws {
        _ = try await rpcData("file_privacy_request", ["p_kind": .string(kind), "p_details": .string(details)])
    }
    static func leaveFeedback(reason: String, details: String?) async throws {
        _ = try await rpcData("leave_feedback", ["p_reason": .string(reason), "p_details": .str(details)])
    }

    // MARK: v35 profile codes, requests with a note, stats, sign-in wall
    /// The profile id for a code, or nil when no profile has it.
    static func profileByCode(_ code: String) async throws -> String? { scalar(try await rpcData("profile_by_code", ["p_code": .string(code)])) }
    /// Like + note. Returns the match id when they had already liked me.
    static func sendRequest(_ target: String, note: String?) async throws -> String? {
        scalar(try await rpcData("send_request", ["p_target": .string(target), "p_note": .str(note)]))
    }
    static func newCode() async throws -> String { scalar(try await rpcData("new_profile_code")) ?? "" }
    static func profileStats(_ id: String) async throws -> ProfileStats? {
        let d = try await rpcData("profile_stats", ["p_id": .string(id)])
        if scalar(d) == nil { return nil }
        return try decode(ProfileStats.self, d)
    }
    static func introWall() async throws -> [WallFace] { try await rpc("intro_wall", ["p_limit": 40], as: [WallFace].self) }

    // MARK: view-once photos (private bucket "snaps")
    static func sendSnap(_ matchId: String, _ jpeg: Data) async throws {
        let path = "\(matchId)/\(UUID().uuidString.lowercased()).jpg"
        try await client.storage.from("snaps").upload(path, data: jpeg, options: FileOptions(contentType: "image/jpeg", upsert: false))
        do { _ = try await rpcData("send_snap", ["p_match": .string(matchId), "p_path": .string(path)]) }
        catch { _ = try? await client.storage.from("snaps").remove(paths: [path]); throw error }
    }
    static func snapStatus(_ matchId: String) async throws -> [SnapState] {
        let d = try await raw(client.from("snaps").select("id, sender, opened_at, deleted_at, kind").eq("match_id", value: matchId))
        return try decode([SnapState].self, d)
    }
    /// Opens a photo or video once. Returns (signed address valid 60 s, path, is video).
    static func openSnap(_ id: Int64) async throws -> (URL, String, Bool) {
        let d = try await rpcData("open_snap2", ["p_id": .integer(Int(id))])
        guard scalar(d) != nil, let o = try? decode(SnapOpen2.self, d) else { throw ApiError(message: "This photo was already opened or has expired.") }
        let url = try await client.storage.from("snaps").createSignedURL(path: o.path, expiresIn: 60)
        return (url, o.path, o.kind == "video")
    }
    /// A view-once video (mp4 or mov, already made small).
    static func sendSnapVideo(_ matchId: String, _ data: Data, mov: Bool = false) async throws {
        let path = "\(matchId)/\(UUID().uuidString.lowercased()).\(mov ? "mov" : "mp4")"
        try await client.storage.from("snaps").upload(path, data: data, options: FileOptions(contentType: mov ? "video/quicktime" : "video/mp4", upsert: false))
        do { _ = try await rpcData("send_snap", ["p_match": .string(matchId), "p_path": .string(path)]) }
        catch { _ = try? await client.storage.from("snaps").remove(paths: [path]); throw error }
    }
    static func snapDone(_ path: String) async throws {
        _ = try await client.storage.from("snaps").remove(paths: [path])
        _ = try await rpcData("snaps_cleaned", ["p_paths": .list([path])])
    }
    static func snapScreenshot(_ id: Int64) async { _ = try? await rpcData("snap_screenshot", ["p_id": .integer(Int(id))]) }

    // MARK: gifts you earn (no money) and the wishlist link (v37)
    static func giftWallet() async throws -> GiftWallet { try await rpc("gift_wallet", as: GiftWallet.self) }
    static func sendGift(_ matchId: String, _ kind: String) async throws { _ = try await rpcData("send_gift", ["p_match": .string(matchId), "p_kind": .string(kind)]) }
    static func matchWishlist(_ matchId: String) async throws -> String? { scalar(try await rpcData("match_wishlist", ["p_match": .string(matchId)])) }
    static func cleanSnaps() async throws {
        let paths = try await rpc("snaps_to_clean", as: [String].self)
        if paths.isEmpty { return }
        _ = try await client.storage.from("snaps").remove(paths: paths)
        _ = try await rpcData("snaps_cleaned", ["p_paths": .list(paths)])
    }

    // MARK: lounge
    static func feed() async throws -> [FeedPost] { try await rpc("lounge_feed", ["p_before": .null], as: [FeedPost].self) }
    static func post(_ body: String) async throws {
        try await client.from("posts").insert(["author": .string(try me()), "body": .string(body)] as Row).execute()
    }
    static func deletePost(_ id: Int64) async throws { try await client.from("posts").delete().eq("id", value: Int(id)).execute() }
}

func deviceModel() -> String {
    var s = utsname(); uname(&s)
    return withUnsafePointer(to: &s.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
}

/// Database and network errors in plain words.
func friendly(_ e: Error) -> String {
    let full = (e as? LocalizedError)?.errorDescription ?? "\(e)"
    let m = full.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Something went wrong"
    func has(_ s: String) -> Bool { full.range(of: s, options: .caseInsensitive) != nil }
    if has("captcha") { return "Please finish the \"I am human\" check and try again." }
    // Our own database messages start with a code (like SNAP_GONE: ...): show only the sentence.
    if let r = m.range(of: "^[A-Z][A-Z_]+: ", options: .regularExpression) { return String(m[r.upperBound...].prefix(240)) }
    if let u = e as? URLError, [.notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost].contains(u.code) {
        return "Could not reach Oh Snapp. Check your internet connection and try again."
    }
    if has("offline") || has("timed out") || has("could not connect") { return "Could not reach Oh Snapp. Check your internet connection and try again." }
    if has("Invalid login credentials") || has("invalid_credentials") { return "That email and password do not match. Try again, or reset your password." }
    if has("User already registered") || has("user_already_exists") || has("email_exists") { return "That email already has an account. Sign in instead." }
    if has("Password should be") || has("weak_password") { return "Choose a password with at least 8 characters." }
    if has("email_not_confirmed") || has("Email not confirmed") { return "Please confirm your email first. Check your inbox for the link." }
    if full.contains("DAILY_LIKES_USED") { return "You've used today's likes. They refill at midnight. Keep swiping in Discover: anyone you swipe right on is saved for later." }
    if has("rate_limit") || has("rate limit") { return "Lots of tries in a short time. Please wait a minute and try again." }
    if has("email_address_invalid") || has("validation_failed") { return "Check that your email address is typed correctly." }
    if has("session_not_found") || has("refresh_token") || has("JWT") || has("Please sign in again") { return "Your sign-in has ended. Please sign in again." }
    // A bare error code (like some_code) is not for people: give a plain sentence instead.
    if m.range(of: "^[a-z0-9_]+$", options: .regularExpression) != nil { return "That did not go through. Please try again in a moment." }
    return String(m.prefix(240))
}
