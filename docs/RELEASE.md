# Release runbook

Covers spec condition 11 (`02_mvp_scope_v0.3.md` §2): iOS TestFlight and a
signed Android APK. **Neither can be produced in this environment.** There is
no Apple Developer account, no Android SDK, and no Java runtime installed
here (`flutter doctor -v` reports the Android toolchain missing outright).
This document is the complete runbook for a client or a developer who does
have those credentials — every claim below about what does and doesn't work
was checked against this repo and this environment, not assumed.

## What was actually verified in this delivery, and what wasn't

| Step | Verified here? | Notes |
|---|---|---|
| iOS Simulator debug build | ✅ Yes | `flutter build ios --simulator --debug` succeeds; this is also what `flutter test integration_test/app_test.dart` builds and runs under the hood — see `docs/TEST_REPORT.md`. |
| iOS device release **compile** (no signing) | ✅ Yes | `flutter build ios --release --no-codesign` succeeds (`build/ios/iphoneos/Runner.app`, 19.4MB) — proves the release Dart/Flutter compilation pipeline itself is sound, independent of signing. |
| iOS Simulator release build | ❌ Not applicable | `flutter build ios --simulator --release` fails immediately with `Release mode is not supported for simulators` — this is a Flutter tooling constraint, not a gap in this repo. Release-mode testing is only possible on a real device or via `--no-codesign` as above. |
| `flutter build ipa` / TestFlight upload | ❌ Not possible here | Needs a real Apple Developer Program membership and provisioning; none exists in this environment. |
| Android build of any kind | ❌ Not possible here | No Android SDK is installed (`flutter doctor -v`); `flutter build apk --release` fails with `No Android SDK found`. |
| On-device integration suite | ✅ Yes | 6 flows, iOS Simulator (iPhone 17 Pro, iOS 26.4) — see `docs/TEST_REPORT.md`. |

## 0. Before either platform: change the bundle id / package name

Both identifiers are still the Flutter project template's placeholder and
**must** change before any real store release (also flagged in
`docs/HANDOVER_CHECKLIST.md`):

- iOS: `PRODUCT_BUNDLE_IDENTIFIER = com.example.placeEcho` — set in three
  build configurations in `ios/Runner.xcodeproj/project.pbxproj` (Debug,
  Release, Profile). Easiest done via Xcode: select the `Runner` target →
  General → Bundle Identifier, which rewrites all three.
- Android: `applicationId = "com.example.place_echo"` and
  `namespace = "com.example.place_echo"` in `android/app/build.gradle.kts`.
  Both need to change together; the file still has Flutter's default `//
  TODO: Specify your own unique Application ID` comment above it.

Pick the final identifiers before generating any signing certificate,
provisioning profile, or keystore below — those are all bound to the
identifier at creation time.

## 1. iOS: TestFlight

### Prerequisites

- Apple Developer Program membership (paid, annual) under the account that
  will own this app.
- Xcode with that account signed in (Xcode → Settings → Accounts).
- The bundle id changed per §0.

### Current repo state

`ios/Runner.xcodeproj/project.pbxproj` has `CODE_SIGN_STYLE = Automatic` and
`DEVELOPMENT_TEAM = 9KRJ83FMAF` — a development-only team ID from building on
the simulator in this environment, **not** the client's Distribution team.
This must be replaced with the client's own Apple Developer Team ID before
building for TestFlight.

### Steps

1. In Xcode, open `ios/Runner.xcworkspace`, select the `Runner` target →
   Signing & Capabilities, and switch `Team` to the client's Apple Developer
   team. With `Automatic` signing, Xcode will generate the Distribution
   certificate and provisioning profile on first archive if none exist.
2. Bump `version`/build number in `pubspec.yaml` (`version: 1.0.0+1` today —
   the `+1` is the build number App Store Connect requires to increment on
   every upload).
3. Build the archive:
   ```sh
   flutter build ipa --export-options-plist=ios/ExportOptions.plist
   ```
   No `ExportOptions.plist` exists in this repo yet — create one (Xcode can
   generate it: Product → Archive → Distribute App → App Store Connect,
   which also writes the plist you can then reuse for CLI builds). Output
   lands in `build/ios/ipa/`.
4. Upload via **Transporter** (Apple's GUI uploader, simplest) or
   `xcrun altool --upload-app` / the newer `xcrun notarytool` +
   `altool`-equivalent flow — either works from CLI once signed in with an
   app-specific password or API key.
5. In App Store Connect, the first upload for a new app blocks on two
   questionnaires that don't come from this repo and must be answered by
   whoever has App Store Connect access:
   - **Export compliance**: whether the app uses encryption beyond what
     Apple's standard exemptions cover. This app makes HTTPS calls (OSM
     tiles, Nominatim, and eventually Supabase) but nothing beyond standard
     TLS — this typically qualifies for the standard exemption, but the
     client/developer must answer the actual App Store Connect prompt, since
     `Info.plist` has no `ITSAppUsesNonExemptEncryption` key set today (its
     absence means Xcode/App Store Connect will ask at upload time rather
     than skip the question).
   - **Privacy manifest**: `ios/Runner/` has no `PrivacyInfo.xcprivacy` file.
     Apple requires a privacy manifest declaring "required reason" API usage
     for apps using certain APIs (e.g. `UserDefaults`, file-timestamp APIs) —
     both `path_provider` and `image_picker`, both in use here, are common
     triggers. Check each plugin's own privacy manifest (many recent
     versions ship one bundled) and add an app-level one if Xcode's upload
     validation flags a gap; this cannot be verified without an actual App
     Store Connect upload attempt, which this environment cannot perform.
   - Note: `Info.plist` already declares the three runtime permission
     strings the app needs — `NSPhotoLibraryUsageDescription`,
     `NSCameraUsageDescription`, `NSLocationWhenInUseUsageDescription` — so
     those specific prompts should not block upload.
6. Add testers under TestFlight → Internal Testing (any user with an App
   Store Connect role on the team, available immediately, no Beta App Review)
   or External Testing (any email, requires a first Beta App Review pass —
   budget a few days for that the first time).

## 2. Android: signed release APK

### Prerequisites

- Android SDK + a JDK (17, matching `compileOptions`/`jvmTarget` already set
  in `android/app/build.gradle.kts`) — **neither is installed in this
  environment**. Install Android Studio (bundles both) or the standalone
  `cmdline-tools` + a JDK separately.
- The package name changed per §0.

### Current repo state — signing is NOT configured

`android/app/build.gradle.kts` today:
```kotlin
buildTypes {
    release {
        // TODO: Add your own signing config for the release build.
        // Signing with the debug keys for now, so `flutter run --release` works.
        signingConfig = signingConfigs.getByName("debug")
    }
}
```
This is still the Flutter template default — release builds are signed with
the shared, insecure debug key. **This must be replaced before any real
release**; a release APK signed with the debug key cannot be uploaded to
Google Play, and Play Store also gates every future update on being signed
with the same upload key as the original submission.

### Steps

1. Generate an upload keystore:
   ```sh
   keytool -genkey -v -keystore ~/upload-keystore.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   Store the resulting `.jks` file and its passwords securely — see
   `docs/HANDOVER_CHECKLIST.md` §4, losing it is unrecoverable for future
   updates to the same app.
2. Create `android/key.properties` (not checked into version control —
   add it to `.gitignore` if not already covered):
   ```properties
   storePassword=<...>
   keyPassword=<...>
   keyAlias=upload
   storeFile=/absolute/path/to/upload-keystore.jks
   ```
3. Wire it into `android/app/build.gradle.kts` — add a `signingConfigs.create("release")`
   block reading `key.properties`, and point `buildTypes.release.signingConfig`
   at it instead of `signingConfigs.getByName("debug")`. This is standard
   Flutter/Gradle boilerplate (see the Flutter docs' "Build and release an
   Android app" guide) and is not present in this repo today — it needs to
   be written as part of this step, not just configured.
4. Build:
   ```sh
   flutter build apk --release
   ```
   (or `flutter build appbundle --release` for a Play Store AAB, which Google
   Play now requires for new apps' primary listing — an APK alone is
   sufficient only for direct/Ad Hoc distribution outside the Play Store,
   per the spec's "若合約另有約定，提供 AAB 或 Ad Hoc IPA").
5. Verify the signature before distributing:
   ```sh
   apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
   ```
   Confirm the certificate fingerprint matches the upload keystore generated
   in step 1, not the debug key.

## 3. Summary for the client

This delivery includes source, migrations, deployment docs, and the test
report — but not a TestFlight build or a signed APK, because producing
either requires credentials (Apple Developer account, Android SDK + signing
keystore) this environment does not have and cannot obtain on the client's
behalf. What stands in for on-device validation in this delivery is the iOS
Simulator debug build and the 6-flow on-device integration suite
(`docs/TEST_REPORT.md`) — real hardware, TestFlight distribution, and all
Android testing remain to be done once the client supplies the accounts
listed in `docs/HANDOVER_CHECKLIST.md`.
