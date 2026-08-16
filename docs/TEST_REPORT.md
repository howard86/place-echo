# Test Report

地方記憶地圖 (place_echo) — MVP delivery test report, per
`04_delivery_and_acceptance.md` §6 「測試報告」. Every result below was
produced by actually running the suite named next to it in this environment
on 2026-08-16, not inferred from reading the code.

## 1. Scope and method

Three independent layers, each exercising a different part of the system:

| Layer | What it covers | How |
|---|---|---|
| Flutter unit + acceptance | Every rule in `04_delivery_and_acceptance.md` §4 (存取控制 / 投稿與版本 / 圖片 / 地圖 / 檢舉與帳號), plus DTO/validation/repository/state-transition unit coverage | `flutter test`, run against the real `LocalBackend` (a genuine on-device JSON-file backend) — no mocks. Each test opens a fresh temp-directory store. |
| On-device integration | The same flows as driven from the actual widget tree, on a booted iOS Simulator and an Android emulator — the layer that catches UI-lifecycle defects static analysis and backend-only tests cannot | `flutter test integration_test/app_test.dart -d <device>`, a real `flutter run`-equivalent build installed and launched on the simulator/emulator. |
| Supabase / PostGIS | The SQL migrations that will back a future `SupabaseBackend` — schema load order, the moderation transaction's atomicity, PostGIS viewport RPCs, `blur_location` determinism | Not re-run for this report; read from `supabase/README.md`, which documents a container-based run (`postgis/postgis:16-3.4` in Docker) against a hand-built stand-in for Supabase's `auth`/`storage` scaffolding, and states plainly what it did and did not verify. |

The Flutter app itself ships entirely against `LocalBackend` today — there is
no live Supabase project, so the third layer is schema/RPC verification in
isolation, not an end-to-end test of the shipped app.

## 2. Environment

- Flutter 3.47.0 (channel stable), Dart 3.13.0, DevTools 2.60.0 — `flutter --version` / `flutter doctor -v`, run in this environment.
- macOS 26.5.2 (25F84, darwin-arm64), Xcode 26.4 (build 17E192), CocoaPods 1.17.0.
- iOS Simulator: **iPhone 17 Pro**, **iOS 26.4** (runtime `com.apple.CoreSimulator.SimRuntime.iOS-26-4`), UDID `FD11B806-3298-4035-A1CB-0F24F5B179D4`. App uninstalled from the simulator (`xcrun simctl uninstall`) before the integration run so `LocalBackend`'s demo-content seeding starts from a clean state, per `docs/SETUP.md`.
- Android: OpenJDK 21 and the Android command-line tools are now installed; `flutter doctor` is fully green, including `[✓] Android toolchain - develop for Android devices (Android SDK version 36.0.0)`. Android emulator: AVD `place_echo_test`, `system-images;android-36;google_apis;arm64-v8a` ("sdk gphone64 arm64"), Android 16 / API 36, booted headless (device id `emulator-5554`). See §6 for a tile-rendering caveat specific to this headless run.
- Postgres: `postgis/postgis:16-3.4` in Docker, per `supabase/README.md` — not re-run for this report; see §1.

## 3. Traceability — spec §4 最低驗收條件 → tests → result

Test names quoted verbatim from `test/acceptance_test.dart` (`flutter test`)
and `integration_test/app_test.dart` (on-device). All PASS results below are
from the runs in §4.

### 存取控制

| Acceptance criterion | Test(s) | Result |
|---|---|---|
| 訪客無法讀取 draft、pending、rejected 或 suspended 內容 | 存取控制 › `guest 無法讀取他人的 draft revision` | PASS |
| 非作者不能讀寫他人未發布 revision | 存取控制 › `非作者無法讀取或修改他人未發布的 revision` | PASS |
| 非管理員不能修改審核狀態 | 存取控制 › `非管理員無法呼叫審核相關 API` (also: `guest 無法呼叫任何管理端 API`) | PASS |
| Suspend 使用者無法透過直接 API 投稿 | 存取控制 › `停權使用者無法建立草稿、送審或檢舉` | PASS |
| 一般使用者無法新增或修改 admin role | 存取控制 › `一般使用者無法將自己設為 admin：介面上沒有這種方法，updateDisplayName 也不動 role` | PASS |

Supporting guest-boundary tests in the same group (`guest 無法送出投稿`, `guest
無法檢舉`, `guest 無法封鎖使用者`) reinforce the same criteria and also pass.

### 投稿與版本

| Acceptance criterion | Test(s) | Result |
|---|---|---|
| 新投稿送出後預設不可公開 | 投稿與版本 › `新投稿送出後，getPublicStory 回傳 notFound；核准後才可見` | PASS |
| 已發布故事修改後，舊版本持續公開 | 投稿與版本 › `編輯已發布故事會建立新版本，公開讀取仍回傳舊版本內容直到新版核准` | PASS |
| 新版本核准後原子性取代舊版本 | Same test (asserted in the same case, immediately after approval) + integration › `審核核准: approving the pending story publishes it` | PASS |
| 新版本拒絕後舊版本不受影響 | 投稿與版本 › `拒絕新版本後，原本公開的版本不受影響` + integration › `拒絕不影響已發布版本: rejecting a new revision leaves the published story untouched` | PASS |
| 管理員操作留下 actor、action、reason、target 與 timestamp | 投稿與版本 › `每次審核操作都會留下 actor、action、target 與 reason` | PASS — asserts `actorId`/`targetType`/`reason` on the recorded action. `createdAt` is a required, non-nullable field on `ModerationAction` (`lib/core/models.dart`), enforced by the type system, but is not separately asserted by this test. |

Also covered: `已有版本審核中時，無法再建立第二個併發的待審版本` (PASS), `rejectRevision 理由為空 -> validation` (PASS).

### 圖片

| Acceptance criterion | Test(s) | Result |
|---|---|---|
| 超過數量、大小或不支援格式的圖片遭拒絕 | 圖片 › `第 6 張圖片被拒絕：tooManyImages`, `圖片位元組數超過上限：imageTooLarge`, `圖片長邊超過上限：validation`, `位元組不是 JPEG/PNG 簽章：unsupportedMediaType` | PASS (4 tests) |
| 圖片保存路徑符合 ownership 規則 | 圖片 › `圖片儲存路徑以作者 user id 開頭（ownership-scoped）` | PASS |
| 公開版本不使用未核准 staging 圖片 | 圖片 › `未核准版本的圖片是 staging，不會出現在公開故事；核准後才出現` | PASS |
| 正規化圖片不保留 EXIF GPS | `test/image_pipeline_test.dart` — builds a JPEG genuinely carrying EXIF GPS, independently verifies the fixture has `hasGPSLatitude`/`hasGPSLongitude` before processing, then asserts the output has no GPS tags, empty EXIF, and no surviving APP1/Exif segment in the raw bytes (checked with a JPEG marker walker, not just the decoder's object model). Confirmed non-vacuous by mutation: disabling the strip fails the test. | Pass |

### 地圖

| Acceptance criterion | Test(s) | Result |
|---|---|---|
| RPC 拒絕異常 bounds 或 zoom | 地圖 › `zoom 低於 3 或高於 20 -> invalidZoom`, `地圖範圍過大 -> boundsTooLarge；不合法的 bounds -> validation` | PASS |
| 低 zoom 回傳 cluster features | 地圖 › `低 zoom 回傳 cluster feature；高 zoom 少量故事回傳個別 story features` | PASS |
| 高 zoom 回傳 individual pins | Same test | PASS |
| 超量時不靜默截斷造成錯誤 cluster count | 地圖 › `地圖不會靜默截斷：回傳數量在上限內，且 count 總和等於實際可見故事數` | PASS |
| 快速拖曳後，舊請求不覆蓋新 viewport | `test/map_stale_query_test.dart` — widget test driving `MapPage` against a controllable backend: two overlapping viewport queries are resolved out of order (newer first, then the stale one with different data) and the map is asserted to show the newer result. A negative control resolves in normal order and asserts the latest result does apply, so the guard test cannot pass by updates never happening. | Pass |

Also covered: `相同 viewport 重複查詢，cluster 中心點座標穩定` (PASS), `只有已發布、active、未刪除的故事出現在地圖上` (PASS).

### 檢舉與帳號

| Acceptance criterion | Test(s) | Result |
|---|---|---|
| 使用者可檢舉公開故事 | 檢舉與帳號 › `使用者可檢舉已發布故事，管理員可在 listReports 看到完整紀錄` | PASS |
| 管理員可處理或駁回檢舉並留下紀錄 | 檢舉與帳號 › `管理員可核准/駁回檢舉，皆需理由並留下稽核紀錄；重複處理已結案檢舉 -> invalidState` | PASS |
| 封鎖投稿者後，其內容對封鎖者隱藏 | 檢舉與帳號 › `封鎖後，被封鎖作者的故事對封鎖者隱藏，但其他人仍看得到` | PASS |
| 帳號刪除依凍結政策處理資料與圖片 | 檢舉與帳號 › `requestAccountDeletion：未發布版本刪除、已發布故事轉為 suspended（非刪除）、profile 標記刪除、session 清除` | PASS |

`test/acceptance_test.dart` also carries a supplementary `位置隱私` group
(location blurring/stability across repeated draft updates) not required by
§4 but adjacent to it; both its tests pass.

### On-device integration flows (`integration_test/app_test.dart`)

These re-run the higher-risk paths above through the real widget tree
instead of the backend API directly — this is what caught the `setState` and
tab-index defects in §5, which the backend-only suite and static analysis
both missed.

| Flow | Result |
|---|---|
| `訪客瀏覽: map loads with the 8 seeded published stories` | PASS |
| `訪客不能投稿: compose FAB routes to sign-in, not a draft editor` | PASS |
| `登入: admin OTP sign-in reveals the 審核 tab` | PASS |
| `帳號: signed-in profile and policy entries` | PASS |
| `拒絕不影響已發布版本: rejecting a new revision leaves the published story untouched` | PASS |
| `審核核准: approving the pending story publishes it` | PASS |

### Supabase / PostGIS (not re-run for this report)

Per `supabase/README.md`, a smoke test (`supabase/test/01_smoke.sql`) run
against a fresh `postgis/postgis:16-3.4` container asserts: `submit_revision`
→ `approve_revision` moves `stories.current_published_revision_id` and
writes a `moderation_actions` row; a second revision that is *rejected*
leaves that pointer on the first, approved revision, and writes its own
audit row; `map_features` returns the published story for a sane
viewport+zoom and raises `INVALID_ZOOM`/`BOUNDS_TOO_LARGE` for bad input;
`blur_location` is deterministic across repeated calls with the same input.
All of this is reported PASS in that document. See §6 for what this harness
explicitly does not cover.

## 4. Results — actual run output

```
$ flutter test
...
00:12 +56: All tests passed!
```
56 tests, 0 failures, ~12s — `test/backend_test.dart` and
`test/acceptance_test.dart` (48), `test/image_pipeline_test.dart` (6) and
`test/map_stale_query_test.dart` (2).

```
$ xcrun simctl uninstall FD11B806-3298-4035-A1CB-0F24F5B179D4 com.example.placeEcho
$ flutter test integration_test/app_test.dart -d FD11B806-3298-4035-A1CB-0F24F5B179D4
...
00:45 +6: All tests passed!
```
6 flows, 0 failures, ~45s of on-device execution (~65s wall-clock including
the ~13.5s Xcode build/install).

First attempt of the integration run failed to build
(`LocalBackend is missing implementations for these members: - Backend.imageFor`)
because another in-flight change was adding `Backend.imageFor` and its
`LocalBackend` implementation concurrently; the build error was unrelated to
this test task, so the run was retried once after that change landed, per
instruction, and passed clean.

```
$ flutter test integration_test/app_test.dart -d emulator-5554
...
00:51 +6: All tests passed!
```
Same 6 flows as the iOS run (訪客瀏覽, 訪客不能投稿, 登入, 審核核准, 拒絕不影響
已發布版本, 帳號), on the Android emulator described in §2, 0 failures.

Separately, the signed release APK itself (`build/app/outputs/flutter-apk/app-release.apk`,
see §6 of `docs/KNOWN_LIMITATIONS.md` and `docs/RELEASE.md`) was installed on
that emulator (`adb install -r`) and launched
(`am start -n com.example.place_echo/.MainActivity`): it held foreground
focus, `adb logcat -s AndroidRuntime:E` showed no crash, and a screenshot
confirmed the app renders — 8 seeded pins, the「顯示 8 個地點」chip, and the
bottom navigation. This is a smoke check of the signed build, not a re-run of
the integration suite against it.

```
$ flutter build ipa
...
Built IPA to build/ios/ipa
```
`flutter build ipa` succeeded on this machine, whose two valid code-signing
identities (`security find-identity -v -p codesigning`) —
`Apple Development: howard_tw@yahoo.com.tw (T48W5K7VC2)` and
`Apple Distribution: Chia-hao Tai (9KRJ83FMAF)` — confirm a paid Apple
Developer Program membership exists here under team `9KRJ83FMAF`, which
`ios/Runner.xcodeproj/project.pbxproj` already targets automatically. The
build produced archive `build/ios/archive/Runner.xcarchive` (**179.2 MB**)
and exported IPA `build/ios/ipa/place_echo.ipa` (**21.9 MB**), plus
`ExportOptions.plist`, `DistributionSummary.plist`, `Packaging.log`. Build
metadata: Version 1.0.0, Build 1, Display Name 地方記憶地圖, Deployment
Target 15.0.

```
$ codesign -dv --verbose=2 Payload/Runner.app
Identifier=com.example.placeEcho
Authority=Apple Distribution: Chia-hao Tai (9KRJ83FMAF)
Authority=Apple Worldwide Developer Relations Certification Authority
Authority=Apple Root CA
TeamIdentifier=9KRJ83FMAF
```
The IPA was unpacked and its signature inspected as above. The embedded
provisioning profile is `iOS Team Store Provisioning Profile:
com.example.placeEcho`, an **App Store distribution** profile whose
`get-task-allow` entitlement is `false` — confirming this is a genuine
distribution build, not a development one. **This verification was by
signature/provisioning-profile inspection only** — the IPA was **not**
installed on a physical device and **not** tested through TestFlight; no
physical iOS hardware was used anywhere in this delivery. Two warnings from
the build itself would block real App Store review and are recorded, not
softened: `Your application still contains the default "com.example" bundle
identifier.` and `App icon is set to the default placeholder icon.` /
`Launch image is set to the default placeholder icon.` A side effect of
automatic signing: this build registered the App ID `com.example.placeEcho`
on the client's Apple Developer team (`9KRJ83FMAF`) and issued a Team Store
provisioning profile for it — see `docs/RELEASE.md` §1.

## 5. Defects found and fixed during the build

Severity per `04_delivery_and_acceptance.md` §5 (S1: data leak / security
bypass / permanent data loss / app fails to launch — must be zero. S2: 登入
/瀏覽/投稿/審核 core flows cannot be completed — must be zero. S3: non-blocking
UI/copy/minor interaction — may ship as a known issue).

| # | Commit | Defect | Severity | Status |
|---|---|---|---|---|
| 1 | `0e3ab27` | `setState(() => _future = _fetch())` returns the assignment's value; Flutter asserts a setState callback returns nothing. In the three admin tabs the assertion threw uncaught and took the widget tree down, so **approve and reject were both non-functional**. In 我的投稿 the same pattern was swallowed by a surrounding catch, surfacing a bogus error while the list silently kept stale data. Found by driving the app on the simulator — the analyzer accepted all five call sites. | S2 | Fixed |
| 2 | `a9ed72d` | `handle_new_user()` (`0001_schema.sql`) assigned a two-branch `CASE` over string literals into the `profiles.role` enum column. Such a `CASE` resolves to `text`, and Postgres does not implicitly cast `text` to an enum on assignment — every first sign-in against a real Supabase project would fail. Found by actually running the migration against Postgres, not by hand-review. | S2 | Fixed |
| 3 | `a9ed72d` | The `story_revisions` insert RLS policy read the snapshot taken at the *start* of the INSERT statement, so it could not see the parent `stories` row its own `BEFORE INSERT` trigger had just created in the same statement — submitting a brand-new story would be rejected by RLS. Fixed by moving the ownership check into a deliberately non-`stable` PL/pgSQL helper. Found by actually running the migration, not by hand-review. | S2 | Fixed |
| 4 | `ef39136` | Tab selection was stored by numeric index; the 審核 tab appears/disappears with the admin role, so a stored index could point at a different tab after signing in, landing the admin on 審核 without tapping it. | S3 | Fixed |
| 5 | `ef39136` | The map tab is kept alive by an `IndexedStack` and only re-queries on camera movement, so a story approved or submitted elsewhere stayed invisible on the map until the user happened to pan. | S3 | Fixed |
| 6 | `27af6e6` | The seeded pending demo story's blurred pin sat ~4×10⁻⁶° from the default camera's east edge, so whether it appeared after approval depended on floating-point rounding. | S3 | Fixed |

All six were found by actually running the app or the database, not by
static analysis or code review alone — worth noting since #1's five call
sites and #2/#3's SQL all passed `flutter analyze` / hand-review respectively.

## 6. Known open defects and untested areas

Stated plainly, not softened:

- **A signed App Store distribution IPA now exists (`build/ios/ipa/
  place_echo.ipa`, 21.9 MB) and was verified by `codesign` signature and
  provisioning-profile inspection, but it has not been uploaded to
  TestFlight, not installed on a physical device, and not tested through
  TestFlight** — no physical iOS hardware was used anywhere in this
  delivery. The upload itself needs an App Store Connect app record and
  credentials not available here; the bundle id and app icon/launch image
  are still Flutter's placeholder defaults, which the build itself flagged
  as would-block-review warnings. See §4 and `docs/RELEASE.md` §1 for the
  full account.
- **A signed Android release APK now exists and was smoke-tested on an
  emulator, but only with a development keystore, and only on emulator —
  not on physical Android hardware, and not through Google Play.** The
  full integration suite (6 flows) also passed on the same emulator — see
  §4. See `docs/RELEASE.md` for exactly what was and wasn't verified.
- **OSM raster map tiles did not load in the headless Android emulator.**
  Pins, the「顯示 8 個地點」chip, and the bottom navigation all rendered
  correctly (§4), but the map background stayed blank grey, and still did
  after a 35-second settle on a second run. `adb logcat` showed no
  `SocketException`, no cleartext-traffic block, and no Flutter-level error;
  DNS resolved `tile.openstreetmap.org` but ping through the emulator's NAT
  showed 50% packet loss, and the image had no `curl` to test HTTPS directly.

  Evidence points to an emulator artifact rather than an app defect: the same
  tile layer, same code, renders correctly on the iOS Simulator and in a
  desktop browser. It was **not** root-caused, and was **not** retested on a
  physical Android device — treat Android tile rendering as unverified.
- **No real Supabase integration testing.** The Supabase layer was verified
  against a hand-built stand-in for `auth`/`storage` in a bare Postgres
  container (`supabase/test/00_prelude.sql`), never against an actual
  Supabase project's Auth/Storage/PostgREST stack. The Flutter app also does
  not talk to Supabase at all today — it ships against `LocalBackend`.
- **The RLS policy matrix is not exercised under real JWT-carried roles.**
  The smoke test simulates `auth.uid()`/role switching well enough to hit
  the policies it needs, not the full table × role × operation matrix in
  `0002_rls.sql`'s header comment, and never against real PostgREST-issued
  tokens.
- **No load or performance testing at the 5,000-published-story ceiling**
  `02_mvp_scope_v0.3.md` §8 assumes. `LocalBackend` does `O(n)` in-memory
  scans; the Postgres schema's GiST/btree indexes are the intended answer at
  scale but their query plans have never been measured
  (`EXPLAIN (ANALYZE, BUFFERS)`, called for in `03_technical_architecture.md`
  §4, has not been run).
- **No accessibility testing** (screen reader, dynamic type, contrast) and
  **no localisation testing beyond 繁體中文** — the app ships one locale by
  design (`02_mvp_scope_v0.3.md` §8), so there is nothing else to test
  against, but this has also not been separately verified.
- **Image normalisation is tested on synthetic JPEGs only.** The EXIF test
  builds its fixtures with the `image` package rather than using real camera
  output, so real-world HEIC from an iPhone, unusual EXIF layouts, and
  vendor-specific metadata blocks are not represented.
- **The Web Admin runs, but over its own data.** The console now loads in a
  browser and the moderation queue works (verified by serving `build/web`,
  loading it, and reaching the 審核 queue as `admin@example.com` with zero
  console errors). However the web build keeps an in-memory store seeded
  fresh on each page load, so it shares no state with the iOS app or with
  another browser tab, and nothing survives a reload. It demonstrates the
  console's flows; it is not yet a real multi-client moderation tool. That
  needs the Supabase backend behind both clients.
- **No automated tests run against the web build.** Its verification was
  manual browser checks, not a suite — there is no web equivalent of the
  iOS integration run.
- Further gaps (image cleanup on delete, server-side image re-verification,
  admin bootstrap being a hardcoded email, no CI) are catalogued in
  `docs/KNOWN_LIMITATIONS.md` and not repeated here.

## 7. S1/S2 status against the acceptance bar

Of the six defects found during this build (§5), all were S2 or S3; **zero
were S1**, and all six are fixed as of the commits cited. **Zero S1 and zero
S2 defects are open.** This satisfies the §5 acceptance bar ("驗收時 S1 與 S2
必須為零") for what has actually been tested.

That satisfaction is scoped to what §6 lists as tested: `LocalBackend`-backed
iOS Simulator and Android emulator behaviour, and the Supabase schema in
isolation. The Android run passed all 6 integration flows with the same
zero S1/S2 result as iOS, so this does not change the verdict — it broadens
what the verdict covers. It does not extend to a physical Android or iOS
device (both untested), a real Supabase deployment (never integrated), or
the Web Admin (it runs and its moderation queue works, but over its own
in-memory dataset and verified only by manual browser checks, not by any
suite) — see §6 for the complete list of what remains unverified
before a real store release, including the unexplained Android emulator tile
caveat.
