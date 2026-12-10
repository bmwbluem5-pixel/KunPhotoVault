import Foundation

// MARK: - 1.1 免費試用 14 天＋一次買斷（純邏輯，不依賴 StoreKit，可單元測試）
//
// 依 App Store 審核準則 3.1.1：免費下載的 App 用「NT$0 的非消耗型項目」開始試用，
// 試用期限由 Apple 簽署的交易日期（originalPurchaseDate）＋14 天決定，不靠本機旗標。
// 試用到期後：照片仍可瀏覽、放大、分享出去、移動、刪除、搜尋；只有「新增照片／影片」
// （相簿匯入、從「照片」App 分享進來）需要買斷。使用者不會因為沒付費而拿不到自己的照片。

enum ProductIDs {
    static let trial = "com.kunhua.KunPhotoVault.trial14"
    static let unlock = "com.kunhua.KunPhotoVault.unlock"
    static let all: Set<String> = [trial, unlock]
}

/// 是否為付費版 1.0 的購買者（由 AppTransaction.originalAppVersion 判斷）
enum GrandfatherCheck: Equatable {
    case paid
    case notPaid
    /// 無法判斷：離線、驗證失敗、或拿不到 AppTransaction
    case undetermined
}

enum Entitlement: Equatable {
    /// 付費買過 1.0（build 1–5），自動解鎖
    case grandfathered
    /// 已一次買斷
    case unlocked
    /// 試用中，到期時間
    case trial(expires: Date)
    /// 試用已結束
    case trialExpired(expiredAt: Date)
    /// 尚未開始試用（新使用者）
    case notStarted
    /// 暫時無法驗證且沒有快取結果：先不鎖，避免誤鎖付費使用者；下次回前景再檢查
    case unknown

    /// 能不能新增照片／影片
    var canAddItems: Bool {
        switch self {
        case .grandfathered, .unlocked, .trial, .unknown:
            return true
        case .trialExpired, .notStarted:
            return false
        }
    }

    var isPermanentlyUnlocked: Bool {
        self == .grandfathered || self == .unlocked
    }
}

enum EntitlementPolicy {
    static let trialDays = 14
    /// 1.0 付費版用過的最大 build 號（App Store Connect 上 1.0 的 build 為 1–5，上架的是 5）。
    /// 1.1 起 build 號一律 ≥ 6（codemagic.yaml 有下限保護）。
    static let lastPaidBuild = 5

    /// iOS 的 originalAppVersion 是 CFBundleVersion（build 號），不是行銷版本。
    /// - isProduction: AppTransaction.environment == .production。
    ///   沙盒／TestFlight／Xcode 一律回傳 "1.0"，無法代表真實購買版本，所以視為未付費（才能測試試用流程）。
    static func grandfather(originalAppVersion: String?, isProduction: Bool, verified: Bool) -> GrandfatherCheck {
        guard verified else { return .undetermined }
        guard let raw = originalAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .undetermined
        }
        guard isProduction else { return .notPaid }
        if let build = Int(raw) {
            return build <= lastPaidBuild ? .paid : .notPaid
        }
        // 正式環境理論上一定是整數 build 號；若出現其他格式（例如 "1.0"），寧可多解鎖也不誤鎖付費使用者
        return .paid
    }

    static func trialExpiry(from purchaseDate: Date) -> Date {
        purchaseDate.addingTimeInterval(TimeInterval(trialDays) * 24 * 60 * 60)
    }

    /// 試用剩幾天（無條件進位；到期後為 0）
    static func daysRemaining(until expiry: Date, now: Date) -> Int {
        let seconds = expiry.timeIntervalSince(now)
        guard seconds > 0 else { return 0 }
        return Int((seconds / 86_400).rounded(.up))
    }

    /// - grandfather: 本次 AppTransaction 判斷結果
    /// - cachedGrandfathered: 先前曾確認為 1.0 付費者（存於本機），離線或驗證失敗時沿用
    /// - unlockOwned: 有已驗證、未撤銷的買斷交易
    /// - trialPurchaseDate: 試用項目已驗證交易的 originalPurchaseDate（沒有則 nil）
    static func resolve(grandfather: GrandfatherCheck,
                        cachedGrandfathered: Bool,
                        unlockOwned: Bool,
                        trialPurchaseDate: Date?,
                        now: Date) -> Entitlement {
        if unlockOwned { return .unlocked }
        if grandfather == .paid || cachedGrandfathered { return .grandfathered }
        // 無法確認是不是 1.0 付費者時，一律先不鎖（避免誤鎖付費使用者）
        if grandfather == .undetermined { return .unknown }
        if let purchased = trialPurchaseDate {
            let expiry = trialExpiry(from: purchased)
            return now < expiry ? .trial(expires: expiry) : .trialExpired(expiredAt: expiry)
        }
        return .notStarted
    }
}
