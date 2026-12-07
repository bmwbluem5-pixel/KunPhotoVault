# 相片保險庫 1.1：Share Extension 上線前需要執行長核准／建立的項目

（本檔不在 Xcode 專案內，不會打包進 App。）

## Apple Developer 入口網站（Certificates, Identifiers & Profiles）
1. Identifiers → App Groups → 新增 `group.com.kunhua.KunPhotoVault`
2. Identifiers → App IDs → `com.kunhua.KunPhotoVault` → 勾選 App Groups → Configure → 選上面那個群組 → Save
   - 這會讓目前的 App Store 描述檔（7JYY3CU6C2）失效，需要重新產生（Codemagic `fetch-signing-files --create` 會自動建新的）。
3. Identifiers → App IDs → 新增 `com.kunhua.KunPhotoVault.ShareExtension`（Explicit），勾選 App Groups，指定同一個群組
4. 不需要新的發佈憑證：沿用目前唯一的 Distribution 憑證 62S57929D9。

## App Store Connect
- 不需要為 Extension 建新的 App 紀錄（Extension 跟著主 App 一起上傳）。
- App 隱私維持「不收集資料」：分享是使用者主動把檔案交給其他 App，Extension 只把檔案存在本機 App Group，不連網。

## 版本號（建議，尚未修改）
- MARKETING_VERSION 1.0 → 1.1（主 App 與 Extension 兩個 target 都要改，必須一致）
- build 號由 Codemagic 自動遞增（腳本會同時改兩個 target 的 CURRENT_PROJECT_VERSION）

## Codemagic
- codemagic.yaml 已加入第二個 `fetch-signing-files "$SHARE_EXT_BUNDLE_ID"`（標記 FLAGGED）。
- submit_to_testflight / submit_to_app_store 仍為 false；只上傳內部 TestFlight。
- 觸發條件仍只限 main 分支 push；1.1 分支要建置需手動指定分支並經執行長同意。
