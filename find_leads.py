#!/usr/bin/env python3
"""Find local businesses that (probably) have no website. 100% free: no API keys, no accounts.

Sources:
  1. OpenStreetMap (Overpass + Nominatim): the business list, with phone/email/hours where mapped
  2. Domain probing: for each candidate, guess likely domains (joinedname.com, etc.) and check whether a live
     page exists that shows the business's name or phone number. This catches sites OSM doesn't know about.
Settings come from environment variables (see README).
"""
import csv, json, math, os, re, socket, ssl, sys, urllib.parse, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor
from collections import Counter
from urllib.parse import urlparse

UA = "nosite-finder/2.0 (open-source github action)"
LOCATION = os.environ.get("LOCATION", "").strip()
CATEGORIES = [c.strip().lower() for c in os.environ.get("CATEGORIES", "plumber,electrician,restaurant").split(",") if c.strip()]
RADIUS_KM = min(float(os.environ.get("RADIUS_KM", "10") or 10), 50)
INCLUDE_SOCIAL = os.environ.get("INCLUDE_SOCIAL_ONLY", "true").lower() == "true"
INCLUDE_DEAD = os.environ.get("INCLUDE_DEAD_SITES", "true").lower() == "true"
REQUIRE_PHONE = os.environ.get("REQUIRE_CONTACT", "true").lower() == "true"
PROBE = os.environ.get("PROBE_DOMAINS", "true").lower() == "true"
OUT = os.environ.get("OUT_DIR", "output")

SOCIAL = ("facebook.com", "fb.com", "fb.me", "instagram.com", "linktr.ee", "linktree.com", "tiktok.com", "x.com",
          "twitter.com", "yelp.com", "business.site", "square.site", "wixsite.com", "weebly.com", "godaddysites.com",
          "carrd.co", "booksy.com", "vagaro.com", "fresha.com", "youtube.com", "google.com", "goo.gl")
STOP = {"llc", "inc", "co", "the", "and", "of", "company", "corp", "ltd", "pllc", "bros", "sons"}
PARKED = ("domain is for sale", "buy this domain", "this domain may be for sale", "domain for sale", "parked free",
          "coming soon", "under construction", "default web page", "index of /", "sedo.com", "hugedomains")

# category -> OSM (key, value regex)
OSM = {
    "plumber": ("craft", "plumber"), "electrician": ("craft", "electrician"), "hvac": ("craft", "hvac"),
    "roofer": ("craft", "roofer"), "carpenter": ("craft", "carpenter"), "painter": ("craft", "painter"),
    "landscaper": ("craft", "gardener"), "locksmith": ("craft", "locksmith"), "cleaner": ("shop", "dry_cleaning|laundry"),
    "restaurant": ("amenity", "restaurant"), "cafe": ("amenity", "cafe"), "bar": ("amenity", "bar|pub"),
    "fast food": ("amenity", "fast_food"), "bakery": ("shop", "bakery"), "pizza": ("cuisine", "pizza"),
    "barber": ("shop", "hairdresser"), "hair salon": ("shop", "hairdresser"), "nail salon": ("shop", "beauty"),
    "florist": ("shop", "florist"), "mechanic": ("shop", "car_repair"), "auto repair": ("shop", "car_repair"),
    "tire shop": ("shop", "tyres"), "car wash": ("amenity", "car_wash"), "dentist": ("amenity", "dentist"),
    "gym": ("leisure", "fitness_centre"), "tattoo": ("shop", "tattoo"), "pet groomer": ("shop", "pet_grooming"),
    "boutique": ("shop", "clothes|boutique"), "photographer": ("craft", "photographer"), "daycare": ("amenity", "kindergarten|childcare"),
    "lawyer": ("office", "lawyer"), "accountant": ("office", "accountant"), "real estate": ("office", "estate_agent"),
}


def http(url, data=None, headers=None, method=None, timeout=30, limit=300_000):
    h = {"User-Agent": UA}
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read(limit).decode("utf-8", "replace")


def host(u):
    try:
        return (urlparse(u if "//" in u else "//" + u).hostname or "").lower().removeprefix("www.")
    except ValueError:
        return ""


def in_list(h, lst):
    return any(h == d or h.endswith("." + d) for d in lst)


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def tokens(name):
    return [t for t in re.findall(r"[a-z0-9]+", name.lower()) if t not in STOP]


def digits(s):
    return re.sub(r"\D", "", s or "")[-10:]


def geocode(q):
    j = json.loads(http("https://nominatim.openstreetmap.org/search?" + urllib.parse.urlencode(
        {"q": q, "format": "json", "limit": 1})))
    if not j:
        sys.exit(f"Could not geocode: {q}")
    return float(j[0]["lat"]), float(j[0]["lon"])


def overpass(lat, lon, cats):
    r = int(RADIUS_KM * 1000)
    parts = []
    for c in cats:
        k, v = OSM[c] if c in OSM else (c.split("=", 1) if "=" in c else (None, None))
        if k:
            parts.append(f'nwr(around:{r},{lat},{lon})["{k}"~"^({v})$"]["name"];')
    if not parts:
        sys.exit("No usable categories. Use names like plumber, restaurant, or raw OSM tags like shop=bakery.")
    q = "[out:json][timeout:120];(" + "".join(parts) + ");out center tags;"
    last = None
    for ep in ("https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter",
               "https://overpass.private.coffee/api/interpreter"):
        try:
            return json.loads(http(ep, urllib.parse.urlencode({"data": q}).encode(), method="POST", timeout=150, limit=50_000_000))
        except Exception as e:
            last = e
            print(f"  overpass {ep} failed: {e}", file=sys.stderr)
    sys.exit(f"All Overpass servers failed: {last}")


def category_of(tags):
    for c in CATEGORIES:
        k, v = OSM.get(c, c.split("=", 1) if "=" in c else (None, None))
        if k and re.fullmatch(v, tags.get(k, "")):
            return c
    return ""


def fetch_page(url):
    ctx = ssl.create_default_context()
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (compatible; nosite-finder)"})
    with urllib.request.urlopen(req, timeout=12, context=ctx) as r:
        return r.read(250_000).decode("utf-8", "replace")


def guess_domains(name, city):
    t = tokens(name)
    full, c = "".join(t), norm(city)
    bases = {full, "".join(t[:2]), "-".join(t)} if len(t) > 1 else {full}
    bases |= {full + c, full + "inc", full + "llc"}
    bases = {b for b in bases if len(b) >= 5}
    return [f"{b}.{tld}" for b in sorted(bases) for tld in ("com", "net", "org")][:14]


def probe(b, city):
    """Return a URL if a live page for guessed domain clearly belongs to this business."""
    name_l, ph = b["name"].lower(), digits(b["phone"])
    toks = [t for t in tokens(b["name"]) if len(t) > 2]
    for d in guess_domains(b["name"], city):
        try:
            socket.gethostbyname(d)
        except OSError:
            continue
        for scheme in ("https://", "http://"):
            try:
                page = fetch_page(scheme + d)
            except Exception:
                continue
            low = page.lower()
            if any(p in low for p in PARKED):
                break
            pd = re.sub(r"\D", "", page)
            hit = name_l in low or (ph and len(ph) == 10 and ph in pd) or \
                  (len(toks) >= 2 and sum(t in low for t in toks) == len(toks) and norm(city) in norm(low))
            if hit:
                return scheme + d
            break
    return ""


def alive(url):
    h = host(url)
    try:
        socket.gethostbyname(h)
    except OSError:
        return False
    try:
        fetch_page(url if url.startswith("http") else "https://" + url)
        return True
    except urllib.error.HTTPError as e:
        return e.code not in (404, 410, 521, 522, 523, 525)
    except Exception:
        return False


def main():
    if not LOCATION:
        sys.exit("LOCATION is empty.")
    lat, lon = geocode(LOCATION)
    city = LOCATION.split(",")[0]
    print(f"{LOCATION} -> {lat:.4f},{lon:.4f}; categories {CATEGORIES}; radius {RADIUS_KM} km")
    els = overpass(lat, lon, CATEGORIES).get("elements", [])
    print(f"OSM returned {len(els)} named businesses")

    names = Counter(norm(e["tags"]["name"]) for e in els)
    stats, cands, seen = Counter(), [], set()
    for e in els:
        t = e["tags"]
        c = e.get("center") or {"lat": e.get("lat"), "lon": e.get("lon")}
        key = (norm(t["name"]), round(c.get("lat") or 0, 3), round(c.get("lon") or 0, 3))
        if key in seen or c.get("lat") is None:
            continue
        seen.add(key)
        if names[norm(t["name"])] >= 4:
            stats["chain"] += 1
            continue
        site = next((t[k] for k in ("website", "contact:website", "url", "contact:url") if t.get(k)), "")
        social = next((t[k] for k in ("contact:facebook", "facebook", "contact:instagram", "instagram") if t.get(k)), "")
        phone = t.get("phone") or t.get("contact:phone") or ""
        email = t.get("email") or t.get("contact:email") or ""
        b = {"name": t["name"], "category": category_of(t), "phone": phone, "email": email,
             "address": " ".join(filter(None, [t.get("addr:housenumber"), t.get("addr:street"), t.get("addr:city")])),
             "hours": t.get("opening_hours", ""), "website": site, "social": social,
             "map_url": f"https://www.openstreetmap.org/?mlat={c['lat']}&mlon={c['lon']}#map=19/{c['lat']}/{c['lon']}",
             "google_check": "https://www.google.com/search?q=" + urllib.parse.quote(f'{t["name"]} {city}')}
        if site:
            h = host(site)
            if in_list(h, SOCIAL):
                b["tier"] = "social_only"
            elif INCLUDE_DEAD and not alive(site):
                b["tier"] = "dead_site"
            else:
                stats["has_site"] += 1
                continue
        else:
            b["tier"] = "social_only" if social else "no_site"
        if b["tier"] == "social_only" and not INCLUDE_SOCIAL:
            stats["social_skipped"] += 1
            continue
        if REQUIRE_PHONE and not (phone or email):
            stats["no_contact_info"] += 1
            continue
        cands.append(b)
    print(f"{len(cands)} candidates; probing domains..." if PROBE else f"{len(cands)} candidates")

    leads = []
    if PROBE:
        with ThreadPoolExecutor(8) as ex:
            res = list(ex.map(lambda b: probe(b, city) if b["tier"] == "no_site" else "", cands))
        for b, hit in zip(cands, res):
            if hit:
                stats["found_site_by_probing"] += 1
                continue
            b["probe"] = "none_found" if b["tier"] == "no_site" else "n/a"
            leads.append(b)
    else:
        for b in cands:
            b["probe"] = "skipped"
            leads.append(b)

    for b in leads:
        b["status"] = "likely_no_site" if b["tier"] == "no_site" and b["probe"] == "none_found" else \
                      "no_site_unverified" if b["tier"] == "no_site" else b["tier"]
        b["score"] = (30 if b["phone"] else 0) + (15 if b["email"] else 0) + (10 if b["hours"] else 0) + \
                     (10 if b["address"] else 0) + (10 if b["tier"] == "no_site" else 0)
    leads.sort(key=lambda b: -b["score"])

    os.makedirs(OUT, exist_ok=True)
    cols = ["status", "score", "name", "category", "phone", "email", "address", "hours", "social", "website",
            "google_check", "map_url", "probe"]
    with open(f"{OUT}/leads.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, cols, extrasaction="ignore")
        w.writeheader()
        w.writerows(leads)
    json.dump(leads, open(f"{OUT}/leads.json", "w", encoding="utf-8"), indent=1)

    by = Counter(b["status"] for b in leads)
    md = [f"## No-website leads: {LOCATION}", f"Categories: {', '.join(CATEGORIES)} | radius {RADIUS_KM:g} km", "",
          f"**{len(leads)} leads**: " + (", ".join(f"{k} {v}" for k, v in by.items()) or "none"),
          "", "Filtered out: " + (", ".join(f"{k} {v}" for k, v in stats.items()) or "nothing"), "",
          "| Status | Score | Name | Phone | Check |", "|---|---|---|---|---|"]
    md += [f"| {b['status']} | {b['score']} | {b['name']} | {b['phone']} | [Google]({b['google_check']}) |" for b in leads[:60]]
    open(f"{OUT}/summary.md", "w", encoding="utf-8").write("\n".join(md))
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8").write("\n".join(md) + "\n")
    print("\n".join(md[:7]))


if __name__ == "__main__":
    main()
