import SwiftUI
import UIKit
import UserNotifications

// Alerts (site v42, Jay Dec 16 2026): notification, email, both or off for new matches, messages and likes.
// Same choices as the website (Me > Alerts) and the Android app; stored in the database (030_member_alerts.sql).
// Notifications reach the iPhone app through Apple's push service once the App Store version (with the
// push entitlement and Apple key) is live. Until then registering fails and the card suggests Email.

struct AlertPrefs: Decodable, Equatable {
    var match = "off", message = "off", like = "off"
    var asked = false
    var devices = 0
    func get(_ k: String) -> String { k == "match" ? match : k == "message" ? message : like }
    var usesPush: Bool { [match, message, like].contains { $0 == "push" || $0 == "both" } }
}

extension Api {
    static func myAlerts() async throws -> AlertPrefs { try await rpcPublic("my_alerts", nil, as: AlertPrefs.self) }
    static func setAlerts(_ a: AlertPrefs) async throws -> AlertPrefs {
        try await rpcPublic("set_my_alerts", ["p_match": .string(a.match), "p_message": .string(a.message), "p_like": .string(a.like),
                                              "p_lang": .string(Fr.shared.isFr ? "fr" : "en")], as: AlertPrefs.self)
    }
    static func alertsNotNow() async { _ = try? await rpcPublicData("alerts_not_now", nil) }
    static func addPushDevice(_ token: String) async throws {
        _ = try await rpcPublicData("add_push_device", ["p_kind": .string("apns"), "p_token": .string(token),
                                                        "p_label": .string(String("iPhone app (\(UIDevice.current.model))".prefix(80))),
                                                        "p_lang": .string(Fr.shared.isFr ? "fr" : "en")])
    }
    static func removePushDevice(_ token: String) async { _ = try? await rpcPublicData("remove_push_device", ["p_token": .string(token)]) }
}

@MainActor
final class Push: ObservableObject {
    static let shared = Push()
    @Published var here = Prefs.string("apns_token") != nil
    @Published var note: String?
    private var waiting: CheckedContinuation<String?, Never>?

    /// Asks iOS (once) and registers this phone. Returns false with a note when it cannot.
    func turnOn() async -> Bool {
        let c = UNUserNotificationCenter.current()
        let ok = (try? await c.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if !ok { note = "Notifications are off for Oh Snapp on this iPhone. Allow them in Settings → Oh Snapp → Notifications, then tap Turn on here."; return false }
        let token: String? = await withCheckedContinuation { k in waiting = k; UIApplication.shared.registerForRemoteNotifications() }
        guard let token else { note = "Notifications in the iPhone app arrive with the App Store version. Choose Email for now."; return false }
        do { try await Api.addPushDevice(token); Prefs.set("apns_token", token); here = true; note = nil; return true }
        catch { AppState.shared.fail(error, "Notifications not turned on"); return false }
    }
    func got(_ token: String?) { waiting?.resume(returning: token); waiting = nil }
    /// Signing out: this phone stops getting this member's notifications.
    func forget() async {
        if let t = Prefs.string("apns_token") { await Api.removePushDevice(t) }
        Prefs.set("apns_token", nil); here = false
        UIApplication.shared.unregisterForRemoteNotifications()
    }
    /// After sign-in: quietly register again if the member uses notifications and iOS allows them.
    func resume() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        guard s.authorizationStatus == .authorized, let a = try? await Api.myAlerts(), a.usesPush else { return }
        _ = await turnOn()
    }
    /// A tapped notification: open that chat, or Matches.
    func open(_ url: String) async {
        let st = AppState.shared
        st.home(.matches)
        if let r = url.range(of: "#chat-") {
            let id = String(url[r.upperBound...])
            if let m = try? await Api.matches().first(where: { $0.matchId == id }) { st.go(.chat(m)) }
        }
    }
}

/// Me > Alerts.
struct AlertsCard: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var push = Push.shared
    @State private var a: AlertPrefs?
    @State private var busy = false
    private let ways = [("push", "Notification"), ("email", "Email"), ("both", "Both"), ("off", "Off")]
    private let kinds = [("match", "New matches"), ("message", "New messages"), ("like", "New likes")]
    var body: some View {
        CardBox {
            Text(L("Alerts")).font(Fonts.title()).foregroundColor(Brand.text)
            Muted("Choose how Oh Snapp tells you about new matches, messages and likes. Alerts say who, never what a message says.")
            if let cur = a {
                ForEach(kinds, id: \.0) { k, label in
                    FieldLabel(label)
                    FlowLayout(spacing: 8) {
                        ForEach(ways, id: \.0) { v, w in
                            Chip(w, selected: cur.get(k) == v) { pick(cur, k, v) }
                        }
                    }
                }
                if let n = push.note { Text(L(n)).font(Fonts.body()).foregroundColor(Brand.error).fixedSize(horizontal: false, vertical: true) }
                if push.here {
                    Para("Notifications are on for this phone.", font: Fonts.bold())
                    SoftButton("Turn off here") { Task { await push.forget(); state.toast("Notifications are off for this phone") } }
                } else {
                    Muted("Notifications are off for this phone.")
                    SoftButton("Turn on here") { Task { _ = await push.turnOn() } }
                }
                Muted("Emails go to the email address you sign in with. Every email has a link to stop them.")
            } else { Muted("Loading…") }
        }
        .task { a = try? await Api.myAlerts() }
    }
    private func pick(_ cur: AlertPrefs, _ k: String, _ v: String) {
        guard !busy, cur.get(k) != v else { return }
        var next = cur
        if k == "match" { next.match = v } else if k == "message" { next.message = v } else { next.like = v }
        busy = true
        Task {
            defer { busy = false }
            do { a = try await Api.setAlerts(next); state.toast("Alerts saved"); if next.usesPush && !push.here { _ = await push.turnOn() } }
            catch { state.fail(error, "Not saved") }
        }
    }
}

/// Matches: asks once, until the member chooses or taps Not now.
struct AlertAsk: View {
    @EnvironmentObject var state: AppState
    @State private var show = false
    var body: some View {
        Group {
            if show {
                CardBox {
                    Text(L("Never miss a match")).font(Fonts.title()).foregroundColor(Brand.text)
                    Muted("Get a notification or an email when you have a new match, message or like. You choose, and you can change it any time in Me.")
                    HStack(spacing: 8) {
                        BigButton("Choose my alerts") { show = false; state.home(.me) }
                        SoftButton("Not now") { show = false; Task { await Api.alertsNotNow() } }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.pink, lineWidth: 1.5))
            }
        }
        .task { show = ((try? await Api.myAlerts())?.asked == false) }
    }
}

/// Apple's push callbacks and taps on notifications.
final class PushDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushDelegate()
    // In the app: show it as a banner too (except for the chat that is open).
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let url = r.notification.request.content.userInfo["url"] as? String ?? "/#matches"
        await Push.shared.open(url)
    }
}
