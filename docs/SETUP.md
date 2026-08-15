# Local setup

This runs the app exactly as it ships today: `lib/main.dart` wires
`LocalBackend` directly, an on-device JSON-file backend. There is no Supabase
project to connect to yet — the `supabase/` migrations in this repo are the
schema for a *future* backend (see `docs/DEPLOYMENT.md`), not something you
need running to develop or demo the app.

## Requirements

- Flutter 3.47 / Dart 3.13 (`environment.sdk: ^3.13.0` in `pubspec.yaml`).
  `flutter --version` should match; if not, `flutter upgrade` or switch
  channel with `fvm`/`asdf` as your setup normally does.
- Xcode with an iOS Simulator runtime installed, for the iOS target.
- No Supabase CLI, no Apple Developer account, and no signing identity are
  needed for local development — see `docs/KNOWN_LIMITATIONS.md` for what
  those gate (TestFlight/signed APK builds only).

## Run it

```sh
flutter pub get
open -a Simulator                       # or launch any iOS Simulator device
flutter run -d "iPhone 15"               # or whatever `flutter devices` lists
```

`flutter devices` shows every available target — an attached iOS Simulator,
an Android emulator/device if you have one configured, or `macos`/`chrome`
for a quick desktop/web smoke check of the same widget tree (the Web Admin
described in the spec is out of scope for this deliverable; nothing here
builds a distinct admin-only Web target yet).

First launch seeds demo content into
`~/Library/.../Documents/place_echo.json` (path varies by platform/simulator;
see `getApplicationDocumentsDirectory()` in `lib/core/local_backend.dart`) —
eight published stories, one pending-review story, and the two demo accounts
below. Delete that file (or reinstall the app) to reseed from scratch.

## Demo accounts

Sign-in is Email OTP with no SMTP configured (`BRIEF.md` "Frozen third-party
decisions" — dev code surfaced in-app, by design, not a bug). Enter either
address, and the 6-digit code `LocalBackend.requestOtp` generates is shown
directly in the app's own UI (`lib/features/auth/sign_in_page.dart`) rather
than emailed — copy it into the verify step.

| Email | Role | Notes |
|---|---|---|
| `admin@example.com` | 管理員 (admin) | `LocalBackend` grants this role to exactly this address on first sign-in; see `_seedAdminEmail` in `lib/core/local_backend.dart`. Seeded with one story already sitting in the moderation queue. |
| `user@example.com` | 一般使用者 (user) | Seeded as author of the 8 published demo stories. |

Any *other* email also works — `verifyOtp` creates a fresh `user`-role
profile for any address on first successful OTP verification. Only
`admin@example.com` ever gets the admin role.

## Resetting state

Local state is a single JSON file plus a `media/` folder next to it, both
under the app's documents directory. Deleting the app from the
simulator/device (or deleting that file directly) resets everything on next
launch, including re-seeding the demo content and both accounts.
