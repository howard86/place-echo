# 地方記憶地圖 (place_echo)

A local-memory map: guests browse published stories pinned to a map; signed-in
users write, submit, and track their own; admins review, moderate, and audit.
Full product scope is in `scratchpad/spec/local-memory-map-mvp-summary/` (not
part of this repo's runtime) — this README covers what's actually built.

## Current state

**Runs, on-device only.** `lib/main.dart` wires the app to `LocalBackend`
(`lib/core/local_backend.dart`), an on-device JSON-file backend that
implements the full `Backend` contract (`lib/core/backend.dart`) —
role/ownership/suspension/state checks, revisions, moderation, reports,
blocks, account deletion, all of it. There is **no live Supabase project**;
`supabase/migrations/` is the Postgres/PostGIS counterpart of that same
contract, written to be run against a real project later, not something the
app currently talks to. See `docs/KNOWN_LIMITATIONS.md` for the full,
unvarnished gap list — this is a Beta MVP for closed testing per
`02_mvp_scope_v0.3.md` §1, not a store-ready or deployed product.

## Run it

```sh
flutter pub get
flutter run -d "iPhone 17 Pro"   # or any target from `flutter devices`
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
| `docs/SETUP.md` | Local dev: Flutter version, running on iOS Simulator, demo accounts |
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
docs/         setup, deployment, known limitations
test/         unit + acceptance tests against LocalBackend
```
