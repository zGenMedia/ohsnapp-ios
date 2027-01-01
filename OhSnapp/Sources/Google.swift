import SwiftUI
import UIKit
import CryptoKit
import Supabase
import GoogleSignIn

/// Sign in with Google (v43, same as the website and the Android app). Google's own sign-in sheet gives a signed
/// ID token for our iPhone client ID; Supabase checks it with a one-time nonce. No Google password or secret ever
/// reaches Oh Snapp. Members who join this way then make an Oh Snapp password (Jay), so email + password works too.
/// Config.googleIOSClientID empty = no Google button.
enum GoogleAuth {
    static var on: Bool { !Config.googleIOSClientID.isEmpty }

    private static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func topVC() -> UIViewController? {
        var vc = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }

    /// Opens Google's sign-in sheet and signs in to Oh Snapp. Returns false when the member closed the sheet.
    @MainActor
    static func signIn(captcha: String?) async throws -> Bool {
        guard let vc = topVC() else { throw ApiError(message: "Google sign-in did not work. Please try again, or use your email and password.") }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: Config.googleIOSClientID)
        let raw = UUID().uuidString + UUID().uuidString // new one-time nonce every try
        let token: String? = try await withCheckedThrowingContinuation { cont in
            GIDSignIn.sharedInstance.signIn(withPresenting: vc, hint: nil, additionalScopes: nil, nonce: sha256(raw)) { result, error in
                if let e = error as NSError? {
                    if e.domain == kGIDSignInErrorDomain && e.code == GIDSignInError.canceled.rawValue { cont.resume(returning: nil) }
                    else { cont.resume(throwing: e) }
                    return
                }
                guard let t = result?.user.idToken?.tokenString else {
                    cont.resume(throwing: ApiError(message: "Google sign-in did not work. Please try again, or use your email and password.")); return
                }
                cont.resume(returning: t)
            }
        }
        guard let token else { return false }
        _ = try await Api.client.auth.signInWithIdToken(credentials: OpenIDConnectCredentials(
            provider: .google, idToken: token, nonce: raw, gotrueMetaSecurity: captcha.map { AuthMetaSecurity(captchaToken: $0) }))
        GIDSignIn.sharedInstance.signOut() // Oh Snapp keeps its own sign-in; Google's is not needed after this
        return true
    }

    /// Joined with Google and no Oh Snapp password yet (members who joined by email always have one).
    static func needsPassword() -> Bool {
        guard let u = Api.client.auth.currentUser else { return false }
        var providers: [String] = []
        if case let .array(a)? = u.appMetadata["providers"] { providers = a.compactMap { if case let .string(s) = $0 { return s }; return nil } }
        else if case let .string(s)? = u.appMetadata["provider"] { providers = [s] }
        var has = false
        if case let .bool(b)? = u.userMetadata["has_password"] { has = b }
        return !providers.contains("email") && !has
    }

    static func setFirstPassword(_ pw: String) async throws {
        _ = try await Api.client.auth.update(user: UserAttributes(password: pw, data: ["has_password": .bool(true)]))
    }
}

/// "or" line plus a "Continue with Google" button, under the email form on Join and Sign in.
struct GoogleButton: View {
    let join: Bool
    let adult: Bool
    @ObservedObject var cap: Captcha
    @Binding var err: String?
    @Binding var tried: Bool
    @EnvironmentObject var state: AppState
    @State private var busy = false

    var body: some View {
        if GoogleAuth.on {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Rectangle().fill(Brand.line).frame(height: 1)
                    Text(L("or")).font(Fonts.body()).foregroundColor(Brand.muted)
                    Rectangle().fill(Brand.line).frame(height: 1)
                }
                Button(action: tap) {
                    HStack(spacing: 10) {
                        Text("G").font(.system(size: 20, weight: .bold)).foregroundColor(Color(red: 0.26, green: 0.52, blue: 0.96))
                        Text(L(busy ? "One moment…" : "Continue with Google")).font(Fonts.bold()).foregroundColor(Color(white: 0.12))
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Color.white))
                    .overlay(Capsule().stroke(Brand.line, lineWidth: 1))
                }
                .buttonStyle(.plain).disabled(busy)
                .accessibilityLabel(L("Continue with Google"))
            }
            .padding(.top, 14)
        }
    }

    private func tap() {
        err = nil
        if join && !adult { tried = true; err = "Please tick the box above first (adult, Terms and Community guidelines)."; return }
        busy = true
        Task {
            do {
                let tok = try await cap.await_()
                if try await GoogleAuth.signIn(captcha: tok) {
                    await state.route()
                    if state.me != nil, !(await openSavedRef()) {
                        await Wall.shared.show()
                        if !Wall.shared.faces.isEmpty { state.tab = .matches }
                    }
                }
            } catch { err = friendly(error); cap.reset() }
            busy = false
        }
    }
}

/// Joined with Google: one more step, an Oh Snapp password (and the adult/Terms box for new members).
struct SetPasswordScreen: View {
    @EnvironmentObject var state: AppState
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var adult = false
    @State private var tried = false
    @State private var busy = false
    @State private var err: String?

    var body: some View {
        let isNew = state.me == nil
        let email = Api.client.auth.currentUser?.email ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Spacer().frame(height: 10)
                Title("One more step: create a password")
                Spacer().frame(height: 8)
                Muted("You signed in with Google as \(email). Create an Oh Snapp password too, so you can also sign in with your email and password if you ever lose access to Google.")
                Spacer().frame(height: 14)
                Field(label: "New password", text: $pw, hint: "At least 8 characters.", error: tried && pw.count < 8 ? "Use at least 8 characters" : nil,
                      secure: true, maxLen: 72, contentType: .newPassword)
                Spacer().frame(height: 10)
                Field(label: "Type it again", text: $pw2, error: tried && pw2 != pw ? "The two passwords are not the same" : nil,
                      secure: true, maxLen: 72, contentType: .newPassword)
                if isNew {
                    Spacer().frame(height: 10)
                    CheckRow($adult, error: tried && !adult) {
                        VStack(alignment: .leading, spacing: 4) {
                            Para("I am an adult where I live (18 in most places, 19 in some provinces and states, 21 in Mississippi), and I agree to the Terms and Community guidelines. I have read the Privacy policy.")
                            FlowLayout(spacing: 14) {
                                LinkButton("Terms") { openLink(Config.siteURL + "#terms") }
                                LinkButton("Guidelines") { openLink(Config.siteURL + "#guidelines") }
                                LinkButton("Privacy") { openLink(Config.siteURL + "#privacy") }
                            }
                        }
                    }
                }
                if let e = err { Spacer().frame(height: 8); Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
                Spacer().frame(height: 16)
                BigButton(busy ? "One moment…" : "Save password and continue", enabled: !busy) { save(isNew: isNew) }
                Spacer().frame(height: 10)
                LinkButton("Not you? Sign out") { Task { await state.signOut() } }
            }
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func save(isNew: Bool) {
        tried = true; err = nil
        if pw.count < 8 || pw != pw2 { return }
        if isNew && !adult { err = "Please tick the box to continue."; return }
        busy = true
        Task {
            do {
                try await GoogleAuth.setFirstPassword(pw)
                state.toast("Password saved. You can sign in with Google or with your email and password.")
                await state.route()
                if state.me != nil, !(await openSavedRef()) {
                    await Wall.shared.show()
                    if !Wall.shared.faces.isEmpty { state.tab = .matches }
                }
            } catch { err = friendly(error); busy = false }
        }
    }
}
