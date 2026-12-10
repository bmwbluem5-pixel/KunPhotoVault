import SwiftUI
import StoreKit

/// 試用／買斷畫面。清楚寫出：試用 14 天、價格、一次性購買（不是訂閱）、照片不會被鎖。
struct PaywallView: View {
    @ObservedObject private var purchases = PurchaseManager.shared
    @Environment(\.dismiss) private var dismiss
    /// 有幾個從「照片」App 分享進來、等解鎖後才存入的項目
    var pendingShareCount: Int = 0

    // 明確寫出 init：struct 有 private 屬性時，自動產生的 memberwise init 不能跨檔案呼叫
    init(pendingShareCount: Int = 0) {
        self.pendingShareCount = pendingShareCount
    }

    private var headline: String {
        switch purchases.entitlement {
        case .trialExpired:
            return "14 天免費試用已結束"
        case .trial(let expires):
            let days = EntitlementPolicy.daysRemaining(until: expires, now: Date())
            return "免費試用中，還剩 \(days) 天"
        case .grandfathered, .unlocked:
            return "已解鎖完整版"
        case .notStarted, .unknown:
            return "免費試用 14 天"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 56))
                        .foregroundColor(.accentColor)
                        .padding(.top, 24)

                    Text(headline)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)

                    VStack(alignment: .leading, spacing: 10) {
                        bullet("前 14 天免費使用所有功能，不需要輸入付款資料。")
                        bullet("試用結束後，一次買斷 \(purchases.unlockPriceText) 即可永久使用。")
                        bullet("買斷是一次性購買，不是訂閱，不會自動續約或扣款。")
                        bullet("試用結束後沒有買斷，你的照片和影片仍然可以瀏覽、放大、分享和刪除，只是不能再新增。")
                        bullet("已付費購買 1.0 版的使用者自動解鎖，不用再付費。")
                    }
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))

                    if pendingShareCount > 0 {
                        Text("有 \(pendingShareCount) 個從「照片」分享的項目正在等待，解鎖後會自動存入保險庫。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    actionButtons

                    Text("付款由 Apple 處理並計入你的 Apple 帳號。本 App 不收集任何個人資料。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(appDisplayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
            .overlay {
                if purchases.isWorking {
                    ProgressView()
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
                }
            }
            .alert("提示", isPresented: messageBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(purchases.lastMessage ?? "")
            }
            .task {
                if purchases.products.isEmpty { await purchases.loadProducts() }
            }
            .onChange(of: purchases.entitlement) { newValue in
                // 開始試用或買斷成功就關閉
                switch newValue {
                case .trial, .unlocked, .grandfathered:
                    dismiss()
                default:
                    break
                }
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        VStack(spacing: 12) {
            if purchases.entitlement == .notStarted {
                Button {
                    Task { await purchases.purchase(productID: ProductIDs.trial) }
                } label: {
                    Text("開始 14 天免費試用")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }

            if !purchases.entitlement.isPermanentlyUnlocked {
                Button {
                    Task { await purchases.purchase(productID: ProductIDs.unlock) }
                } label: {
                    Text("一次買斷 \(purchases.unlockPriceText)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(purchases.entitlement == .notStarted ? .secondary : .accentColor)

                Button("恢復購買") {
                    Task { await purchases.restore() }
                }
                .padding(.top, 4)
            }
        }
        .disabled(purchases.isWorking)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.accentColor)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var messageBinding: Binding<Bool> {
        Binding(get: { purchases.lastMessage != nil }, set: { if !$0 { purchases.lastMessage = nil } })
    }
}
