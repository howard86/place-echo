# 地方記憶地圖 (place_echo)

A local-memory map: guests browse published stories pinned to a map; signed-in
users write, submit, and track their own; admins review, moderate, and audit.
Full product scope is in `scratchpad/spec/local-memory-map-mvp-summary/` (not
part of this repo's runtime) — this README covers what's actually built.

## Current state

**Runs on iOS, Android and web — each against its own local store.**
`lib/main.dart` wires the app to `LocalBackend`
(`lib/core/local_backend.dart`), which implements the full `Backend`
contract (`lib/core/backend.dart`) — role/ownership/suspension/state checks,
revisions, moderation, reports, blocks, account deletion, all of it —
persisting to a JSON file plus a `media/` folder on iOS/Android, and to an
in-memory store on web (reseeded on every page load, shared with nothing).
The web build is what makes the 審核 console the spec's 最小 Web 管理端; it
is a flow demonstration, not a multi-client tool. There is **no live
Supabase project**; `supabase/migrations/` is the Postgres/PostGIS
counterpart of that same contract, written to be run against a real project
later, not something the app currently talks to. See `docs/KNOWN_LIMITATIONS.md` for the full,
unvarnished gap list — this is a Beta MVP for closed testing per
`02_mvp_scope_v0.3.md` §1, not a store-ready or deployed product.

## What's built

A single dark theme (`lib/theme.dart`). Three fixed browse keys — 記憶牆,
地圖, 投稿 (`lib/shell.dart`) — with the account layer, 審核 included, behind
the top-right avatar. Reading needs no account; 投稿, 收藏, 檢舉 and 封鎖
prompt for sign-in.

| Screen | Features |
|---|---|
| 記憶牆 | Two-column staggered wall of published stories (`listWall`), cursor-paged with a prefetch near the end. Tile heights are keyed by story id so paging never reshuffles what is on screen; a story with no photo renders as a 字牌 typographic card. A right-edge rail filters by decade, built from the decades actually present in the data. Long-pressing 記憶牆 opens a random story. |
| 地圖 | Viewport query (`queryMapFeatures`) returning grid clusters below zoom 14 and individual pins above, capped at 500 features; out-of-range zoom or an over-large bbox is rejected, never silently truncated. Stale responses from a fast pan are dropped. Story detail shows the published revision with its images, and offers 檢舉 (5 reasons + detail) and 封鎖此投稿者, which hides that author's stories from the blocker only. 回到初始位置 resets to a fixed default camera — not device GPS. |
| 我的 | Profile with counts, 我的投稿, 收藏, blocked authors, the four policy pages, 審核 for admins, sign-out and account deletion. |
| 我的投稿 | Own stories with their revision status; edit, delete draft, or start a new revision on a published story — the published one stays public until the new one is approved. |
| 投稿 | Two steps. 快速捕捉 asks only for the body, autofocused and autosaved, with optional 地點 / 照片 / 年代 chips and a live list of what is still missing. 補完並送審 adds title, decade, and the photo grid. Location comes from map long-press or OSM Nominatim search, and the 位置精度 choice (exact / approximate / district) is made in the picker, which shows the exact coordinate beside the blurred one it will publish. Up to 5 images per revision, each re-encoded client-side to JPEG ≤2048px / ≤3MB with EXIF (including GPS) stripped. 送出審核 moves draft → pending; nothing is public before approval. |
| 審核 (admin) | 待審佇列 (approve/reject, mandatory reason, status filter), 故事管理 (suspend / restore / soft delete), 檢舉 (resolve / dismiss with a note), 使用者與稽核 (suspend / restore an author, plus the full moderation audit log). Every action re-checks the admin role in the backend — the UI is never the boundary. |
| 登入 | Email OTP, code shown in-app (no SMTP in scope). Account deletion removes drafts and suspends published stories rather than erasing them. The four policy pages are placeholder legal copy the client replaces. |

## Run it

```sh
flutter pub get
flutter run -d "iPhone 17 Pro"   # or any target from `flutter devices`
flutter run -d chrome            # same app in a browser; 我的 → 審核 = Web Admin
```

Sign in with `admin@example.com` (管理員) or `user@example.com` (一般使用者)
— the OTP code shows up in-app, no email involved. Full walkthrough,
including how local state resets: `docs/SETUP.md`.

## Frozen decisions

Locked before/during this build; changing any of them is a scope change, not
a bug fix (`BRIEF.md`, `02_mvp_scope_v0.3.md` §7).

| Decision | Choice | Not |
|---|---|---|
| Map | `flutter_map` + OpenStreetMap raster tiles | Google Maps SDK |
| Address search | OSM Nominatim | Google Places |
| Auth | Email OTP, dev code shown in-app | SMTP delivery, social login |
| Backend (current) | `LocalBackend`, on-device JSON | live Supabase project |
| Backend (target) | Supabase: Auth + Postgres/PostGIS + RLS + Storage + RPC | Edge Functions for business logic |
| Image pipeline | client-side re-encode to JPEG, ≤2048px long edge, ≤3MB, EXIF stripped | server-side transcoding/AI moderation |
| Capacity baseline | ≤5,000 published stories, ≤500 map features/query, ≤5 images/revision | unbounded |
| App language | 繁體中文 | multi-language |

## Documents

| Doc | Covers |
|---|---|
| `docs/SETUP.md` | Local dev: Flutter version, running on simulator/emulator/browser, demo accounts, both test suites |
| `docs/TEST_REPORT.md` | What was actually run and what it proved: acceptance traceability, the six defects found, what stays untested |
| `docs/RELEASE.md` | iOS IPA and Android APK: what was built and signed here, and what the client must redo |
| `docs/HANDOVER_CHECKLIST.md` | 資產與權限移交清單 — accounts, keys and legal copy the client must supply (🔴 = blocks store release) |
| `docs/DEPLOYMENT.md` | Supabase migration flow, environment separation, what moving off `LocalBackend` requires |
| `docs/KNOWN_LIMITATIONS.md` | Every gap between this repo and the spec, stated plainly |
| `supabase/README.md` | How the four migration files fit together, and what wasn't verified |
| `.env.example` | Config a future Supabase-backed client will need (unused today) |

## Repo layout

```text
lib/
  core/       domain model, Backend contract, LocalBackend, shared UI helpers, AppState
  features/   auth, map, stories, account, admin — feature-first per 03_technical_architecture.md §1
supabase/
  migrations/ schema, RLS, RPCs, storage policies (Postgres counterpart of lib/core)
docs/         setup, test report, release, handover, deployment, known limitations
test/         unit + acceptance tests against LocalBackend (56 tests)
integration_test/  on-device flows driven through the real widget tree (6 flows)
```
