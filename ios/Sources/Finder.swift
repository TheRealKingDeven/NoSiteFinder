import Foundation

struct Lead: Identifiable {
    let id = UUID()
    var name: String
    var category: String
    var phone: String
    var email: String
    var address: String
    var status: String
    var score: Int
    var googleURL: URL?
}

enum FinderError: LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let m) = self { return m }; return nil }
}

enum Finder {
    static let osm: [String: (String, String)] = [
        "plumber": ("craft", "plumber"), "electrician": ("craft", "electrician"), "hvac": ("craft", "hvac"),
        "roofer": ("craft", "roofer"), "carpenter": ("craft", "carpenter"), "painter": ("craft", "painter"),
        "landscaper": ("craft", "gardener"), "locksmith": ("craft", "locksmith"),
        "restaurant": ("amenity", "restaurant"), "cafe": ("amenity", "cafe"), "bar": ("amenity", "bar|pub"),
        "fast food": ("amenity", "fast_food"), "bakery": ("shop", "bakery"), "barber": ("shop", "hairdresser"),
        "hair salon": ("shop", "hairdresser"), "nail salon": ("shop", "beauty"), "florist": ("shop", "florist"),
        "mechanic": ("shop", "car_repair"), "auto repair": ("shop", "car_repair"), "tire shop": ("shop", "tyres"),
        "car wash": ("amenity", "car_wash"), "dentist": ("amenity", "dentist"), "gym": ("leisure", "fitness_centre"),
        "tattoo": ("shop", "tattoo"), "pet groomer": ("shop", "pet_grooming"), "boutique": ("shop", "clothes|boutique"),
        "lawyer": ("office", "lawyer"), "accountant": ("office", "accountant"), "real estate": ("office", "estate_agent"),
    ]
    static let social = ["facebook.com", "fb.com", "fb.me", "instagram.com", "linktr.ee", "linktree.com", "tiktok.com",
                         "x.com", "twitter.com", "yelp.com", "business.site", "square.site", "wixsite.com",
                         "weebly.com", "godaddysites.com", "carrd.co", "booksy.com", "vagaro.com", "fresha.com",
                         "youtube.com", "google.com", "goo.gl"]
    static let stop: Set<String> = ["llc", "inc", "co", "the", "and", "of", "company", "corp", "ltd", "pllc", "bros", "sons"]
    static let parked = ["domain is for sale", "buy this domain", "domain for sale", "sedo.com", "hugedomains",
                         "coming soon", "under construction", "index of /"]

    static func fetch(_ req: URLRequest) async throws -> Data {
        var r = req
        r.setValue("nosite-finder-ios/1.0", forHTTPHeaderField: "User-Agent")
        let (d, _) = try await URLSession.shared.data(for: r)
        return d
    }

    static func geocode(_ q: String) async throws -> (Double, Double) {
        var c = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "format", value: "json"), .init(name: "limit", value: "1")]
        let d = try await fetch(URLRequest(url: c.url!))
        guard let arr = try JSONSerialization.jsonObject(with: d) as? [[String: Any]], let f = arr.first,
              let la = Double(f["lat"] as? String ?? ""), let lo = Double(f["lon"] as? String ?? "")
        else { throw FinderError.msg("Couldn't find that location.") }
        return (la, lo)
    }

    static func overpass(lat: Double, lon: Double, radiusM: Int, cats: [String]) async throws -> [[String: Any]] {
        var parts = ""
        for c in cats {
            var kv: (String, String)? = osm[c]
            if kv == nil, c.contains("=") {
                let p = c.split(separator: "=", maxSplits: 1).map(String.init)
                kv = (p[0], p[1])
            }
            if let (k, v) = kv { parts += "nwr(around:\(radiusM),\(lat),\(lon))[\"\(k)\"~\"^(\(v))$\"][\"name\"];" }
        }
        if parts.isEmpty { throw FinderError.msg("No usable categories. Try: plumber, barber, restaurant, or shop=bakery") }
        let q = "[out:json][timeout:90];(\(parts));out center tags;"
        let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
        for ep in ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter"] {
            var r = URLRequest(url: URL(string: ep)!)
            r.httpMethod = "POST"
            r.timeoutInterval = 120
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = "data=\(enc)".data(using: .utf8)
            if let d = try? await fetch(r),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let els = j["elements"] as? [[String: Any]] { return els }
        }
        throw FinderError.msg("OpenStreetMap servers are busy. Try again, or use a smaller radius.")
    }

    static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func tokens(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init).filter { !stop.contains($0) }
    }
    static func host(_ s: String) -> String {
        let u = URL(string: s.contains("//") ? s : "https://" + s)
        return (u?.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
    }
    static func isSocial(_ h: String) -> Bool { social.contains { h == $0 || h.hasSuffix("." + $0) } }
    static func digits(_ s: String) -> String { String(s.filter(\.isNumber).suffix(10)) }

    static func page(_ url: String) async -> String? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u)
        r.timeoutInterval = 8
        guard let d = try? await fetch(r) else { return nil }
        return String(decoding: d.prefix(250_000), as: UTF8.self)
    }

    static func guessDomains(_ name: String, city: String) -> [String] {
        let t = tokens(name), full = t.joined(), c = norm(city)
        var bases: Set<String> = [full, full + c, full + "inc", full + "llc"]
        if t.count > 1 { bases.insert(t.prefix(2).joined()) }
        return bases.filter { $0.count >= 5 }.sorted().flatMap { b in ["com", "net", "org"].map { "\(b).\($0)" } }
    }

    static func probe(name: String, phone: String, city: String) async -> Bool {
        let nl = name.lowercased(), ph = digits(phone), toks = tokens(name).filter { $0.count > 2 }
        for d in guessDomains(name, city: city).prefix(12) {
            guard let p = await page("https://" + d) else { continue }
            let low = p.lowercased()
            if parked.contains(where: { low.contains($0) }) { continue }
            let pd = p.filter(\.isNumber)
            if low.contains(nl) || (ph.count == 10 && pd.contains(ph)) ||
                (toks.count >= 2 && toks.allSatisfy { low.contains($0) } && norm(low).contains(norm(city))) { return true }
        }
        return false
    }

    static func run(location: String, categories: [String], radiusKm: Double, requireContact: Bool,
                    probeDomains: Bool, includeSocial: Bool, progress: @escaping @MainActor (String) -> Void) async throws -> [Lead] {
        await progress("Locating \(location)…")
        let (lat, lon) = try await geocode(location)
        let city = location.split(separator: ",").first.map(String.init) ?? location
        await progress("Searching OpenStreetMap…")
        let els = try await overpass(lat: lat, lon: lon, radiusM: Int(min(radiusKm, 50) * 1000), cats: categories)

        var counts: [String: Int] = [:]
        for e in els { if let t = e["tags"] as? [String: String], let n = t["name"] { counts[norm(n), default: 0] += 1 } }

        var seen = Set<String>(), cands: [Lead] = []
        for e in els {
            guard let t = e["tags"] as? [String: String], let name = t["name"] else { continue }
            let key = norm(name) + (t["addr:street"] ?? "") + (t["addr:housenumber"] ?? "")
            if !seen.insert(key + String(e["id"] as? Int ?? 0)).inserted || counts[norm(name)]! >= 4 { continue }
            let site = ["website", "contact:website", "url", "contact:url"].compactMap { t[$0] }.first ?? ""
            let soc = ["contact:facebook", "facebook", "contact:instagram", "instagram"].compactMap { t[$0] }.first ?? ""
            let phone = t["phone"] ?? t["contact:phone"] ?? "", email = t["email"] ?? t["contact:email"] ?? ""
            var status = "no_site"
            if !site.isEmpty {
                if isSocial(host(site)) { status = "social_only" } else { continue }
            } else if !soc.isEmpty { status = "social_only" }
            if status == "social_only" && !includeSocial { continue }
            if requireContact && phone.isEmpty && email.isEmpty { continue }
            let cat = categories.first { c in
                guard let (k, v) = osm[c] else { return false }
                return t[k].map { $0.range(of: "^(\(v))$", options: .regularExpression) != nil } ?? false
            } ?? ""
            let addr = [t["addr:housenumber"], t["addr:street"], t["addr:city"]].compactMap { $0 }.joined(separator: " ")
            let score = (phone.isEmpty ? 0 : 30) + (email.isEmpty ? 0 : 15) + (t["opening_hours"] == nil ? 0 : 10) +
                        (addr.isEmpty ? 0 : 10) + (status == "no_site" ? 10 : 0)
            let q = "\(name) \(city)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            cands.append(Lead(name: name, category: cat, phone: phone, email: email, address: addr, status: status,
                              score: score, googleURL: URL(string: "https://www.google.com/search?q=" + q)))
        }

        var leads: [Lead] = []
        if probeDomains {
            await progress("Checking \(cands.count) businesses for hidden websites…")
            var i = 0
            while i < cands.count {
                let chunk = Array(cands[i..<min(i + 8, cands.count)])
                i += 8
                await withTaskGroup(of: (Lead, Bool).self) { g in
                    for var l in chunk {
                        g.addTask {
                            if l.status != "no_site" { return (l, false) }
                            let found = await probe(name: l.name, phone: l.phone, city: city)
                            if !found { l.status = "likely_no_site" }
                            return (l, found)
                        }
                    }
                    for await (l, found) in g where !found { leads.append(l) }
                }
                await progress("Checked \(min(i, cands.count)) of \(cands.count)…")
            }
        } else {
            leads = cands.map { var l = $0; if l.status == "no_site" { l.status = "no_site_unverified" }; return l }
        }
        return leads.sorted { $0.score > $1.score }
    }

    static func csv(_ leads: [Lead]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var out = "status,score,name,category,phone,email,address,google_check\n"
        for l in leads {
            out += [l.status, String(l.score), l.name, l.category, l.phone, l.email, l.address,
                    l.googleURL?.absoluteString ?? ""].map(q).joined(separator: ",") + "\n"
        }
        return out
    }
}
