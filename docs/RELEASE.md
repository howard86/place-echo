# Release runbook

Covers spec condition 11 (`02_mvp_scope_v0.3.md` §2): iOS TestFlight and a
signed Android APK. **A signed, TestFlight-uploadable iOS IPA has now been
built and verified in this environment.** This machine has two valid
code-signing identities (`security find-identity -v -p codesigning`):
`Apple Development: howard_tw@yahoo.com.tw (T48W5K7VC2)` and
`Apple Distribution: Chia-hao Tai (9KRJ83FMAF)` — the presence of the
Distribution identity means a paid Apple Developer Program membership does
exist here, under team `9KRJ83FMAF`. `flutter build ipa` succeeded using
that team's automatic signing and produced a genuine App Store distribution
IPA, verified by `codesign`. What has **not** happened is the upload itself
— see §1 for the full account, including a registration side effect and two
warnings that would block real App Store review. **A signed Android release
APK has also been produced and verified** — the Android SDK and a JDK
(OpenJDK 21) are installed, `flutter doctor` is fully green (including
`[✓] Android toolchain - develop for Android devices (Android SDK version
36.0.0)`), and a real release signing config exists
(`android/app/build.gradle.kts`, commit `683e93d`). That build was signed
with a **development** keystore generated in this environment, not a
client-owned one — see §2 below for exactly what that means and what the
client must redo with their own keystore before a real Play Store release.
This document is the complete runbook — every claim below about what does
and doesn't work was checked against this repo and this environment, not
assumed.

## What was actually verified in this delivery, and what wasn't

| Step | Verified here? | Notes |
|---|---|---|
| iOS Simulator debug build | ✅ Yes | `flutter build ios --simulator --debug` succeeds; this is also what `flutter test integration_test/app_test.dart` builds and runs under the hood — see `docs/TEST_REPORT.md`. |
| iOS device release **compile** (no signing) | ✅ Yes | `flutter build ios --release --no-codesign` succeeds (`build/ios/iphoneos/Runner.app`, 19.4MB) — proves the release Dart/Flutter compilation pipeline itself is sound, independent of signing. |
| iOS Simulator release build | ❌ Not applicable | `flutter build ios --simulator --release` fails immediately with `Release mode is not supported for simulators` — this is a Flutter tooling constraint, not a gap in this repo. Release-mode testing is only possible on a real device or via `--no-codesign` as above. |
| `flutter build ipa` (archive + export a signed IPA) | ✅ Yes | Succeeded using automatic signing on team `9KRJ83FMAF` (`Apple Distribution: Chia-hao Tai`): archive `build/ios/archive/Runner.xcarchive` (**179.2 MB**), exported to `build/ios/ipa/place_echo.ipa` (**21.9 MB**). Verified by `codesign -dv --verbose=2`: `Identifier=com.example.placeEcho`, `Authority=Apple Distribution: Chia-hao Tai (9KRJ83FMAF)` → `Apple Worldwide Developer Relations Certification Authority` → `Apple Root CA`, `TeamIdentifier=9KRJ83FMAF`; embedded provisioning profile is `iOS Team Store Provisioning Profile: com.example.placeEcho`, an App Store distribution profile (`get-task-allow = false`). See §1. |
| TestFlight upload (App Store Connect) | ❌ Not performed here | Needs an App Store Connect app record for the bundle id plus credentials (App Store Connect API key + issuer id, or an app-specific password) — not available in this environment and not guessed. Also not performed: install on a physical device or a TestFlight install — no physical iOS hardware was used anywhere in this delivery. |
| Android signed release build | ✅ Yes, with a development keystore | `flutter build apk --release` succeeds → `build/app/outputs/flutter-apk/app-release.apk`, **57.9 MB**, signed with a development upload key generated in this environment (not the client's) — see §2. |
| Android signature verification | ✅ Yes | `apksigner verify` exits 0; `--print-certs` shows `Signer #1 certificate DN: CN=Place Echo MVP, OU=Development, O=Place Echo, L=Taipei, C=TW` — i.e. signed by the upload key, not the Android debug key. Scheme results: **v1 (JAR) false, v2 true, v3 false, v4 false**. |
| On-device integration suite | ✅ Yes | 6 flows on iOS Simulator (iPhone 17 Pro, iOS 26.4) and 6 flows on an Android emulator (AVD `place_echo_test`, `system-images;android-36;google_apis;arm64-v8a`, Android 16 / API 36) — see `docs/TEST_REPORT.md`. |
| Signed release APK smoke test | ✅ Yes, on emulator only | Installed (`adb install -r`) and launched (`am start -n com.example.place_echo/.MainActivity`) on the same Android emulator: held foreground focus, no crash in `adb logcat -s AndroidRuntime:E`, and a screenshot confirmed the app renders (8 seeded pins, the「顯示 8 個地點」chip, bottom navigation). **Caveat:** OSM raster map tiles did not load — the map background rendered blank grey while pins and UI chrome rendered correctly. Most likely headless-emulator networking or the software GPU (`-gpu swiftshader_indirect`), not diagnosed further, and not retested on physical Android hardware. No physical Android or iOS device was used anywhere in this delivery. |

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

### Prerequisites — now satisfied in this environment

Two valid code-signing identities exist on this machine, confirmed with
`security find-identity -v -p codesigning`:

- `Apple Development: howard_tw@yahoo.com.tw (T48W5K7VC2)`
- `Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`

The Distribution identity means a paid Apple Developer Program membership
exists under team `9KRJ83FMAF`, and Xcode is signed in with it.
`ios/Runner.xcodeproj/project.pbxproj` already had
`DEVELOPMENT_TEAM = 9KRJ83FMAF` and `CODE_SIGN_STYLE = Automatic` set. The
bundle id used for this build was still `com.example.placeEcho`, the
Flutter template's placeholder (§0 below) — it was **not** changed before
building; see the side effect noted below.

### What was built and verified in this environment

```sh
flutter build ipa
```

succeeded using automatic signing on team `9KRJ83FMAF`, producing:

- Archive: `build/ios/archive/Runner.xcarchive` (**179.2 MB**)
- Exported, signed IPA: `build/ios/ipa/place_echo.ipa` (**21.9 MB**)
- Export artifacts alongside it: `ExportOptions.plist`,
  `DistributionSummary.plist`, `Packaging.log`

Build metadata reported: Version 1.0.0, Build 1, Display Name 地方記憶地圖,
Deployment Target 15.0.

The IPA was unpacked and inspected with `codesign -dv --verbose=2`:

- `Identifier=com.example.placeEcho`
- `Authority=Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`, then
  `Apple Worldwide Developer Relations Certification Authority`, then
  `Apple Root CA`
- `TeamIdentifier=9KRJ83FMAF`

The embedded provisioning profile is `iOS Team Store Provisioning Profile:
com.example.placeEcho` — an **App Store distribution** profile — whose
`get-task-allow` entitlement is `false`, which is what distinguishes a
distribution build from a development one. So this artifact is genuinely
TestFlight-uploadable: signed by the Distribution identity, not a
development or ad hoc build.

**Side effect worth disclosing:** because signing was `Automatic`, running
this build registered the App ID `com.example.placeEcho` on the client's
Apple Developer team (`9KRJ83FMAF`) and issued a Team Store provisioning
profile for it. The client may want to remove or rename this App ID once
they pick a real bundle id (§0) — right now it occupies the placeholder
identifier on their team.

**Two warnings emitted by this build that would block real App Store
review** — not softened, both must be fixed before this IPA (or any rebuild
of it) could pass review:

- `Your application still contains the default "com.example" bundle
  identifier.`
- `App icon is set to the default placeholder icon.` and `Launch image is
  set to the default placeholder icon.`

### What still has NOT happened

The IPA has **not** been uploaded to App Store Connect / TestFlight, and it
has **not** been installed on any physical device or tested through
TestFlight — no physical iOS hardware was used anywhere in this delivery.
Verification above was by `codesign`/signature inspection only.

Uploading needs:

1. An App Store Connect app record for the bundle id — change it from the
   placeholder per §0 first; the App ID side-effect above is on the
   placeholder id, not a final one.
2. Credentials: either an App Store Connect API key + issuer id, or an
   Apple ID app-specific password for `xcrun altool`/Transporter. Neither
   was available in this environment and neither was guessed.

### Steps to finish the upload

1. Bump `version`/build number in `pubspec.yaml` (`version: 1.0.0+1` today —
   the `+1` is the build number App Store Connect requires to increment on
   every upload) if rebuilding after the first upload for a given bundle id.
2. Rebuild if the bundle id or icons changed:
   ```sh
   flutter build ipa
   ```
   Output lands in `build/ios/ipa/`.
3. Upload via **Transporter** (Apple's GUI uploader, simplest) or
   `xcrun altool --upload-app` — either works from CLI once signed in with
   an app-specific password or API key.
4. In App Store Connect, the first upload for a new app blocks on two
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
     Store Connect upload attempt, which this environment did not perform.
   - Note: `Info.plist` already declares the three runtime permission
     strings the app needs — `NSPhotoLibraryUsageDescription`,
     `NSCameraUsageDescription`, `NSLocationWhenInUseUsageDescription` — so
     those specific prompts should not block upload.
5. Add testers under TestFlight → Internal Testing (any user with an App
   Store Connect role on the team, available immediately, no Beta App Review)
   or External Testing (any email, requires a first Beta App Review pass —
   budget a few days for that the first time).

## 2. Android: signed release APK

### Prerequisites

- Android SDK + a JDK (17+; this environment used OpenJDK 21, matching
  `compileOptions`/`jvmTarget` in `android/app/build.gradle.kts`) — both are
  installed in this environment (Android SDK at `~/Library/Android/sdk`;
  Flutter configured via `flutter config --android-sdk` and `--jdk-dir`).
  If reproducing elsewhere, install Android Studio (bundles both) or the
  standalone `cmdline-tools` + a JDK separately.
- The package name changed per §0. **This delivery's build still uses the
  placeholder `com.example.place_echo`** — the client must change it before
  a real release.

### Current repo state — signing is configured, but with a development key

`android/app/build.gradle.kts` now has a real `signingConfigs.create("release")`
block (commit `683e93d`) that reads `android/key.properties` and falls back
to the debug key **only** when that file is absent — a correct, standard
Flutter/Gradle setup, no longer the template's TODO. `android/key.properties`
is not committed (gitignored, along with `*.jks`/`*.p12`/`*.keystore` — see
`android/.gitignore`); `android/key.properties.example` **is** committed as
the template to copy.

For this delivery, a keystore was generated locally to prove the pipeline
end to end: `android/app/upload-keystore.p12` (PKCS12, alias `upload`, DN
`CN=Place Echo MVP, OU=Development, O=Place Echo, L=Taipei, C=TW`). It is
**explicitly a development key, not committed, and not fit for a real
release** — Google Play permanently binds an app to whichever upload key
signs its first submission, so the client must generate and securely retain
their own before submitting to Play. Using this repo's development key for
a real release would tie the client's Play listing to a keystore this
environment holds and could discard.

With that key in place, `flutter build apk --release` succeeded, producing
`build/app/outputs/flutter-apk/app-release.apk` (**57.9 MB**), and
`apksigner verify` confirmed it: exit 0, `--print-certs` reports
`Signer #1 certificate DN: CN=Place Echo MVP, ...` (the upload key, not the
debug key), with scheme results **v1 (JAR) false, v2 true, v3 false, v4
false** — the modern v2 scheme is what Android actually verifies against on
current devices; v1/v3/v4 are not enabled and that's fine for this build.

### Steps to redo this with your own keystore

1. Generate your own upload keystore (this delivery used a PKCS12 one via
   `keytool -genkeypair`; a classic `.jks` works the same way):
   ```sh
   keytool -genkey -v -keystore ~/upload-keystore.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   Store the resulting keystore file and its passwords securely — see
   `docs/HANDOVER_CHECKLIST.md` §4, losing it is unrecoverable for future
   updates to the same app.
2. Copy `android/key.properties.example` to `android/key.properties` (stays
   untracked) and fill in your values:
   ```properties
   storePassword=<...>
   keyPassword=<...>
   keyAlias=upload
   storeFile=/absolute/path/to/upload-keystore.jks
   ```
3. No Gradle changes needed — `signingConfigs.create("release")` in
   `android/app/build.gradle.kts` already reads `key.properties` and will
   pick up your keystore automatically.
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
   Confirm the certificate DN matches *your* upload keystore from step 1,
   not `CN=Place Echo MVP, OU=Development, ...` (this delivery's development
   key) and not the Android debug key.

### Emulator verification done in this delivery

An Android emulator was created and booted headless (AVD `place_echo_test`,
`system-images;android-36;google_apis;arm64-v8a`, "sdk gphone64 arm64",
Android 16 / API 36). The full integration suite passed on it —
`flutter test integration_test/app_test.dart -d emulator-5554` →
`00:51 +6: All tests passed!`, the same 6 flows as iOS — and the signed
release APK itself was installed (`adb install -r`) and launched
(`am start -n com.example.place_echo/.MainActivity`): it held foreground
focus, `adb logcat -s AndroidRuntime:E` showed no crash, and a screenshot
confirmed the app renders (8 seeded pins, the「顯示 8 個地點」chip, bottom
navigation). **Caveat:** the OSM raster map tiles did not load in that
headless emulator — the map background rendered blank grey while pins and
UI chrome rendered correctly. Most likely headless-emulator networking or
the software GPU (`-gpu swiftshader_indirect`), but this was not diagnosed
and not retested on a physical Android device — treat it as open until
checked on real hardware. See `docs/TEST_REPORT.md` for the full record.
No physical Android device was used anywhere in this delivery.

## 3. Summary for the client

This delivery includes source, migrations, deployment docs, the test
report, a signed **App Store distribution** IPA
(`build/ios/ipa/place_echo.ipa`, **21.9 MB**, verified by `codesign` — see
§1), and a signed Android release APK
(`build/app/outputs/flutter-apk/app-release.apk`, 57.9 MB). The iOS IPA is
signed with `Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`, a real
Distribution identity belonging to this environment's Apple Developer
account — it has **not** been uploaded to App Store Connect/TestFlight
(needs an App Store Connect app record and credentials not available here),
and it still carries the placeholder bundle id and default placeholder
icon/launch image, both flagged as blockers in §1. The Android APK is
signed with a **development** keystore generated in this environment, not
the client's own. A real Play Store submission requires the client to
generate their own upload keystore per §2 above and rebuild — reusing this
delivery's development key for a real release is not safe, since Google
Play permanently binds an app to whichever key signs its first submission.

On-device validation in this delivery covers: the iOS Simulator debug
build and 6-flow integration suite, the same 6-flow integration suite on an
Android emulator, and a smoke test of the signed release APK itself on that
emulator (installs, launches, no crash, UI renders — with one open caveat,
that map tiles did not load in the headless emulator; see §2). The signed
iOS IPA was verified by signature/provisioning-profile inspection only, not
by installing it on a device or through TestFlight. No physical Android or
iOS hardware, and no TestFlight or Play Store distribution, was used or
tested anywhere in this delivery — those remain to be done once the client
supplies the accounts and credentials listed in
`docs/HANDOVER_CHECKLIST.md`.
