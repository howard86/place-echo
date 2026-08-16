# 資產與權限移交清單

地方記憶地圖 (place_echo) — 對應 `04_delivery_and_acceptance.md` §6「交付物 ›
文件」與 `02_mvp_scope_v0.3.md` 第 12 項成功條件。狀態欄如實反映本次交付當下
的實際情況：多數第三方項目**尚未建立**，因為本期交付完全在 `LocalBackend`
（裝置端 JSON 檔案）上運作，尚未串接任何真實第三方服務。

標示 **🔴 阻擋正式上架** 的項目，是客戶在提交 App Store／Google Play 前必須
自行取得或指定負責方取得的項目；本次交付不包含它們。

## 1. 原始碼與版本控制

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| 原始碼 repo | 單一 Flutter repo，內含 mobile app、Web Admin 共用程式碼、Supabase migrations | 移交 repo 存取權（或完整 clone） | 開發方 → 客戶 |
| 交付分支 | `main`，本次交付時為 clean 狀態 | 標記／打 tag 對應本次驗收的 commit | 開發方 |
| Repo 託管帳號（GitHub/GitLab 等） | 依實際託管平台而定，不在本文件範圍內驗證 | 將客戶帳號加入具寫入權限的協作者，或移轉 repo 擁有權 | 依託管平台，客戶決定歸屬 |

## 2. Supabase

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| Supabase 組織／專案 | **不存在。** App 完全跑在 `LocalBackend` 上；`supabase/migrations/` 是尚未套用到任何真實專案的 schema。 | 建立 Supabase 組織與 Local／Staging／Production 三個專案（`docs/DEPLOYMENT.md` "Environments"），依 `docs/DEPLOYMENT.md` 套用 migrations | 客戶建立帳號／指定負責方執行 🔴 |
| 資料庫密碼 | 不存在（無專案） | 專案建立時產生，安全保存（密碼管理工具，不進版控） | 客戶 |
| Service role key | 不存在（無專案）。**重要：此金鑰永遠不得放入 Flutter App 或 Web client**（`.env.example` 明文警告，會繞過所有 RLS） | 僅存放於受信任的伺服器端環境（本專案目前沒有這類環境） | 客戶／未來後端負責方 |
| Anon (publishable) key | 不存在（無專案） | 專案建立時取得，可安全寫入 App 設定 | 客戶 |
| Storage buckets | 不存在（無專案）。`supabase/migrations/0004_storage.sql` 定義了 `story-media` bucket 的政策，尚未套用 | 隨 migrations 套用時一併建立 | 開發方執行套用，客戶擁有專案 |
| 管理員帳號 bootstrap | `handle_new_user()`（`0001_schema.sql`）與 `LocalBackend._seedAdminEmail` 都硬編碼 `admin@example.com` 為唯一自動取得 admin 角色的 email；schema 內沒有「升級為 admin」的 RPC | 正式使用前修改此 literal 為客戶實際管理員 email 並重新 migrate（`docs/DEPLOYMENT.md`） | 客戶指定 email，開發方修改 |

## 3. Apple

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| Apple Developer Program 會員資格 | **已存在於本環境。** `security find-identity -v -p codesigning` 列出兩組有效簽署身分：`Apple Development: howard_tw@yahoo.com.tw (T48W5K7VC2)` 與 `Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`，代表 team `9KRJ83FMAF` 下有一組付費 Apple Developer Program 會員資格，且已用其自動簽署成功產出 App Store distribution IPA（`build/ios/ipa/place_echo.ipa`，21.9 MB，`codesign` 驗證通過；見 `docs/RELEASE.md` §1） | 確認此帳號／team 即為客戶要長期使用的帳號，或改綁客戶自有的 Apple Developer 帳號 | 客戶確認歸屬 |
| App Store Connect | **App 記錄尚未建立。** 尚未在 App Store Connect 建立對應 `com.example.placeEcho`（或未來正式 bundle id）的 App 記錄，也沒有上傳用的憑證（App Store Connect API key + issuer id，或 App 專用密碼）——這是唯一仍缺的步驟，簽署後的 IPA 已就緒 | 於 Developer 帳號下建立 App 記錄，取得上傳憑證，執行 `docs/RELEASE.md` §1 所述上傳步驟 | 客戶／受託開發方 🔴 |
| Bundle identifier | **`com.example.placeEcho`** — 這是 Flutter 專案模板的預設值，尚未改成正式識別碼（`ios/Runner.xcodeproj/project.pbxproj`）。本次產出的簽署 IPA 仍是用這個佔位識別碼建置。**必須在任何正式發布前更換**，否則無法通過 App Store 審核（建置本身已產出此警告：`Your application still contains the default "com.example" bundle identifier.`），也可能與其他開發者的 App 衝突 | 決定最終 bundle id（通常為反向網域，如 `com.clientdomain.placeecho`），於 Xcode 專案與 `docs/RELEASE.md` 所述步驟中更新，並重新建置簽署 | 客戶決定命名，開發方執行 🔴 |
| App icon／Launch image | **仍為 Flutter 預設佔位圖示。** 建置本次 IPA 時明確產出兩則警告：`App icon is set to the default placeholder icon.` 與 `Launch image is set to the default placeholder icon.`——這會阻擋正式 App Store 審核 | 客戶提供正式 App icon 與啟動畫面素材，開發方置入並重新建置 | 客戶提供素材，開發方執行 🔴 |
| 簽署憑證（Signing certificate） | **已存在且已驗證可用。** `DEVELOPMENT_TEAM = 9KRJ83FMAF` 與 `CODE_SIGN_STYLE = Automatic`，對應簽署身分為 `Apple Distribution: Chia-hao Tai (9KRJ83FMAF)`；`flutter build ipa` 已用此身分成功簽署並經 `codesign -dv --verbose=2` 驗證（`TeamIdentifier=9KRJ83FMAF`，Authority chain 一路到 `Apple Root CA`）。**交接注意事項：** 因簽署方式為 `Automatic`，此次建置已在客戶的 Apple Developer team（`9KRJ83FMAF`）上**註冊了 App ID `com.example.placeEcho`，並核發了一份 `iOS Team Store Provisioning Profile: com.example.placeEcho`**——這是本次交付的副作用，客戶可能會想在改用正式 bundle id 後移除或更名這個佔位 App ID | 確認此憑證／team 的長期歸屬；決定是否移除或更名佔位 App ID | 客戶確認 |
| Provisioning profile | **已存在，但綁定的是佔位 bundle id。** 目前的 `iOS Team Store Provisioning Profile: com.example.placeEcho` 是自動簽署時產生的 App Store distribution profile（entitlement `get-task-allow = false`，確認為正式發布用而非開發用），並非對應最終 bundle id 的版本 | 更換為正式 bundle id 後，`Automatic` 簽署會在下次建置時自動重新產生對應 profile | 同上 |
| App Store Connect 上傳 | **尚未執行。** 簽署後的 IPA 從未上傳；僅缺 App Store Connect App 記錄與上傳憑證（見上方「App Store Connect」列），未曾嘗試猜測或略過 | 依 `docs/RELEASE.md` §1 步驟完成上傳 | 客戶／受託開發方 🔴 |
| TestFlight 測試名單 | 不存在 | 依 `02_mvp_scope_v0.3.md` §1「八週前置條件」所列，客戶提供測試裝置與測試人員名單 | 客戶 |

## 4. Google Play

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| Google Play 開發人員帳號 | 不存在於本環境 | 客戶需擁有或指定一組帳號 | 客戶 🔴 |
| Package name | **`com.example.place_echo`**（`android/app/build.gradle.kts` 的 `applicationId`／`namespace`）— 同樣是模板預設值，**必須在正式發布前更換**，且與 iOS 端的 bundle id 通常會採一致或對應命名 | 決定最終 package name 並更新 `build.gradle.kts` | 客戶決定命名，開發方執行 🔴 |
| 簽署 keystore | `android/app/build.gradle.kts` 已有真正的 `signingConfigs.create("release")`（commit `683e93d`），讀取未進版控的 `android/key.properties`，僅在該檔不存在時才退回 debug 簽署。本次交付用一組**本地開發用**的 keystore（`android/app/upload-keystore.p12`，PKCS12，alias `upload`，DN `CN=Place Echo MVP, OU=Development, O=Place Echo, L=Taipei, C=TW`）驗證了整條流程並產出簽署後的 release APK（57.9 MB，`apksigner verify` 通過），但**這組 keystore 未進版控、也不是客戶正式帳號的簽署身分**，不可用於正式上架 | 依 `docs/RELEASE.md` §2 步驟，客戶或受託方用 `keytool` 產生**自己的** upload keystore，複製 `android/key.properties.example` 為 `android/key.properties` 並填入，`signingConfigs` 已就緒無需再改 | 開發方提供範本與流程，客戶產生並保管正式 keystore 🔴 |
| Keystore 安全備份 | 不適用（keystore 尚未存在） | **一旦產生後務必多處安全備份**——遺失 upload keystore 將導致無法再對同一 App 發布更新，且無法復原，這是 Google Play 簽署機制的既定限制，非本專案缺陷 | 客戶 🔴（一次性、不可逆風險） |

## 5. 地圖／地址查詢

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| 地圖圖磚（Tiles） | 目前使用 **OpenStreetMap 公開 raster tiles**（`BRIEF.md` 凍結決策），無需帳號、無需付費，但受 [OSM Tile Usage Policy](https://operations.osmfoundation.org/policies/tiles) 約束（不可用於高流量正式產品） | 正式商用部署前，評估改用付費 tile 供應商（如 Mapbox、Google Maps 各平台專屬 API key）以符合流量與授權條款 | 客戶決定供應商並取得帳號／API key |
| 地址搜尋 | 目前使用 **OSM Nominatim** 公開服務（`.env.example` 的 `NOMINATIM_USER_AGENT`），同樣無帳號、有使用政策限制與速率限制 | 正式商用部署前，評估改用有 SLA 保證的地理編碼服務 | 客戶決定供應商並取得帳號／API key |
| 深色底圖（記憶牆改版新增） | App 已改為單一深色主題，但底圖仍是 OSM 淺色 raster。OSM 的使用政策禁止對其圖磚加濾鏡改色，因此**未**套用任何深色化處理 | 需選定提供深色 style 的供應商（自架 style 或商用 CDN），確認授權範圍與標註（attribution）呈現方式後替換 | 客戶決定供應商並取得帳號／API key |
| 裝置定位權限（記憶牆改版新增） | 專案未安裝任何定位套件，各平台亦未宣告定位權限；「快速捕捉」的地點改為開啟選擇地點頁 | 若要恢復「目前位置附近」，需加入定位套件、iOS `NSLocationWhenInUseUsageDescription`、Android `ACCESS_COARSE_LOCATION`，並補上繁中權限說明文案 | 客戶決定是否納入範圍 |

## 6. SMTP（Email OTP 寄信）

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| SMTP 供應商 | **不存在。** 目前 OTP 驗證碼直接顯示在 App 內（`LocalBackend.requestOtp`），未實際寄送任何 email，`BRIEF.md` 明訂本期範圍不含 SMTP | 選定供應商（如 SendGrid、Postmark、Amazon SES），於 Supabase Auth 後台設定 | 客戶選定並持有帳號 🔴（正式登入流程必要） |
| 寄件人網域 | 不存在 | 需先擁有網域（見第 8 項）才能設定寄件人與 SPF/DKIM | 客戶 |

## 7. 錯誤回報（Crash reporting）

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| Crash reporting 專案 | **不存在。** `03_technical_architecture.md` 將其列為架構的一部分，但本次交付未整合任何服務（如 Sentry、Firebase Crashlytics） | 選定服務、建立專案、於 App 中整合 SDK | 客戶選定，開發方或後續維運方整合 |

## 8. 網域、DNS、法律文件

| 項目 | 目前狀態 | 移交動作 | 負責方 |
|---|---|---|---|
| 正式網域 | 不存在（本期不含公開 Web 地圖或行銷網站，`02_mvp_scope_v0.3.md` §6） | 若後續需要（如 email 寄件網域、Deep link），由客戶取得並管理 DNS | 客戶 |
| 隱私權政策 | **佔位文字。** `lib/features/account/policy_page.dart` 目前顯示的是通用佔位說明，並在程式註解中明確標註「client owns the final legal copy per spec」 | 客戶提供正式法律文字，開發方替換佔位內容 | 客戶提供文字，開發方置入 🔴 |
| 使用者條款 | 同上，佔位文字 | 同上 | 客戶提供文字，開發方置入 🔴 |
| 社群規範 | 同上，佔位文字 | 同上 | 客戶提供文字，開發方置入 🔴 |
| 聯絡與申訴方式 | 同上，佔位文字 | 同上 | 客戶提供文字，開發方置入 |

## 9. 環境變數／機密（`.env.example`）

`.env.example` 目前記錄的是「未來 Supabase 版 Backend 會需要」的變數；App
今天實際上不讀取任何 `.env` 檔案（`LocalBackend` 不需要）。這些是移交時客戶
需要準備或確認的機密／設定：

| 變數 | 用途 | 目前狀態 |
|---|---|---|
| `SUPABASE_URL` | Supabase 專案 URL | 待 Supabase 專案建立後才存在 |
| `SUPABASE_ANON_KEY` | Supabase anon (publishable) key，可安全內嵌於 App | 待 Supabase 專案建立後才存在 |
| `SUPABASE_SERVICE_ROLE_KEY`（註解掉，僅供說明） | **絕對不可**放入此檔案實際填入的版本、App 或任何 client 可讀取的位置 | N/A — 刻意不提供欄位 |
| `OSM_TILE_URL_TEMPLATE` | OSM 圖磚服務位址 | 已有預設公開值，無需申請 |
| `NOMINATIM_BASE_URL` / `NOMINATIM_USER_AGENT` | OSM Nominatim 位址與必要的 User-Agent 標頭 | 已有預設公開值，無需申請 |

## 總結：阻擋正式上架的項目（🔴）

在客戶或指定負責方完成以下項目前，本專案**無法**提交 App Store／Google Play
正式審核，也無法讓 OTP 登入真正寄出 email：

1. App Store Connect 的 App 記錄與上傳憑證（Apple Developer Program 帳號與
   正式簽署憑證本身已存在於本環境，見第 3 節）；App icon／Launch image 素材
   需由佔位圖示替換。
2. Google Play 開發人員帳號、正式 upload keystore 及其安全備份。
3. iOS bundle identifier、Android package name 均需自 `com.example.*`
   預設值更換為正式識別碼——本次交付產出的簽署 IPA 仍使用佔位識別碼。
4. Supabase 正式專案（Local／Staging／Production）與其密碼、金鑰。
5. SMTP 供應商與寄件人網域，OTP 才能真正寄信而非僅顯示於 App 內。
6. 隱私權政策、使用者條款、社群規範的正式法律文字，取代目前的佔位文字。

以上均為 `02_mvp_scope_v0.3.md` §1「八週前置條件」原本要求在計畫開始前就
凍結的項目；本次交付範圍是「可供封閉測試與 UAT 的 Beta MVP」
（`02_mvp_scope_v0.3.md` §1），不包含這些帳號與正式上架代辦本身。
