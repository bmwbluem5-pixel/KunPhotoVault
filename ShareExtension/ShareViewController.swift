import UIKit

/// 系統「照片」App（或其他 App）分享選單中的「相片保險庫」。
/// 把分享的照片／影片原檔存進 App Group 收件匣，下次打開相片保險庫時自動搬進保險庫最上層。
/// 不連網、不上傳，所有檔案只存在這台裝置。
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let statusLabel = UILabel()
    private var didStart = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.25)

        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        view.addSubview(card)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        card.addSubview(spinner)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "正在存入相片保險庫…"
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        card.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 280),
            spinner.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            spinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 16),
            statusLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            statusLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        Task { await saveSharedItems() }
    }

    @MainActor
    private func saveSharedItems() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }

        guard let inbox = ShareInbox.inboxURL() else {
            await finish("無法存取相片保險庫（App Group 尚未設定）。", success: false)
            return
        }
        guard !providers.isEmpty else {
            await finish("沒有可以存入的照片或影片。", success: false)
            return
        }

        var saved = 0
        var failed = 0
        for (index, provider) in providers.enumerated() {
            statusLabel.text = "正在存入相片保險庫… \(index + 1) / \(providers.count)"
            if await ShareInbox.save(provider: provider, into: inbox) {
                saved += 1
            } else {
                failed += 1
            }
        }

        if failed == 0 {
            await finish("已存入 \(saved) 個項目。\n打開相片保險庫就會看到。", success: true)
        } else {
            await finish("已存入 \(saved) 個，\(failed) 個無法存入（格式不支援或讀取失敗）。", success: saved > 0)
        }
    }

    @MainActor
    private func finish(_ message: String, success: Bool) async {
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.text = message
        try? await Task.sleep(nanoseconds: success ? 1_200_000_000 : 2_500_000_000)
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
