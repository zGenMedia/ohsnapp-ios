import Foundation

/// One city in the site's city list (used for distance, Passport and meet-ups).
struct City: Decodable, Hashable {
    let name: String
    let region: String
    let lat: Double
    let lng: Double
}

/// An ordered list of (key, label) pairs, like the website's lists.
struct Pairs: Decodable {
    let items: [(String, String)]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [(String, String)] = []
        while !c.isAtEnd {
            var p = try c.nestedUnkeyedContainer()
            out.append((try p.decode(String.self), try p.decode(String.self)))
        }
        items = out
    }
    init(items: [(String, String)]) { self.items = items }
    subscript(_ k: String?) -> String? { guard let k else { return nil }; return items.first { $0.0 == k }?.1 }
    var keys: [String] { items.map(\.0) }
}

struct QuizItem: Decodable { let q: String; let options: [String] }

/// The site's lists, read from lists.json (made from live/app.js by ios/tools/mklists.js). Never edit by hand.
struct ListsData: Decodable {
    let community, communityShort, look, genders, intents, reasons, provinces, usStates: Pairs
    let prompts, homeCountries, otherCountries: [String]
    let cities, usCities: [City]
    let requestKinds, education, langs, interests, hasKids, wantsKids, drinking, smoking, heard, exitReasons: Pairs
    let quiz: [QuizItem]
    let safetyWords: String
    let ethnicity: Pairs
    /// The wider world list of spoken languages (v47, the site's LANGS_MORE).
    let langsMore: Pairs
    /// English country name -> ISO code (for regions.json).
    let countryCode: [String: String]

    enum CodingKeys: String, CodingKey {
        case community, communityShort, look, genders, intents, reasons, provinces, usStates, prompts, homeCountries, otherCountries,
             cities, usCities, requestKinds, education, langs, interests, hasKids, wantsKids, drinking, smoking, heard, exitReasons, quiz, safetyWords,
             ethnicity, countryCode, langsMore
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        community = try c.decode(Pairs.self, forKey: .community); communityShort = try c.decode(Pairs.self, forKey: .communityShort)
        look = try c.decode(Pairs.self, forKey: .look); genders = try c.decode(Pairs.self, forKey: .genders)
        intents = try c.decode(Pairs.self, forKey: .intents); reasons = try c.decode(Pairs.self, forKey: .reasons)
        provinces = try c.decode(Pairs.self, forKey: .provinces); usStates = try c.decode(Pairs.self, forKey: .usStates)
        prompts = try c.decode([String].self, forKey: .prompts); homeCountries = try c.decode([String].self, forKey: .homeCountries)
        otherCountries = try c.decode([String].self, forKey: .otherCountries)
        cities = try c.decode([City].self, forKey: .cities); usCities = try c.decode([City].self, forKey: .usCities)
        requestKinds = try c.decode(Pairs.self, forKey: .requestKinds); education = try c.decode(Pairs.self, forKey: .education)
        langs = try c.decode(Pairs.self, forKey: .langs); interests = try c.decode(Pairs.self, forKey: .interests)
        hasKids = try c.decode(Pairs.self, forKey: .hasKids); wantsKids = try c.decode(Pairs.self, forKey: .wantsKids)
        drinking = try c.decode(Pairs.self, forKey: .drinking); smoking = try c.decode(Pairs.self, forKey: .smoking)
        heard = try c.decode(Pairs.self, forKey: .heard); exitReasons = try c.decode(Pairs.self, forKey: .exitReasons)
        quiz = try c.decode([QuizItem].self, forKey: .quiz); safetyWords = try c.decode(String.self, forKey: .safetyWords)
        ethnicity = try c.decode(Pairs.self, forKey: .ethnicity); countryCode = try c.decode([String: String].self, forKey: .countryCode)
        langsMore = (try? c.decode(Pairs.self, forKey: .langsMore)) ?? Pairs(items: [])
    }
}

enum Lists {
    static let data: ListsData = {
        guard let url = Bundle.main.url(forResource: "lists", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let v = try? JSONDecoder().decode(ListsData.self, from: d) else { fatalError("lists.json missing from the app") }
        return v
    }()
    /// Which communities each community option counts as (e.g. "both" = redhead and black).
    static let communitySet: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "lists", withExtension: "json"), let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = o["communitySet"] as? [[Any]] else { return [:] }
        var m: [String: [String]] = [:]
        for p in a where p.count == 2 { if let k = p[0] as? String, let v = p[1] as? [String] { m[k] = v } }
        return m
    }()
    /// Distance choices: nil = anywhere.
    static let km: [(Int?, String)] = {
        guard let url = Bundle.main.url(forResource: "lists", withExtension: "json"), let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = o["km"] as? [[Any]] else { return [] }
        return a.compactMap { p in p.count == 2 ? ((p[0] as? NSNumber)?.intValue, p[1] as? String ?? "") : nil }
    }()
    static var community: Pairs { data.community }
    static var communityShort: Pairs { data.communityShort }
    static var look: Pairs { data.look }
    static var genders: Pairs { data.genders }
    static var intents: Pairs { data.intents }
    static var prompts: [String] { data.prompts }
    static var reasons: Pairs { data.reasons }
    static var provinces: Pairs { data.provinces }
    static var usStates: Pairs { data.usStates }
    static var homeCountries: [String] { data.homeCountries }
    static var otherCountries: [String] { data.otherCountries }
    static var cities: [City] { data.cities }
    static var usCities: [City] { data.usCities }
    static var requestKinds: Pairs { data.requestKinds }
    static var education: Pairs { data.education }
    static var langs: Pairs { data.langs }
    static var langsMore: Pairs { data.langsMore }
    /// Every spoken language the app knows (the short list, then the wider one): for showing a profile.
    static var allLangs: Pairs { Pairs(items: data.langs.items + data.langsMore.items) }
    static var interests: Pairs { data.interests }
    static var hasKids: Pairs { data.hasKids }
    static var wantsKids: Pairs { data.wantsKids }
    static var drinking: Pairs { data.drinking }
    static var smoking: Pairs { data.smoking }
    static var heard: Pairs { data.heard }
    static var exitReasons: Pairs { data.exitReasons }
    static var quiz: [QuizItem] { data.quiz }
    static var safetyWords: String { data.safetyWords }
    static var ethnicity: Pairs { data.ethnicity }
    static var countryCode: [String: String] { data.countryCode }
}
