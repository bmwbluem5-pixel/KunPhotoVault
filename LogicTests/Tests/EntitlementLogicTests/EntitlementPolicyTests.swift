import XCTest
@testable import EntitlementLogic

final class EntitlementPolicyTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: 舊用戶（1.0 付費者）判斷

    func testProductionBuildsUpToFiveArePaid() {
        for build in ["1", "2", "3", "4", "5"] {
            XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: build, isProduction: true, verified: true), .paid, build)
        }
    }

    func testProductionBuildSixAndLaterAreNotPaid() {
        for build in ["6", "7", "42"] {
            XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: build, isProduction: true, verified: true), .notPaid, build)
        }
    }

    func testSandboxAndTestFlightAreNotGrandfathered() {
        // 沙盒／TestFlight 的 originalAppVersion 固定是 "1.0"
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: "1.0", isProduction: false, verified: true), .notPaid)
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: "3", isProduction: false, verified: true), .notPaid)
    }

    func testVerificationFailureIsUndetermined() {
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: "3", isProduction: true, verified: false), .undetermined)
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: nil, isProduction: true, verified: true), .undetermined)
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: "  ", isProduction: true, verified: true), .undetermined)
    }

    func testUnexpectedNonIntegerInProductionIsGenerous() {
        XCTAssertEqual(EntitlementPolicy.grandfather(originalAppVersion: "1.0", isProduction: true, verified: true), .paid)
    }

    // MARK: 試用期

    func testTrialExpiryIsFourteenDays() {
        XCTAssertEqual(EntitlementPolicy.trialExpiry(from: now), now.addingTimeInterval(14 * day))
    }

    func testDaysRemainingRoundsUp() {
        let expiry = now.addingTimeInterval(14 * day)
        XCTAssertEqual(EntitlementPolicy.daysRemaining(until: expiry, now: now), 14)
        XCTAssertEqual(EntitlementPolicy.daysRemaining(until: expiry, now: expiry.addingTimeInterval(-1)), 1)
        XCTAssertEqual(EntitlementPolicy.daysRemaining(until: expiry, now: expiry), 0)
        XCTAssertEqual(EntitlementPolicy.daysRemaining(until: expiry, now: expiry.addingTimeInterval(day)), 0)
    }

    // MARK: 最終權限

    private func resolve(_ g: GrandfatherCheck, cached: Bool = false, unlock: Bool = false, trial: Date? = nil) -> Entitlement {
        EntitlementPolicy.resolve(grandfather: g, cachedGrandfathered: cached, unlockOwned: unlock, trialPurchaseDate: trial, now: now)
    }

    func testUnlockWinsOverEverything() {
        XCTAssertEqual(resolve(.notPaid, unlock: true, trial: now.addingTimeInterval(-30 * day)), .unlocked)
        XCTAssertEqual(resolve(.undetermined, unlock: true), .unlocked)
    }

    func testGrandfatheredUsersAreUnlocked() {
        XCTAssertEqual(resolve(.paid), .grandfathered)
        XCTAssertTrue(resolve(.paid).canAddItems)
        XCTAssertTrue(resolve(.paid).isPermanentlyUnlocked)
    }

    func testCachedGrandfatherSurvivesVerificationFailure() {
        XCTAssertEqual(resolve(.undetermined, cached: true), .grandfathered)
        XCTAssertEqual(resolve(.notPaid, cached: true), .grandfathered)
    }

    func testUndeterminedWithoutCacheDoesNotLock() {
        let e = resolve(.undetermined)
        XCTAssertEqual(e, .unknown)
        XCTAssertTrue(e.canAddItems)
        XCTAssertFalse(e.isPermanentlyUnlocked)
    }

    func testNewUserWithoutTrialIsNotStartedAndLocked() {
        let e = resolve(.notPaid)
        XCTAssertEqual(e, .notStarted)
        XCTAssertFalse(e.canAddItems)
    }

    func testActiveTrialAllowsAdding() {
        let start = now.addingTimeInterval(-3 * day)
        let e = resolve(.notPaid, trial: start)
        XCTAssertEqual(e, .trial(expires: start.addingTimeInterval(14 * day)))
        XCTAssertTrue(e.canAddItems)
    }

    func testTrialExpiresExactlyAtFourteenDays() {
        let start = now.addingTimeInterval(-14 * day)
        let e = resolve(.notPaid, trial: start)
        XCTAssertEqual(e, .trialExpired(expiredAt: now))
        XCTAssertFalse(e.canAddItems)
        XCTAssertTrue(resolve(.notPaid, trial: start.addingTimeInterval(1)).canAddItems)
    }

    func testProductIDs() {
        XCTAssertEqual(ProductIDs.trial, "com.kunhua.KunPhotoVault.trial14")
        XCTAssertEqual(ProductIDs.unlock, "com.kunhua.KunPhotoVault.unlock")
        XCTAssertEqual(ProductIDs.all.count, 2)
    }
}
