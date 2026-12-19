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
        for d in guessDomains(name, city: city).prefix(6) {
            guard let p = await page("https://" + d) else { continue }
            let low = p.lowercased()
            if parked.contains(where: { low.contains($0) }) { continue }
            let pd = p.filter(\.isNumber)
            if low.contains(nl) || (ph.count == 10 && pd.contains(ph)) ||
                (toks.count >= 2 && toks.allSatisfy { low.contains($0) } && norm(low).contains(norm(city))) { return true }
        }
        return false
    }

    static let directories = social + ["linkedin.com", "pinterest.com", "yellowpages.com", "mapquest.com", "bbb.org",
        "tripadvisor.com", "angi.com", "thumbtack.com", "nextdoor.com", "manta.com", "houzz.com", "foursquare.com",
        "wikipedia.org", "indeed.com", "glassdoor.com", "chamberofcommerce.com", "porch.com", "homeadvisor.com",
        "ubereats.com", "grubhub.com", "opentable.com", "superpages.com", "hotfrog.com", "alignable.com",
        "buildzoom.com", "birdeye.com", "restaurantji.com", "menupix.com", "allmenus.com", "zomato.com", "apple.com",
        "bing.com", "reddit.com", "groupon.com", "citysearch.com", "dnb.com", "opencorporates.com", "bizapedia.com",
        "yellowbot.com", "merchantcircle.com", "duckduckgo.com", "tiktok.com", "mapquest.com", "waze.com",
        "doordash.com", "seamless.com", "menuism.com", "zmenu.com", "sirved.com", "citysquares.com", "usacitymap.com"]
    static func isDirectory(_ h: String) -> Bool { directories.contains { h == $0 || h.hasSuffix("." + $0) } }

    /// Real web search (DuckDuckGo HTML) from the phone itself. nil = blocked/failed.
    static func ddg(_ q: String) async -> [String]? {
        var c = URLComponents(string: "https://html.duckduckgo.com/html/")!
        c.queryItems = [.init(name: "q", value: q)]
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 12
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return nil }
        let body = String(decoding: d, as: UTF8.self)
        if body.contains("anomaly") || body.contains("challenge-form") { return nil }
        guard let re = try? NSRegularExpression(pattern: "uddg=([^&\"']+)") else { return nil }
        let ns = body as NSString
        var urls: [String] = []
        for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            if let u = ns.substring(with: m.range(at: 1)).removingPercentEncoding, !urls.contains(u) { urls.append(u) }
        }
        if urls.isEmpty { return body.contains("No results") ? [] : nil }
        return urls
    }

    /// Bing HTML results as a second opinion. nil = blocked/failed.
    static func bing(_ q: String) async -> [String]? {
        var c = URLComponents(string: "https://www.bing.com/search")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "count", value: "15")]
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 12
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return nil }
        let body = String(decoding: d, as: UTF8.self)
        if body.lowercased().contains("captcha") { return nil }
        guard let re = try? NSRegularExpression(pattern: "<h2[^>]*><a[^>]*href=\"(https?://[^\"]+)\"") else { return nil }
        let ns = body as NSString
        var urls: [String] = []
        for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            var u = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
            if u.contains("bing.com/ck/a"), let r2 = u.range(of: "[&?]u=a1[^&]+", options: .regularExpression) {
                var b64 = String(u[r2].dropFirst(4)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                while b64.count % 4 != 0 { b64 += "=" }
                if let dd = Data(base64Encoded: b64), let dec = String(data: dd, encoding: .utf8) { u = dec } else { continue }
            }
            if !urls.contains(u) { urls.append(u) }
        }
        if urls.isEmpty { return body.contains("b_algo") || body.contains("No results") ? [] : nil }
        return urls
    }

    static func matches(page p: String, host h: String, name: String, phone ph: String) -> Bool {
        let low = p.lowercased()
        if parked.contains(where: { low.contains($0) }) { return false }
        if ph.count == 10 && p.filter(\.isNumber).contains(ph) { return true }
        let n = norm(name)
        guard n.count >= 4, norm(low).contains(n) else { return false }
        let sld = norm(h.split(separator: ".").dropLast().last.map(String.init) ?? h)
        if tokens(name).contains(where: { $0.count >= 4 && sld.contains($0) }) { return true }
        if let r = low.range(of: "<title[^>]*>[^<]*", options: .regularExpression), norm(String(low[r])).contains(n) { return true }
        return false
    }

    /// true = found its website, false = searched and found none, nil = search unavailable
    static func hasWebsite(name: String, phone: String, city: String) async -> Bool? {
        var queries = ["\"\(name)\" \(city)"]
        let ph = digits(phone)
        if ph.count == 10 {
            queries.append("\"\(ph.prefix(3))-\(ph.dropFirst(3).prefix(3))-\(ph.suffix(4))\"")
        }
        var anyOK = false
        for q in queries {
            let engines: [(String) async -> [String]?] = [ddg, bing]
            for engine in engines {
                guard let urls = await engine(q) else { continue }
                anyOK = true
                var checked = 0
                for u in urls {
                    let h = host(u)
                    if h.isEmpty || isDirectory(h) { continue }
                    checked += 1
                    if checked > 4 { break }
                    guard let p = await page(u) else { continue }
                    if matches(page: p, host: h, name: name, phone: ph) { return true }
                }
            }
        }
        return anyOK ? false : nil
    }

    /// 1 = has a website, 0 = verified none found, -1 = couldn't verify
    static func verify(name: String, phone: String, city: String) async -> Int {
        if await probe(name: name, phone: phone, city: city) { return 1 }
        switch await hasWebsite(name: name, phone: phone, city: city) {
        case .some(true): return 1
        case .some(false): return 0
        case .none: return -1
        }
    }

    static func run(location: String, categories: [String], radiusKm: Double, requireContact: Bool,
                    probeDomains: Bool, includeSocial: Bool, strict: Bool, progress: @escaping @MainActor (String) -> Void) async throws -> [Lead] {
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

        cands.sort { $0.score > $1.score }
        let limit = probeDomains ? min(cands.count, 40) : 0
        var leads: [Lead] = []
        var i = 0
        while i < limit {
            try Task.checkCancellation()
            let chunk = Array(cands[i..<min(i + 3, limit)])
            i += 3
            let results: [(Lead, Int)] = await withTaskGroup(of: (Lead, Int).self, returning: [(Lead, Int)].self) { g in
                for l in chunk {
                    g.addTask {
                        var l2 = l
                        let v = await verify(name: l2.name, phone: l2.phone, city: city)
                        if v == 0 { if l2.status == "no_site" { l2.status = "likely_no_site" } }
                        else if v == -1 { l2.status = l2.status == "no_site" ? "no_site_unverified" : "social_unverified" }
                        return (l2, v)
                    }
                }
                var out: [(Lead, Int)] = []
                for await r in g { out.append(r) }
                return out
            }
            for (l, v) in results where v != 1 { leads.append(l) }
            await progress("Verified \(min(i, limit)) of \(limit) with web search…")
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        for var l in cands.dropFirst(limit) {
            l.status = l.status == "no_site" ? "no_site_unverified" : "social_unverified"
            leads.append(l)
        }
        if strict && probeDomains {
            leads = leads.filter { ["likely_no_site", "social_only", "dead_site"].contains($0.status) }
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
