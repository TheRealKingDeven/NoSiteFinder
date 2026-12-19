# nosite-finder (100% free)

A GitHub Action that lists local businesses that probably have no website. No API keys, no accounts, no paid services.

## Run it
1. Push these files to a new GitHub repo (make it **public** for unlimited free Action minutes; private repos get 2,000 free minutes a month, plenty for this).
2. Actions tab > "Find businesses with no website" > Run workflow. Enter a location and categories.
3. When it finishes, the run page shows a ranked table. `leads.csv` and `leads.json` are in the **leads** artifact.

Local run: `LOCATION="Austin, TX" CATEGORIES="plumber,barber" python find_leads.py` (Python 3.9+, standard library only).

## How it works
- **List:** OpenStreetMap (Overpass + Nominatim) supplies named businesses by category, plus phone, email and hours where mapped.
- **Filter:** drops any business with a working website tag. Keeps ones with none (`no_site`), only Facebook/Instagram/Linktree (`social_only`), or a site that no longer loads (`dead_site`).
- **Verify:** for each `no_site` lead it guesses likely domains (`joinedname.com`, `.net`, `.org`, name plus city) and checks for a live page showing the business name or phone number. If it finds one, the lead is dropped. Survivors are `likely_no_site`.
- **Rank:** phone, email, hours and address on record raise the score. Each row has a Google link for a 10-second manual check.
- Chains (same name 4+ times) are dropped.

## Honest limits
- OSM coverage varies by area and is thinner for small businesses. If a business isn't mapped, it won't show up. Dense cities and popular categories work best.
- OSM has no ratings or review counts.
- A business can have a site on an unguessable domain, so always do the Google check before you call. That's why the status says "likely".
- Respect cold-calling and email laws (TCPA, CAN-SPAM, GDPR) when you reach out.
- Please keep requests modest; Overpass and Nominatim are free community services.

## iPhone app (IPA)
`ios/` holds a SwiftUI port of the finder. Actions > "Build unsigned IPA" > Run workflow (macOS runner, free on public repos).
Download `NoSite.ipa` from the run's artifacts, then sign and install it with a free Apple ID using
AltStore, SideStore or Sideloadly (re-sign every 7 days). Apple only runs signed apps, so an unsigned IPA can't be installed directly.
