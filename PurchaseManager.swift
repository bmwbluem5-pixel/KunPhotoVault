import Foundation
import StoreKit

/// StoreKit 2：讀取 1.0 付費身分、試用、買斷，並處理購買與恢復購買。只在主 App 使用。
@MainActor
final class PurchaseManager: ObservableObject {
    static let shared = PurchaseManager()

    @Published private(set) var entitlement: Entitlement = .unknown
    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var isWorking = false
    @Published private(set) var hasRefreshed = false
    @Published var lastMessage: String?
    /// 由任何畫面要求顯示試用／買斷畫面（ContentView 負責呈現）
    @Published var isPaywallPresented = false
    /// 從「照片」分享進來、等解鎖才存入的項目數
    @Published var pendingShareCount = 0

    private static let grandfatherCacheKey = "kpv.grandfathered.v1"
    private var updatesTask: Task<Void, Never>?

    private init() {
        // 監聽交易更新（例如在其他裝置買斷、家長核准的延遲購買、退款撤銷）
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    var trialProduct: Product? { products[ProductIDs.trial] }
    var unlockProduct: Product? { products[ProductIDs.unlock] }

    /// 顯示用價格：優先用 App Store 回傳的在地價格（台灣顯示 NT$30），拿不到時顯示預設文字
    var unlockPriceText: String { unlockProduct?.displayPrice ?? "US$0.99（台灣 NT$30）" }

    func loadProducts() async {
        do {
            let list = try await Product.products(for: Array(ProductIDs.all))
            var map: [String: Product] = [:]
            for product in list { map[product.id] = product }
            products = map
        } catch {
            // 離線時沿用空清單，購買按鈕會提示稍後再試
        }
    }

    func refresh() async {
        let check = await grandfatherCheck()
        if check == .paid {
            UserDefaults.standard.set(true, forKey: Self.grandfatherCacheKey)
        }
        let cached = UserDefaults.standard.bool(forKey: Self.grandfatherCacheKey)

        var unlockOwned = false
        var trialDate: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            switch transaction.productID {
            case ProductIDs.unlock:
                unlockOwned = true
            case ProductIDs.trial:
                // originalPurchaseDate：重新安裝或恢復購買也不會重置試用期
                let date = transaction.originalPurchaseDate
                trialDate = min(trialDate ?? date, date)
            default:
                break
            }
        }

        entitlement = EntitlementPolicy.resolve(
            grandfather: check,
            cachedGrandfathered: cached,
            unlockOwned: unlockOwned,
            trialPurchaseDate: trialDate,
            now: Date()
        )
        hasRefreshed = true
    }

    private func grandfatherCheck() async -> GrandfatherCheck {
        do {
            let result = try await AppTransaction.shared
            switch result {
            case .verified(let app):
                return EntitlementPolicy.grandfather(
                    originalAppVersion: app.originalAppVersion,
                    isProduction: app.environment == .production,
                    verified: true
                )
            case .unverified:
                return .undetermined
            }
        } catch {
            return .undetermined
        }
    }

    func purchase(productID: String) async {
        if products[productID] == nil { await loadProducts() }
        guard let product = products[productID] else {
            lastMessage = "目前無法連線到 App Store，請確認網路後再試一次。"
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                } else {
                    lastMessage = "這筆購買無法驗證，請稍後再試或按「恢復購買」。"
                }
            case .pending:
                lastMessage = "購買正在等待確認（例如家長同意），完成後會自動解鎖。"
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            lastMessage = "購買沒有完成：\(error.localizedDescription)"
        }
        await refresh()
    }

    func restore() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await AppStore.sync()
        } catch {
            lastMessage = "恢復購買沒有完成：\(error.localizedDescription)"
        }
        await refresh()
        if !entitlement.isPermanentlyUnlocked, lastMessage == nil {
            lastMessage = "找不到可恢復的買斷紀錄。"
        }
    }
}
