import SwiftUI

/// Every place in Canada and the US with 1,000+ people, parts of cities included (Scarborough, North York, Harlem…).
/// GeoNames (CC BY 4.0), built by tools/cities/build.js: Resources/cities-na.json is the same file as the website's
/// app/cities-na.json. Each place is [name, province or state, lat, lng], biggest first. Read once, off the main thread.
final class Places {
    static let shared = Places()
    private let lock = NSLock()
    private var list: [City]?
    private var folded: [String] = []

    var cached: [City]? { lock.lock(); defer { lock.unlock() }; return list }

    @discardableResult
    func all() -> [City] {
        lock.lock(); defer { lock.unlock() }
        if let list { return list }
        var out: [City] = []
        if let url = Bundle.main.url(forResource: "cities-na", withExtension: "json"), let d = try? Data(contentsOf: url),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rows = o["places"] as? [[Any]] {
            for r in rows where r.count == 4 {
                if let n = r[0] as? String, let g = r[1] as? String, let lat = (r[2] as? NSNumber)?.doubleValue, let lng = (r[3] as? NSNumber)?.doubleValue {
                    out.append(City(name: n, region: g, lat: lat, lng: lng))
                }
            }
        }
        if out.isEmpty { print("city list not loaded"); out = Lists.cities + Lists.usCities }
        folded = out.map { fold($0.name) }
        list = out
        return out
    }

    /// Loads the list in the background, then calls back on the main thread.
    func load(_ done: @escaping () -> Void) {
        if cached != nil { done(); return }
        DispatchQueue.global(qos: .userInitiated).async { self.all(); DispatchQueue.main.async(execute: done) }
    }

    /// Places whose name starts with what was typed (or a later word does: "york" finds North York), biggest first.
    /// "Toronto, ON" narrows to Ontario; regions (one country's codes, or one province) narrows too; nil = both countries.
    func find(_ q: String, regions: [String]?, max: Int = 8) -> [City] {
        guard let l = cached else { return [] }
        var f = fold(q); var want: String?
        if let m = f.range(of: #",\s*[a-z]{2}$"#, options: .regularExpression) {
            want = String(f[m]).replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces).uppercased()
            f = String(f[..<m.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if f.isEmpty { return [] }
        var a: [City] = [], b: [City] = []
        for (i, c) in l.enumerated() {
            if let regions, !regions.contains(c.region) { continue }
            if let want, c.region != want { continue }
            let n = folded[i]
            if n.hasPrefix(f) { a.append(c); if a.count >= max { break } }
            else if b.count < max && (n.contains(" " + f) || n.contains("-" + f)) { b.append(c) }
        }
        return Array((a + b).prefix(max))
    }

    /// The place saved as "Name, XX", if it is in the list.
    func byLabel(_ label: String?) -> City? {
        guard let label, !label.isEmpty else { return nil }
        return all().first { cityLabel($0) == label }
    }

    /// The place at exactly these coordinates (a saved "nearest city").
    func at(_ lat: Double?, _ lng: Double?) -> City? {
        guard let lat, let lng else { return nil }
        return all().first { $0.lat == lat && $0.lng == lng }
    }
}

/// The province or state codes of one country (sign-up and profile), for narrowing suggestions.
func regionsOf(_ country: String?, _ province: String?) -> [String] {
    if let province, !province.isEmpty { return [province] }
    if country == "United States" { return Lists.usStates.keys }
    if country == nil || country == "Canada" { return Lists.provinces.keys }
    return []
}

/// A city box with suggestions as you type, from the whole Canada + US list (website: cityBox in app.js).
struct PlaceSearch: View {
    let label: String
    let picked: City?
    var regions: [String]? = nil
    let onPick: (City?) -> Void
    @State private var q = ""
    @State private var ready = Places.shared.cached != nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(label)
            Field(label: "Find a city", text: $q, hint: "Type a city, for example Montréal")
            let hits = ready ? Places.shared.find(q, regions: regions) : []
            if !hits.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(hits, id: \.self) { c in Chip(cityLabel(c), selected: c == picked, verbatim: true) { onPick(c); q = "" } }
                }
                Muted("Places from GeoNames")
            } else if ready && !fold(q).isEmpty {
                Muted("No city by that name yet. Try a nearby bigger city.")
            }
            if let c = picked {
                Text(L("Chosen: \(cityLabel(c))")).font(Fonts.bold()).foregroundColor(Brand.pink)
            }
        }
        .onAppear { Places.shared.load { ready = true } }
    }
}
