# Pre-release checklist

Things deliberately postponed while the app is in active development. Each entry
says what is blocked, why it was left for later, and what to do about it.

## Auth

### Leaked password protection — needs Pro
- **Status:** off. The dashboard toggle exists on the Free plan but saving fails:
  *"Configuring leaked password protection via HaveIBeenPwned.org is available on
  Pro Plans and up."*
- **Where:** Authentication → Sign In / Providers → Email.
- **Why it matters:** rejects passwords that already appear in public breach
  dumps. Supabase's Security Advisor flags its absence on every plan, so the
  warning will keep showing until this is switched on.
- **Do when:** the project moves to Pro (same moment as custom SMTP below).

### Password rules — left at six characters for now
- Minimum length stays 6, the Supabase default. Raising it to 8 and requiring
  letters plus digits is available on the Free plan (Authentication → Sign In /
  Providers → Email) and costs nothing but a decision — postponed on purpose so
  testing accounts stay easy to type.
- The app mirrors whatever the server enforces (`AuthViewModel.register`,
  `ForgotPasswordView`); if the dashboard value changes, change these two too or
  the user will be rejected after the round trip instead of before it.
- Existing passwords are unaffected by a rule change; it applies on sign-up and
  password change only.
- **Do when:** opening up to real users — tighten together with leaked password
  protection.

### Email delivery — built-in SMTP is a development-only crutch
- **Status:** using Supabase's built-in SMTP.
- **Limits:** a handful of emails per hour, and messages land in spam often
  enough that a real user would never find their recovery code.
- **Do when:** before any real users. Set up a custom SMTP provider (Resend,
  Postmark, SES) under Authentication → Emails → SMTP Settings.

### Recovery email template
- The **Reset password** template must contain `{{ .Token }}` — the app's
  recovery flow asks for the six-digit code, not the link. If someone restores
  the default template, recovery silently breaks: the email arrives, the code
  does not.

## Photos

### Google Places photos — deliberately deferred, costs money
- **Status:** 1423 of 1634 listed places still carry dead `lh3.googleusercontent`
  links (Google's photo URLs expire after a few weeks). 244 places have live
  Wikimedia photos; everything else falls back to the category placeholder.
- **What makes it fixable:** `places.source_url` holds the Google `place_id` for
  2361 of 2363 rows, so photo references can be re-fetched at any time.
- **Cost:** Place Details Essentials is free up to 10k calls/month; Place Photos
  gives 1000 free per month, then about $7 per 1000 — roughly $8 one-off for the
  whole catalogue, or nothing if spread across two months.
- **Catch:** Google's terms do not allow storing their photos long-term (place_id
  may be kept indefinitely, other content max 30 days). So this is a monthly
  refresh job, not a one-time import — that is exactly why the original links
  died.
- **Do when:** close to App Store release, together with the Pro upgrade.

## Interface

### Zoom buttons on the map — development crutch
- `MapScreenView.mapControls` draws +/- buttons above the locate button, driven by
  `zoomInTrigger` / `zoomOutTrigger` on `MapboxMapView`.
- They exist because pinch-zooming in the Simulator is awkward. Phones have
  fingers; every mainstream map app dropped these years ago.
- **Do when:** the very last build before submission — kept for now because the
  map cannot be tested in the Simulator without them. Delete the `zoomButton`
  helper, the two triggers, and `zoomIfNeeded` in the coordinator. `locateButton`
  stays.

### Associated Domains, and the strong-password flow it unlocks
- The target has no entitlements file, so no `webcredentials:` association.
- That is why `LoginView` uses `.textContentType(.password)` on sign-up rather
  than `.newPassword`: without the association, Automatic Strong Passwords
  half-runs and leaves the password field highlighted, locked and empty.
- **Do when:** tropka.app is live and can host `/.well-known/apple-app-site-association`.
  Then add the Associated Domains capability with `webcredentials:tropka.app`,
  switch sign-up back to `.newPassword`, and test that focusing the password
  field *first* still works.

## Audio guide

### ElevenLabs narration — working, needs device checks
- **State:** works end to end in the simulator (first narration recorded
  2026-12-11). The `place-narration` Edge Function, the `place_narrations` table
  (118 English rows seeded from places with a Wikipedia summary) and the
  `narrations` bucket are live; the app shows a Listen button on those places
  and on their stop cards on the route map. `ELEVENLABS_API_KEY` is set in the
  Supabase function secrets. Keep the key restricted to Text to Speech and
  give it a credit cap in the ElevenLabs dashboard.
- **Keep the key out of the app:** it must not be referenced from
  `Secrets.xcconfig` / Info.plist — the app talks to the Edge Function, never to
  ElevenLabs.
- **Before release:** play one narration on a real iPhone with the screen
  locked — background audio and the lock-screen pause button cannot be checked
  in the simulator. Also start one while Mapbox turn-by-turn navigation is
  speaking; the two share an audio session and that combination is untested.
- **Cost ceiling:** each place is recorded once, on first play, ~300–1800
  characters. All 118 together are at most ~200k characters, usually far less.
- **In the ElevenLabs account:** turn off "use my content for training" under
  Privacy. Nothing personal is sent (only public text), but there is no reason
  to leave it on.
- **Copy:** the credit under the player ("Text: … · Wikipedia (CC BY-SA)") is a
  licence condition; do not drop it when restyling.

## Open: Mapbox storage (2026-12-14)

- `tile_store … SQLITE_CANTOPEN` flooded one session, then was gone on the next with the cache working (`map_data.db` ~24 MB, `tile_store/metadata.db` present). Cause unknown. `Tropka/Debug/MapboxStorageDiagnostics.swift` (DEBUG only, called from `TropkaApp.init`) prints the cache state at launch — delete it once a few more runs are clean.
- Navigation SDK downloads `mapbox/driving-traffic` routing tiles (~37 MB on the test iPhone) although Tropka only walks. Worth limiting before release.

## Done

- **Route of the day = most opened in 24 h (2026-12-14).** `route_opens` table (user, route, time; public routes only, author excluded, purged after 30 days by cron `purge-route-opens`), `record_route_open()` + `route_of_the_day()`; falls back to daily rotation. **Privacy policy must mention** that route opens are stored per account for 30 days. Migrations `20261214_route_opens.sql`, `20261214_route_of_the_day_ranking.sql` applied.
- **No more automatic Warsaw; optional "Where are you based?" (2026-12-14).** `users.home_country` (ISO code), asked in onboarding step 2, editable in Settings; signup trigger no longer sets `city_id = 1`, existing 16 rows cleared. Avatar picked in onboarding now reaches the profile (Skip saved nothing; profile never refetched). Migration `20261214_users_home_country.sql` applied.
- **Google content removed from `places`** (2026-12-14,
  `20261214_remove_google_content.sql`, run by hand in the SQL Editor — it is not
  in Supabase's migration history). Ratings, review counts, review quotes,
  Google summaries, Google attributes, price levels, opening hours and the Google
  Maps links are gone; the 2026-09-29 photo backup was dropped. Map ranking and
  the "Popular" sort now use `places.prominence`, built from our own data.
  **Still from Google:** names, addresses, coordinates, websites, phones, tags —
  to be replaced from OSM / Foursquare after release. **Follow-up:** drop the
  emptied columns together with the selects that still read them.

- **`security definer` functions open to the REST API** — `record_place_view` now
  needs an account, and the two trigger bodies
  (`notify_route_author_of_review`, `sync_route_completed_count`) are callable by
  nobody. Revoking EXECUTE does not stop a trigger firing; it only closes
  `/rest/v1/rpc/`.

## Ideas parked

- Isochrones on the map ("what is within a 15-minute walk"), free with the
  existing Mapbox token.
- Interactive basemap POIs (Maps SDK v11 featuresets) — tapping a restaurant
  Mapbox drew rather than one of ours.
- `tropka_notes` editor in the app for editors (needs an `is_editor` flag and an
  RLS policy).
- "Packing Light" tip is unpublished (`tips.is_published = false`) — generic
  travel advice with nothing in the catalogue behind it. Bring it back when the
  app covers more than one city.
