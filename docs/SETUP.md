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
- An Android SDK + JDK 17+ (via Android Studio, or the standalone
  `cmdline-tools` + a JDK), for the Android target — `flutter doctor` should
  show a green Android toolchain line. Not required for iOS-only work.
- No Supabase CLI, no Apple Developer account, and no signing identity are
  needed for local development. They gate distribution only: uploading the
  signed IPA to TestFlight, and producing a *client-owned-keystore* signed
  APK. See `docs/RELEASE.md`.

## Run it

```sh
flutter pub get
open -a Simulator                       # or launch any iOS Simulator device
flutter run -d "iPhone 15"               # or whatever `flutter devices` lists
```

`flutter devices` shows every available target — an attached iOS Simulator,
an Android emulator/device if you have one configured, or `macos`/`chrome`
for the same widget tree on desktop/web.

`flutter run -d chrome` (or `flutter build web` + serving `build/web`) is
also how you see the Web Admin: it is the same 審核 tab, in a browser, not a
separate bundle or route — there is still no distinct admin-only Web target
or access gate. On web, `LocalBackend` keeps its store in memory
(`_WebStore`), so that console works over its own dataset, seeded fresh on
every page load and shared with nothing. See `docs/KNOWN_LIMITATIONS.md`
"Web Admin".

First launch on iOS/Android seeds demo content into
`~/Library/.../Documents/place_echo.json` (path varies by platform/simulator;
see `getApplicationDocumentsDirectory()` in `lib/core/local_backend.dart`) —
eight published stories, one pending-review story, and the two demo accounts
below. Delete that file (or reinstall the app) to reseed from scratch; on
web, reloading the page does the same thing.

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

## Tests

Two suites, both run against the real `LocalBackend` — no mocks.

```sh
# Unit + acceptance suite (56 tests, ~12s), keyed to 04_delivery_and_acceptance.md §4
flutter test

# On-device acceptance flows (6 flows), against a booted iOS simulator
xcrun simctl uninstall <UDID> com.example.placeEcho   # reset seeded state first
flutter test integration_test/app_test.dart -d <UDID>

# Same 6 flows, against a running Android emulator (also verified in this repo:
# AVD `place_echo_test`, system-images;android-36;google_apis;arm64-v8a, API 36)
flutter test integration_test/app_test.dart -d emulator-5554
```

The uninstall matters: `LocalBackend` only seeds demo content when its JSON
file is absent, so a leftover store from a previous run makes the counts the
integration tests assert on wrong. On Android, `flutter test` reinstalls the
app fresh each run, so no separate uninstall step is needed. Note: on a
headless emulator, OSM map tiles may not render (blank grey background)
even though the rest of the UI does — see `docs/TEST_REPORT.md` §6.

`flutter test` alone will not catch UI-lifecycle defects — the `setState`
and tab-index bugs fixed in this repo were only reachable by driving the real
app. Run both.

## Supabase migrations

The migrations are executable and have been run; `supabase/README.md` has the
container-based reproduction steps and the list of what is and is not
verified.
