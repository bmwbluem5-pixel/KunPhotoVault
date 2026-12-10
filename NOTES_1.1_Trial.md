# KunPhotoVault 1.1 — 14 天免費試用 + 一次買斷（StoreKit 2）

依 App Store 審查準則 3.1.1「以非消耗型 IAP 提供免費試用」的做法。

## 內購項目（非消耗型）
| Product ID | 名稱 | 價格 |
|---|---|---|
| `com.kunhua.KunPhotoVault.trial14` | 14 天免費試用 / 14-Day Free Trial | 免費（Free） |
| `com.kunhua.KunPhotoVault.unlock` | 完整版解鎖 / Full Unlock | US$0.99（自動換算，台灣 NT$30） |

- 試用到期日 = 試用交易（已驗證）的 `originalPurchaseDate` + 14 天。刪除重裝或恢復購買都不會重新計算。
- 已撤銷（退款）的交易不算。

## 鎖定規則（試用到期或尚未開始試用時）
**仍可使用**：瀏覽、左右滑動、雙指縮放、播放影片、分享出去、移動、刪除、搜尋、建立資料夾。舊照片永遠看得到。
**需要解鎖**：新增照片／影片，也就是「＋」的照片圖庫匯入，以及把「照片 App 分享到 KunPhotoVault」的項目存進保險庫。
- 試用到期後，從分享表單送進來的項目會先留在 App Group 收件匣，**不會遺失**。買斷或恢復購買後會自動存入。
- 「＋」改成打開試用／買斷畫面；「⋯」選單裡有「免費試用／買斷／恢復購買」。
- 每次開啟 App 會自動顯示一次試用／買斷畫面，可以關閉。

## 1.0 付費使用者自動解鎖（grandfathering）
- 使用 `AppTransaction.shared` 的 `originalAppVersion`。在 iOS 上它是**第一次下載時的 build 號（CFBundleVersion）**，不是版本號。
- 1.0 的 build 是 1–5（上架的是 build 5）；1.1 從 build 6 開始。
- 規則：正式環境（`environment == .production`）且 `originalAppVersion` 為整數 ≤ **5** → 永久解鎖。確認後會快取在本機（UserDefaults `kpv.grandfathered.v1`）。
- 沙盒／TestFlight／Xcode：`originalAppVersion` 固定是 "1.0"，因此視為「新使用者」，才能測試試用流程。所以 TestFlight 上無法測試 grandfathering 本身，只能靠單元測試。
- 驗證失敗或拿不到 AppTransaction（例如離線）：沿用快取。沒有快取的話**不鎖**（狀態 `.unknown`），寧可多放行，也不誤鎖付費使用者。
- 正式環境出現非整數的值：視為付費（寬鬆處理）。

### 風險：上架時機
如果 1.1（build ≥ 6）上架時 App 還是 US$0.99，這段期間買 1.1 的人不會被 grandfather，還要再買一次。
建議：1.1 用「手動發布」，發布當下同時把 App 價格改成免費。

## 檔案
- `EntitlementPolicy.swift`：純邏輯（單元測試在 `LogicTests/`，`cd LogicTests && swift test`）
- `PurchaseManager.swift`：StoreKit 2（`Product.products`、`purchase()`、`Transaction.currentEntitlements` / `updates`、`AppStore.sync()`、`AppTransaction`）
- `PaywallView.swift`：試用／買斷畫面（寫明 14 天、價格、一次性購買、非訂閱、恢復購買）
- `KunPhotoVault.storekit`：本機測試用 StoreKit 設定檔，已在 scheme 的 Run 動作中設定好
