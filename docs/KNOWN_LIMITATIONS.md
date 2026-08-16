# Known limitations

Written against the actual state of this repo, not the spec's target state.
Where a limitation is a deliberate, documented MVP trade-off, that's noted;
where it's just unfinished, that's noted too. Nothing here is store-ready or
deployed.

## Backend

- **The app runs entirely on `LocalBackend`** (`lib/core/local_backend.dart`),
  which persists to an on-device JSON file plus a plain folder of image files
  on iOS/Android, and to an in-memory store on web (see "Web Admin" below —
  web has no filesystem, so nothing survives a page reload there). There is
  no live Supabase project. `supabase/migrations/` is the schema for a backend the
  client does not yet talk to — see `docs/DEPLOYMENT.md` "Swapping the
  Flutter client off LocalBackend" for the (unstarted) work that closes this
  gap. `supabase_flutter` isn't even in `pubspec.yaml` yet.
- **The SQL migrations now load clean against a real PostGIS Postgres**
  (`postgis/postgis:16-3.4` in Docker) and a smoke test
  (`supabase/test/01_smoke.sql`) exercises the spec's headline moderation
  semantics against it: submit → approve moves
  `stories.current_published_revision_id`; a second revision that gets
  *rejected* leaves that pointer on the first, approved revision;
  `moderation_actions` gets an audit row for each; `map_features` returns
  the published story for a sane viewport and raises for a bad zoom or an
  over-large bbox; `blur_location` is deterministic. Two real defects
  surfaced and were fixed — see `supabase/README.md` "What's now verified"
  for both, with the exact errors. This was never a live Supabase project —
  see `supabase/test/00_prelude.sql`'s header for the hand-built stand-in
  scaffolding (roles, `auth.users`, `auth.uid()`, `storage.buckets`/
  `storage.objects`) that made the run possible — so real Supabase Auth/
  Storage integration, the full RLS policy matrix under actual JWT-carried
  roles, and query plans at scale are still unverified. See
  `supabase/README.md` "What wasn't verified" for the specifics.
- **In-memory linear scans, sized for the UAT ceiling, not beyond it.**
  `LocalBackend` keeps every table as a `Map`/`List` in process memory and
  does `O(n)` filtering for every query (see the `ponytail:` comment at the
  top of `local_backend.dart`). Fine up to the 5,000-published-story / 500
  Web-admin-user ceiling `02_mvp_scope_v0.3.md` §8 assumes; the Postgres
  schema (with its GiST/btree indexes) is the intended answer past that, but
  since it's never been run, its actual performance at that scale is
  unverified too — the `EXPLAIN (ANALYZE, BUFFERS)` step
  `03_technical_architecture.md` §4 calls for hasn't happened.
- **`removeImage` never deletes the underlying file/object** — only the
  metadata row. This is true of `LocalBackend.removeImage` today (files pile
  up in the local `media/` folder) and was ported as-is into the Storage
  design (`supabase/migrations/0004_storage.sql`'s comment on
  `story_media_delete_owner`). Orphaned objects accumulate either way; there
  is no garbage collection or lifecycle policy for either.
- **No server-side re-verification of uploaded image bytes in the Postgres
  design.** `LocalBackend.addImage` checks the actual file signature
  (`_isJpegOrPng`) against the bytes it's holding. A Postgres-backed
  implementation can only validate the `story_images` metadata row
  (dimensions, byte size, MIME) via CHECK constraints
  (`supabase/migrations/0001_schema.sql`) — nothing re-opens the uploaded
  Storage object server-side to confirm those numbers are true, or that the
  file is really a JPEG. Closing this gap needs an Edge Function or Storage
  webhook, which is explicitly out of scope per
  `03_technical_architecture.md` §6 ("以下不應默認包含於基礎 MVP: 高保證
  server-side media sanitization").

## Auth

- **OTP codes are shown in-app, not emailed.** No SMTP account is in scope
  (`BRIEF.md`); `LocalBackend.requestOtp` returns the code directly and
  `lib/features/auth/sign_in_page.dart` displays it. This is the frozen MVP
  baseline, not a bug — but it means the current build cannot demonstrate
  real email delivery to anyone. Wiring a real SMTP provider through
  Supabase Auth is a `docs/DEPLOYMENT.md` step that hasn't happened because
  no Supabase project exists yet.
- **The admin bootstrap is a hardcoded email address**
  (`admin@example.com`, both in `LocalBackend._seedAdminEmail` and in
  `handle_new_user()` in `supabase/migrations/0001_schema.sql`). There is no
  UI or RPC to promote another account to admin — see the note in
  `0002_rls.sql`'s header ("there is no 'become admin' RPC in this schema").
  Changing who is admin means editing and re-running a migration.

## Map / location

- **OSM raster tiles + Nominatim, not Google Maps/Places** (`BRIEF.md`
  "Frozen third-party decisions"). No API key or billing account, but also
  no Places-quality autocomplete, no satellite/terrain layers, and Nominatim
  is a shared public service with its own rate limits and usage policy — see
  `.env.example`'s `NOMINATIM_USER_AGENT` requirement.
- **No device geolocation package.** `pubspec.yaml` has no `geolocator` (or
  equivalent); the map's "回到初始位置" button
  (`lib/features/map/map_page.dart`) resets the camera to a fixed default
  view, it does not read the device's actual GPS position. §4 App 功能範圍's
  "目前位置" in `02_mvp_scope_v0.3.md` is not implemented as a real
  location fix.
- **The basemap is still light.** The 記憶牆 redesign is a single dark theme,
  but the map underneath it is unchanged OSM raster. No dark tile provider has
  been chosen (a licensing decision, not a code one), and OSM's tile policy
  forbids restyling their tiles, so no filter was applied — a darkened basemap
  would have been a policy breach as well as a poor imitation. The map's own
  chrome, pins, clusters and preview card are themed; the tiles are not.
  Swap point is marked in `lib/features/map/map_page.dart`.
- **Quick capture cannot use the device's location.** Spec page 03 wanted a
  「目前位置附近」 chip. With no geolocation package and no location permission
  declared on any platform, the 地點 chip opens the location picker instead.
  Adding it later needs the dependency, `NSLocationWhenInUseUsageDescription`
  (iOS), `ACCESS_COARSE_LOCATION` (Android), and 繁中 rationale copy.

## 記憶牆 (memory wall)

- **Bookmarks are device-local.** Implemented in `LocalBackend` and persisted
  to the same on-device JSON file as everything else.
  `supabase/migrations/0005_bookmarks.sql` defines the table and its RLS
  policy, but nothing runs against Postgres yet, so whether a user's existing
  bookmarks survive the eventual migration is an open decision, not a
  guaranteed behaviour.
- **The wall cannot be curated.** Ordering is 收錄時間 (`submitted_at desc`)
  with no editorial override. Pinning a story to the top of the home screen
  would need a `wall_features` table and a fifth moderation tab; neither
  exists.
- **Decade filtering only sees stories with a parseable year.** `era_text`
  stays free text; `era_start_year` is the first four-digit year found in it.
  「民國六十年」 parses to nothing, so that story appears under 全部年代 but in
  no decade. The submit form says so at the point of entry, but there is no
  backfill for content written before this shipped beyond the regex in
  `0006_era_start_year.sql`.
- **A fresh install does not show the two-column wall.** Spec §5.1 says the
  wall falls back to a single column of 字牌 cards when fewer than 30% of the
  stories on the first page have a photo. The seed data contains no images at
  all, so a clean install always renders that fallback — the staggered masonry
  that the design centres on only appears once real photo-carrying content
  exists. This is the specified behaviour, not a defect, but it means a demo
  on seed data does not show the headline screen. Submit a story with a photo
  first, or seed images, before showing the wall to anyone.
- **Thumbnails are generated client-side at upload.** `image_pipeline.dart`
  encodes a second 480px JPEG next to the 2048px original. Images uploaded
  before this change have no thumbnail and fall back to the full-size file,
  so an old story on the wall still decodes a 2048px JPEG.

## Web Admin

- **The Web Admin now runs.** `02_mvp_scope_v0.3.md` §1 calls for "一套最小化
  Flutter Web 管理端" as its own deliverable. `LocalBackend`'s persistence is
  now split behind a small storage abstraction (`lib/core/local_backend.dart`,
  `_NativeStore` / `_WebStore`), selected via `kIsWeb`: native keeps the
  original JSON file + `media/` folder under the documents directory; web
  keeps everything in memory instead — a `Map` of the same JSON-shaped state
  and a `Map<String, Uint8List>` of image bytes. Image rendering no longer
  goes through a filesystem path at all: `Backend.imageFor(String) ->
  ImageProvider` (`FileImage` on native, `MemoryImage` on web) replaced
  `resolveMediaPath`, and `StoredImage` (`lib/core/ui.dart`) renders through
  that provider. Verified by building `flutter build web`, serving
  `build/web`, and loading it in a real browser: no console errors, the map
  renders with its 8 seeded stories, and signing in as `admin@example.com`
  (OTP shown in-app) reaches the 審核 tab, where the moderation queue lists
  the seeded pending story「信義計畫區還是稻田的時候」— not assumed.

  **What this is not**: the web build's in-memory store is its own, separate
  dataset, seeded fresh on every page load. It is **not shared** with the
  mobile app or with any other browser tab/session — there is no server
  behind either client yet. So this is a UI/flow demonstration of the admin
  console running in a browser, not a real multi-client moderation tool:
  actions taken in the web console do not affect what the iOS app (or any
  other web session) sees, and nothing persists across a page reload. That
  gap closes only once a real `Backend` implementation (Supabase) replaces
  `LocalBackend` for both platforms.

- **No separate admin-only web entry point.** The 審核 tab lives in the same
  shell as the mobile app; there is no distinct admin bundle, route, or
  access gate.

## Builds / CI

- **A signed App Store distribution IPA now exists, but has not been
  uploaded to TestFlight.** This machine has two valid code-signing
  identities (`security find-identity -v -p codesigning`) — `Apple
  Development: howard_tw@yahoo.com.tw (T48W5K7VC2)` and `Apple Distribution:
  Chia-hao Tai (9KRJ83FMAF)` — so a paid Apple Developer Program membership
  does exist here, under team `9KRJ83FMAF`, which `ios/Runner.xcodeproj/
  project.pbxproj` already targets (`DEVELOPMENT_TEAM = 9KRJ83FMAF`,
  `CODE_SIGN_STYLE = Automatic`). `flutter build ipa` succeeded, producing
  archive `build/ios/archive/Runner.xcarchive` (179.2 MB) and exported IPA
  `build/ios/ipa/place_echo.ipa` (21.9 MB), verified by `codesign -dv
  --verbose=2` as signed by `Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`
  with an App Store distribution provisioning profile (`iOS Team Store
  Provisioning Profile: com.example.placeEcho`, `get-task-allow = false`).
  What is actually missing is the **upload step**: an App Store Connect app
  record for the bundle id, plus credentials (an App Store Connect API key
  + issuer id, or an app-specific password) — neither exists in this
  environment. Two other blockers surfaced by the build itself and not yet
  fixed: the bundle id is still the placeholder `com.example.placeEcho`,
  and the app icon and launch image are still Flutter's default placeholder
  assets — both would fail real App Store review. See `docs/RELEASE.md` §1
  for the full account, including a side effect where this build's
  automatic signing registered `com.example.placeEcho` as an App ID on the
  client's Apple Developer team.
- **A signed Android release APK now exists, built with a development
  keystore — not a client-owned one.** The Android toolchain (OpenJDK 21 +
  Android SDK, `flutter doctor` fully green including
  `[✓] Android toolchain - develop for Android devices (Android SDK version
  36.0.0)`) is installed, `android/app/build.gradle.kts` has a real
  `signingConfigs { create("release") { ... } }` reading an untracked
  `android/key.properties` (falling back to the debug key only if that file
  is absent — commit `683e93d`), and `flutter build apk --release` produced
  `build/app/outputs/flutter-apk/app-release.apk` (57.9 MB), verified by
  `apksigner verify` (exit 0; v2 scheme signed, v1/v3/v4 not — see
  `docs/RELEASE.md`) as signed by the upload key
  (`CN=Place Echo MVP, OU=Development, O=Place Echo, L=Taipei, C=TW`), not
  the Android debug key. That keystore
  (`android/app/upload-keystore.p12`) is a **development** key generated in
  this environment and is not committed (gitignored alongside
  `key.properties`, `*.jks`, `*.keystore`); the client must generate and
  securely retain their own upload keystore before any real Play Store
  release — see `docs/RELEASE.md` and `docs/HANDOVER_CHECKLIST.md`.
- **No CI pipeline.** `03_technical_architecture.md` §9 calls for CI running
  lint/test/migration validation; none exists in this repo.
- **The test report exists, but its coverage stops at simulators.**
  `docs/TEST_REPORT.md` traces every §4 acceptance criterion to a test that
  was actually run (56 `flutter test` cases, 6 on-device flows on an iOS
  Simulator and an Android emulator). What it does not cover: physical iOS
  or Android hardware, a real Supabase project, the web build (verified by
  manual browser checks only, no suite), and load/performance at the
  5,000-story ceiling — see that document's §6 and `supabase/README.md`
  "What wasn't verified".

## Observability

- **No crash reporting.** `03_technical_architecture.md` §1/§10 lists a
  crash reporting integration as part of the stack, owned by the client at
  handover. Nothing is wired up, and no such account exists.
- **No structured logging or monitoring** beyond whatever Supabase's own
  dashboard would show once a project exists — there is no project yet.

## Scope explicitly frozen out (not gaps — see `02_mvp_scope_v0.3.md` §6)

Comments, likes, follows, DMs, push notifications, AI moderation/OCR,
offline editing, navigation, full-text search, multi-language, a public SEO
web map, store listing work, BI dashboards, bulk export, historical data
import, and any formal SLA/on-call/RPO/RTO commitment are all out of scope by
design, not oversights.
