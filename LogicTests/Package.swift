// swift-tools-version:5.9
// 試用／買斷／舊用戶判斷邏輯的單元測試（純 Foundation，可在 macOS 或 Linux 用 `swift test` 執行）
import PackageDescription

let package = Package(
    name: "EntitlementLogic",
    targets: [
        .target(name: "EntitlementLogic", path: "Sources/EntitlementLogic"),
        .testTarget(name: "EntitlementLogicTests", dependencies: ["EntitlementLogic"], path: "Tests/EntitlementLogicTests"),
    ]
)
