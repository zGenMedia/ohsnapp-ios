import Foundation
import SwiftUI

/// English / French. Every piece of text in the app is a slot: screens are written in English, and in French each
/// slot is filled from fr.json, which is the Android app's French file (made from the website's own dictionary)
/// plus a few iPhone-only sentences (ios/tools/mkfr.js), so the site and both apps say exactly the same thing.
/// Sentences with a name or a number in them are matched by the patterns below (same as Android's Fr.kt).
/// Layout, colours and pictures never change with the language. Members' own words are never translated.
/// French opens first on a phone set to French; Me > Français / English switches at any time.
final class Fr: ObservableObject {
    static let shared = Fr()
    @Published private(set) var lang: String
    private var map: [String: String] = [:]
    private var compiled: [(NSRegularExpression, ([String]) -> String)] = []
    private var dataPats: [(NSRegularExpression, String)] = []
    private var agoMap: [String: String] = [:]
    private var loaded = ""

    /// The app's languages (code, name in that language), same list and order as the website's (app/i18n.js).
    static let langs: [(String, String)] = [("en", "English"), ("fr", "Français"), ("es", "Español"), ("pt", "Português"), ("de", "Deutsch"), ("it", "Italiano")]
    /// Any language but English (every text slot is looked up).
    var on: Bool { lang != "en" }
    /// French has its own hand-written patterns below; the other languages get theirs from <lang>.json (android/tools/mklangs.js).
    var isFr: Bool { lang == "fr" }
    /// The chosen language's name, written in that language (the language button).
    var name: String { Fr.langs.first { $0.0 == lang }?.1 ?? "English" }
    var locale: Locale {
        switch lang {
        case "fr": return Locale(identifier: "fr_CA")
        case "es": return Locale(identifier: "es")
        case "pt": return Locale(identifier: "pt_BR")
        case "de": return Locale(identifier: "de_DE")
        case "it": return Locale(identifier: "it_IT")
        default: return Locale(identifier: "en_CA")
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: "lang").flatMap { s in Fr.langs.contains { $0.0 == s } ? s : nil }
        let phone = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        lang = saved ?? (Fr.langs.contains { $0.0 == phone } ? phone : "en")
        if on { load() }
    }

    private struct DataFile: Decodable { let t: [String: String]; let p: [[String]]; let ago: [String: String] }

    private func load() {
        if loaded == lang { return }
        loaded = lang; map = [:]; compiled = []; dataPats = []; agoMap = [:]
        guard let url = Bundle.main.url(forResource: lang, withExtension: "json"), let d = try? Data(contentsOf: url) else { return }
        if isFr {
            if let m = try? JSONDecoder().decode([String: String].self, from: d) { map = m }
            compiled = Fr.patterns.compactMap { p in
                (try? NSRegularExpression(pattern: "^(?:" + p.0 + ")$", options: [])).map { ($0, p.1) }
            }
        } else if let f = try? JSONDecoder().decode(DataFile.self, from: d) {
            // {"t": texts, "p": [[regex, template]...] in the same order as the French patterns, "ago": {...}}
            map = f.t; agoMap = f.ago
            dataPats = f.p.compactMap { a in
                guard a.count == 2, let re = try? NSRegularExpression(pattern: "^(?:" + a[0] + ")$", options: []) else { return nil }
                return (re, a[1])
            }
        }
    }

    /// Switch language; every screen redraws.
    func set(_ l: String) {
        UserDefaults.standard.set(l, forKey: "lang")
        lang = l
        if on { load() }
        objectWillChange.send()
    }

    // Template of the other languages (same as tests/app-langs.js and Fr.kt): $1 = group 1, [[...]] = translate it,
    // [[^...]] / [[+...]] = capitalise to look up (^ gives it back in lower case), {1|one|other} = plural, {1=value:a|b} = choice, ~1 = time ago.
    private static let tpl = try! NSRegularExpression(pattern: #"\[\[([\^+]?)(.*?)\]\]|\{(\d)=([^:}]*):([^|}]*)\|([^}]*)\}|\{(\d)\|([^|}]*)\|([^}]*)\}|~(\d)|\$(\d)"#)
    private func fill(_ s: String, _ g: [String]) -> String {
        let ns = s as NSString
        var out = "", last = 0
        func grp(_ m: NSTextCheckingResult, _ i: Int) -> String? { let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r) }
        func val(_ n: String) -> String { let i = (Int(n) ?? 0) - 1; return i >= 0 && i < g.count ? g[i] : "" }
        for m in Fr.tpl.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            if let inner = grp(m, 2), ns.substring(with: m.range).hasPrefix("[[") {
                let x = fill(inner, g), mode = grp(m, 1) ?? ""
                if mode.isEmpty { out += t(x) } else { let y = t(x.capFirst); out += mode == "^" ? y.lowercased() : y }
            } else if let n = grp(m, 3) {
                out += fill(val(n) == (grp(m, 4) ?? "") ? (grp(m, 5) ?? "") : (grp(m, 6) ?? ""), g)
            } else if let n = grp(m, 7) {
                out += fill(val(n).trimmingCharacters(in: .whitespaces) == "1" ? (grp(m, 8) ?? "") : (grp(m, 9) ?? ""), g)
            } else if let n = grp(m, 10) {
                out += agoL(val(n))
            } else if let n = grp(m, 11) {
                out += val(n)
            }
        }
        return out + ns.substring(from: last)
    }
    private func agoL(_ a: String) -> String {
        if a == "now" || a.isEmpty { return agoMap["now"] ?? a }
        let n = String(a.dropLast())
        switch a.last {
        case "m": return agoMap["m"]?.replacingOccurrences(of: "{n}", with: n) ?? a
        case "h": return agoMap["h"]?.replacingOccurrences(of: "{n}", with: n) ?? a
        case "d": return (n == "1" ? agoMap["d1"] : agoMap["d"]?.replacingOccurrences(of: "{n}", with: n)) ?? a
        default: return a
        }
    }

    private static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Fill one text slot: the French for s, or s itself when there is none (or in English).
    func t(_ s: String) -> String {
        if !on || s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
        if let v = map[s] { return v }
        let k = Fr.norm(s)
        if let v = map[k] { return keepEdges(s, v) }
        let ns = k as NSString
        for (re, out) in compiled {
            guard let m = re.firstMatch(in: k, range: NSRange(location: 0, length: ns.length)) else { continue }
            var g: [String] = []
            for i in 1..<max(1, m.numberOfRanges) {
                let r = m.range(at: i)
                g.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            return keepEdges(s, out(g))
        }
        for (re, tp) in dataPats {
            guard let m = re.firstMatch(in: k, range: NSRange(location: 0, length: ns.length)) else { continue }
            var g: [String] = []
            for i in 1..<max(1, m.numberOfRanges) {
                let r = m.range(at: i)
                g.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            return keepEdges(s, fill(tp, g))
        }
        if k.contains(" · ") {
            let parts = k.components(separatedBy: " · ")
            let tr = parts.map { t($0) }
            if tr != parts { return keepEdges(s, tr.joined(separator: " · ")) }
        }
        return s
    }
    private func keepEdges(_ orig: String, _ out: String) -> String {
        String(orig.prefix { $0.isWhitespace }) + out + String(String(orig.reversed()).prefix { $0.isWhitespace })
    }
}

/// Translate one text slot (every visible English text in the app goes through this).
func L(_ s: String) -> String { Fr.shared.t(s) }
private func tt(_ s: String) -> String { Fr.shared.t(s) }
private func agoFr(_ a: String) -> String {
    if a == "now" || a.isEmpty { return "à l'instant" }
    let n = String(a.dropLast())
    switch a.last {
    case "m": return "il y a \(n) min"
    case "h": return "il y a \(n) h"
    case "d": return "il y a \(n) j"
    default: return "il y a \(a)"
    }
}
private func s(_ n: String) -> String { let t = n.trimmingCharacters(in: .whitespaces); return t == "1" || t == "0" ? "" : "s" }
extension String { var capFirst: String { prefix(1).uppercased() + dropFirst() } }

extension Fr {
    /// Same patterns, in the same order, as the Android app's Fr.kt (first match wins).
    static let patterns: [(String, ([String]) -> String)] = [
        // v52 VIP photos
        (#"Up to (\d+) VIP photos\."#, { g in "Jusqu'à \(g[0]) photos VIP." }),
        (#"(\d+) waiting"#, { g in "\(g[0]) en attente" }),
        (#"VIP photos \((\d+)\)"#, { g in "Photos VIP (\(g[0]))" }),
        (#"Open VIP photo (\d+)"#, { g in "Ouvrir la photo VIP \(g[0])" }),
        (#"You have (\d+) VIP photos?\. (\d+) can see them\."#, { g in "Vous avez \(g[0]) photo\((Int(g[0]) ?? 0) > 1 ? "s" : "") VIP. \(g[1]) personne\((Int(g[1]) ?? 0) > 1 ? "s peuvent" : " peut") les voir." }),
        (#"(\d+) people asked to see your VIP photos"#, { g in "\(g[0]) personnes ont demandé à voir vos photos VIP" }),
        (#"Welcome to Oh Snapp, (.+)!"#, { g in "Bienvenue sur Oh Snapp, \(g[0])!" }),
        (#"Welcome to Oh Snapp!"#, { g in "Bienvenue sur Oh Snapp!" }),
        (#"You signed in with Google as (.*)\. Create an Oh Snapp password too, so you can also sign in with your email and password if you ever lose access to Google\."#, { g in "Vous êtes connecté avec Google en tant que \(g[0]). Créez aussi un mot de passe Oh Snapp : vous pourrez ainsi vous connecter avec votre courriel et votre mot de passe si vous perdez l'accès à Google." }),
        (#"We sent a confirmation link to (.+)\. Tap it, then come back here and sign in\."#, { g in "Nous avons envoyé un lien de confirmation à \(g[0]). Touchez-le, puis revenez ici pour vous connecter." }),
        (#"If (.+) has an account, a reset link is on its way\. Open it on this phone to choose a new password, then sign in here\."#, { g in "Si \(g[0]) a un compte, un lien de réinitialisation est en route. Ouvrez-le sur ce téléphone pour choisir un nouveau mot de passe, puis connectez-vous ici." }),
        (#"Saved (.+)\. Like them when your likes refill at (.+)\."#, { g in "\(g[0]) est gardé pour plus tard. Aimez cette personne quand vos mentions J'aime reviendront, à \(tt(g[1]))." }),
        (#"Don't stop now\. Keep swiping: anyone you swipe right on is saved, so you can like them when your likes refill at (.+)\."#, { g in "Ne vous arrêtez pas. Continuez à glisser : toute personne que vous glissez vers la droite est gardée, pour que vous puissiez l'aimer quand vos mentions J'aime reviendront, à \(tt(g[0]))." }),
        (#"Out of likes until (.+)\. Keep swiping: right saves them for later\."#, { g in "Plus de mentions J'aime jusqu'à \(tt(g[0])). Continuez à glisser : vers la droite, vous gardez les gens pour plus tard." }),
        (#"Your (message|post) has (words|a word) that some people find hurtful or too forward: (.+)"#, { g in "Votre \((g[0] == "post" ? "publication" : "message")) contient \((g[1] == "a word" ? "un mot" : "des mots")) que certaines personnes trouvent \((g[1] == "a word" ? "blessant ou trop direct" : "blessants ou trop directs")) : \(g[2])" }),
        (#"Edit my (message|post)"#, { g in g[0] == "post" ? "Modifier ma publication" : "Modifier mon message" }),
        (#"Your answer to \"(.+)\" made me smile\. Tell me more\?"#, { g in "Ta réponse à « \(tt(g[0])) » m'a fait sourire. Tu m'en dis plus?" }),
        (#"Hi (.+)! What does your perfect weekend look like\?"#, { g in "Salut \(g[0])! À quoi ressemble ta fin de semaine idéale?" }),
        (#"You and (.+) like each other\. Say hi while it's fresh\."#, { g in "Vous et \(g[0]) vous plaisez mutuellement. Dites bonjour pendant que c'est tout frais." }),
        (#"You and (.+) are a match\. Say hi!"#, { g in "Vous et \(g[0]) formez un jumelage. Dites bonjour!" }),
        (#"(.+) likes you\. Like (.+) back and it's a match\."#, { g in "\(g[0]) vous aime. Aimez \(g[1]) en retour et c'est un jumelage." }),
        (#"You like (.+)\. If (.+) likes you back, it's a match\."#, { g in "Vous aimez \(g[0]). Si \(g[1]) vous aime en retour, c'est un jumelage." }),
        (#"Liked\. If (.+) likes you back, it is a match\."#, { g in "Aimé. Si \(g[0]) vous aime en retour, c'est un jumelage." }),
        (#"Reports are private: only our moderators see them\. Blocking hides you from each other everywhere and ends any match\. (.+) is not told\."#, { g in "Les signalements sont confidentiels : seuls nos modérateurs les voient. Bloquer vous cache l'un de l'autre partout et met fin à tout jumelage. \(g[0]) n'en est pas avisé." }),
        (#"You will not see each other anywhere on Oh Snapp, and any match or chat ends\. (.+) is not told\."#, { g in "Vous ne vous verrez plus nulle part sur Oh Snapp, et tout jumelage ou conversation prend fin. \(g[0]) n'en est pas avisé." }),
        (#"Tell us what happened\. Only our moderators see this, and (.+) is not told\."#, { g in "Dites-nous ce qui s'est passé. Seuls nos modérateurs le voient, et \(g[0]) n'en est pas avisé." }),
        (#"(.+) is blocked"#, { g in "\(g[0]) est bloqué" }),
        (#"Unmatch (.+)\?"#, { g in "Annuler le jumelage avec \(g[0])?" }),
        (#"Block (.+)\?"#, { g in "Bloquer \(g[0])?" }),
        (#"Also block (.+)"#, { g in "Bloquer aussi \(g[0])" }),
        (#"Report or block (.+)"#, { g in "Signaler ou bloquer \(g[0])" }),
        (#"Report (.+)"#, { g in "Signaler \(g[0])" }),
        (#"Block (.+)"#, { g in "Bloquer \(g[0])" }),
        (#"More options: (.+)"#, { g in "Plus d'options : \(g[0])" }),
        (#"(.+), photo (\d+) of (\d+)"#, { g in "\(g[0]), photo \(g[1]) de \(g[2])" }),
        (#"Photo (\d+) of (\d+) of (.+)"#, { g in "Photo \(g[0]) de \(g[1]) de \(g[2])" }),
        (#"Show photo (\d+) of (\d+)"#, { g in "Afficher la photo \(g[0]) de \(g[1])" }),
        (#"Open photo (\d+) of (\d+)"#, { g in "Ouvrir la photo \(g[0]) de \(g[1])" }),
        (#"All photos \((\d+)\)"#, { g in "Toutes les photos (\(g[0]))" }),
        (#"Remove photo (\d+)"#, { g in "Retirer la photo \(g[0])" }),
        (#"Photo (\d+)"#, { g in "Photo \(g[0])" }),
        (#"(\d+) (?:person likes|people like) you\. Like back for an instant match\."#, { g in "\(g[0]) personne\(s(g[0])) vous aime\((s(g[0]).isEmpty ? "" : "nt")). Aimez en retour pour un jumelage instantané." }),
        (#"Active (.+) ago"#, { g in "Actif \(agoFr(g[0]))" }),
        (#"about (\d+) km away"#, { g in "à environ \(g[0]) km" }),
        (#"within 5 km"#, { g in "à moins de 5 km" }),
        (#"✈ Passport: visiting (.+) until (.+)"#, { g in "✈ Passeport : en visite à \(g[0]) jusqu'au \(g[1])" }),
        (#"✈ Passport: (.+)"#, { g in "✈ Passeport : \(g[0])" }),
        (#"About (.+)"#, { g in "À propos de \(g[0])" }),
        (#"Message (.+)"#, { g in "Écrire à \(g[0])" }),
        (#"Pass on (.+)"#, { g in "Passer \(g[0])" }),
        (#"Save (.+) for later"#, { g in "Garder \(g[0]) pour plus tard" }),
        (#"Like (.+)"#, { g in "Aimer \(g[0])" }),
        (#"Saved\. Find (.+) in Matches whenever you are ready\."#, { g in "Gardé. Retrouvez \(g[0]) dans Jumelages quand vous serez prêt." }),
        (#"Filters \((\d+)\)"#, { g in "Filtres (\(g[0]))" }),
        (#"Only my city"#, { g in "Seulement ma ville" }),
        (#"Only (.+)"#, { g in "Seulement \(g[0])" }),
        (#"Bring back (.+)"#, { g in "Revoir \(g[0])" }),
        (#"(\d+) likes? left today"#, { g in "Encore \(g[0]) J'aime aujourd'hui" }),
        (#"(\d+) of (\d+) founding members so far"#, { g in "\(g[0]) des \(g[1]) membres fondateurs jusqu'ici" }),
        (#"You are on the list for (.+)"#, { g in "Vous êtes sur la liste pour : \(tt(g[0]))" }),
        (#"Oh Snapp is open in Canada and the United States today\. We open each new country when (.+) people there have joined\."#, { g in "Oh Snapp est ouvert au Canada et aux États-Unis aujourd'hui. Nous ouvrons chaque nouveau pays quand \(g[0]) personnes de ce pays se sont inscrites." }),
        (#"(\d+) of (\d+) so far in (.+)\."#, { g in "\(g[0]) sur \(g[1]) jusqu'ici : \(tt(g[2]))." }),
        (#"Open (.+)'s full profile"#, { g in "Ouvrir le profil complet de \(g[0])" }),
        (#"See (.+)'s full profile"#, { g in "Voir le profil complet de \(g[0])" }),
        (#"Open (.+)'s profile"#, { g in "Ouvrir le profil de \(g[0])" }),
        (#"(\d+) photos"#, { g in "\(g[0]) photos" }),
        (#"(\d+) shared interests?"#, { g in "\(g[0]) intérêt\(s(g[0])) en commun" }),
        (#"(\d+)% (.+)"#, { g in "\(g[0]) % \(tt(g[1]))" }),
        (#"It shows once (.+) takes the quiz\."#, { g in "Il s'affiche une fois que \(g[0]) a fait le quiz." }),
        (#"Question (\d+) of (\d+)"#, { g in "Question \(g[0]) de \(g[1])" }),
        (#"(\d+) of (\d+)"#, { g in "\(g[0]) de \(g[1])" }),
        (#"Nice! (\d+) answered"#, { g in "Bravo! \(g[0]) réponses" }),
        (#"You said yes to (\d+)\. When someone says yes back, it's a match\."#, { g in "Vous avez dit oui à \(g[0]) personne\(s(g[0])). Quand quelqu'un vous dit oui en retour, c'est un jumelage." }),
        (#"Same goal: (.+)"#, { g in "Même objectif : \(tt(g[0].capFirst).lowercased())" }),
        (#"ages (\d+)–(\d+)"#, { g in "\(g[0]) à \(g[1]) ans" }),
        (#"Oh Snapp (\S+) · developed by zGenMedia"#, { g in "Oh Snapp \(g[0]) · développé par zGenMedia" }),
        (#"I have a VIP invite to Oh Snapp, the app where redheads and Black singles meet\. Only (\d+) VIP places exist\. Here is yours: (\S+)"#, { g in "J'ai une invitation VIP pour Oh Snapp, l'application où les roux et les célibataires noirs se rencontrent. Il n'existe que \(g[0]) places VIP. Voici la tienne : \(g[1])" }),
        (#"I'm on Oh Snapp, the app where redheads and Black singles meet\. Join me: (\S+)"#, { g in "Je suis sur Oh Snapp, l'application où les roux et les célibataires noirs se rencontrent. Rejoins-moi : \(g[0])" }),
        (#"You were invited by (.+)\. ?(.*)"#, { g in "Vous avez été invité par \(g[0]). \(tt(g[1]))".trimmingCharacters(in: .whitespaces) }),
        (#"The link below is a VIP invite: the people you bring in become VIPs too\. (\d+) of (\d+) VIP places are left\."#, { g in "Le lien ci-dessous est une invitation VIP : les personnes que vous amenez deviennent VIP elles aussi. Il reste \(g[0]) des \(g[1]) places VIP." }),
        (#"Invited you: (.+)"#, { g in "Vous a invité : \(g[0])" }),
        (#"People you brought in \((\d+)\)"#, { g in "Personnes que vous avez amenées (\(g[0]))" }),
        (#"Consent history (.)"#, { g in "Historique des consentements \(g[0])" }),
        (#"(.+): (Matching on community|Distance|News emails|Photo check) (on|off)"#, { g in "\(g[0]) : \(tt(g[1] + " " + g[2]))" }),
        (#"sent (.+)"#, { g in "envoyée le \(g[0])" }),
        (#"Your Passport is set to (.+) until (.+)\. Discover and Meet-ups show people there\."#, { g in "Votre Passeport est réglé sur \(g[0]) jusqu'au \(g[1]). Découvrir et Sorties montrent les gens de cet endroit." }),
        (#"✈ Your Passport is set to (.+), so meet-ups there show first\."#, { g in "✈ Votre Passeport est réglé sur \(g[0]) : les sorties de cet endroit s'affichent en premier." }),
        (#"No meet-ups in this area yet"#, { g in "Pas encore de sorties dans ce secteur" }),
        (#"No meet-ups yet"#, { g in "Pas encore de sorties" }),
        (#"Chosen: (.+)"#, { g in "Choisie : \(g[0])" }),
        (#"Hosted by (.+)"#, { g in "Organisée par \(g[0])" }),
        (#"(\d+) going"#, { g in "\(g[0]) participant\(s(g[0]))" }),
        (#"You must be (\d+) or older to join where you live"#, { g in "Vous devez avoir \(g[0]) ans ou plus pour vous inscrire là où vous vivez" }),
        (#"Step (\d+) of 5: (.+)"#, { g in "Étape \(g[0]) de 5 : \(tt(g[1]))" }),
        (#"(\d+) things are still needed\. They are marked below\."#, { g in "Il manque encore \(g[0]) éléments. Ils sont indiqués ci-dessous." }),
        (#"Likes you \((\d+)\)"#, { g in "Vous aiment (\(g[0]))" }),
        (#"Viewed you \((\d+)\)"#, { g in "Ont vu votre profil (\(g[0]))" }),
        (#"(\d+[mhd]) ago"#, { g in agoFr(g[0]) }),
        (#"People you passed on \((\d+)\) (.)"#, { g in "Personnes que vous avez passées (\(g[0])) \(g[1])" }),
        (#"You matched just now\. Get to know each other here first, meet somewhere public, and keep money out of it\."#, { g in "Vous venez d'être jumelés. Apprenez d'abord à vous connaître ici, rencontrez-vous dans un lieu public et ne mêlez jamais l'argent à tout ça." }),
        (#"You matched (.+) ago\. Get to know each other here first, meet somewhere public, and keep money out of it\."#, { g in "Jumelés \(agoFr(g[0])). Apprenez d'abord à vous connaître ici, rencontrez-vous dans un lieu public et ne mêlez jamais l'argent à tout ça." }),
        (#"Say hi to (.+)…"#, { g in "Dites bonjour à \(g[0])…" }),
        (#"(\d+) / 600"#, { g in "\(g[0]) / 600" }),
        (#"(.+) · VIP"#, { g in "\(g[0]) · VIP" }),
        (#"(.+), chosen"#, { g in "\(tt(g[0])), choisi" }),
        // v37 chat
        (#"(\d+) unread messages"#, { g in "\(g[0]) messages non lus" }),
        (#"Messages disappear (\d+) days after they are sent\. Photos and videos disappear once they are opened\."#, { g in "Les messages disparaissent \(g[0]) jours après leur envoi. Les photos et les vidéos disparaissent dès qu'elles sont ouvertes." }),
        (#"Messages disappear (\d+) days after they are sent\."#, { g in "Les messages disparaissent \(g[0]) jours après leur envoi." }),
        (#"Disappears in (\d+) days"#, { g in "Disparaît dans \(g[0]) jours" }),
        (#"Turn off chat with (.+)\?"#, { g in "Désactiver la conversation avec \(g[0])?" }),
        (#"Turn off chat with (.+)"#, { g in "Désactiver la conversation avec \(g[0])" }),
        (#"You look offline to (.+)\."#, { g in "Vous paraissez hors ligne pour \(g[0])." }),
        (#"Messages (.+) sends are held back until you turn chat on again\."#, { g in "Les messages de \(g[0]) sont retenus jusqu'à ce que vous réactiviez la conversation." }),
        (#"(.+) is not told, and you stay matched\. This is not a block: you can turn chat back on at any time from the ••• menu\."#, { g in "\(g[0]) n'est pas averti·e, et vous restez jumelés. Ce n'est pas un blocage : vous pouvez réactiver la conversation en tout temps à partir du menu •••." }),
        (#"Chat is on again with (.+)"#, { g in "Conversation réactivée avec \(g[0])" }),
        (#"Chat is off with (.+)"#, { g in "Conversation désactivée avec \(g[0])" }),
        (#"Show older chats \((\d+)\)"#, { g in "Voir les conversations plus anciennes (\(g[0]))" }),
    ]
}

/// The language list that opens from a language button (Welcome, Me), like the website's 🌐 menu. Names stay in their own language.
struct LangMenu<L: View>: View {
    @ObservedObject private var fr = Fr.shared
    @ViewBuilder let label: () -> L
    var body: some View {
        Menu {
            ForEach(Fr.langs.indices, id: \.self) { i in
                let l = Fr.langs[i]
                Button { if l.0 != fr.lang { fr.set(l.0) } } label: {
                    if l.0 == fr.lang { Label(l.1, systemImage: "checkmark") } else { Text(verbatim: l.1) }
                }
            }
        } label: { label() }
    }
}

