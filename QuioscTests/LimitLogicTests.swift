import XCTest
@testable import Quiosc

final class LatchingTests: XCTestCase {
    private let a = "aaaa0000aaaa0000aaaa0000aaaa0000"
    private let b = "bbbb1111bbbb1111bbbb1111bbbb1111"

    /// Per-app mode: an event latches only its own token; the other app stays open.
    func testPerAppEventLatchesOnlyThatToken() {
        let known: Set = [a, b]
        let first = Latching.latchedSet(after: "quiosc.app.\(a)", mode: .perApp, current: .empty, knownDigests: known)
        guard case let .latched(stateA, triggerA) = first else { return XCTFail("expected latch") }
        XCTAssertEqual(stateA.appDigests, [a])
        XCTAssertFalse(stateA.categories)
        XCTAssertEqual(triggerA, .perApp(digest: a))

        let second = Latching.latchedSet(after: "quiosc.app.\(b)", mode: .perApp, current: stateA, knownDigests: known)
        guard case let .latched(stateAB, _) = second else { return XCTFail("expected latch") }
        XCTAssertEqual(stateAB.appDigests, [a, b])
    }

    func testSharedModeLatchesWholeSelection() {
        let outcome = Latching.latchedSet(after: "quiosc.shared", mode: .shared, current: .empty, knownDigests: [a, b])
        XCTAssertEqual(outcome, .latched(LatchState(appDigests: [a, b], categories: true), .sharedAll))
    }

    func testCategoryEventInPerAppModeKeepsAppsAsTheyWere() {
        let current = LatchState(appDigests: [a], categories: false)
        let outcome = Latching.latchedSet(after: "quiosc.shared", mode: .perApp, current: current, knownDigests: [a, b])
        XCTAssertEqual(outcome, .latched(LatchState(appDigests: [a], categories: true), .categoriesOnly))
    }

    func testUnknownDigestIsRejected() {
        XCTAssertEqual(
            Latching.latchedSet(after: "quiosc.app.ffff", mode: .perApp, current: .empty, knownDigests: [a]),
            .unknownEvent
        )
    }

    func testDigestIsStable32Hex() {
        let d1 = OrderedAppToken.digest(of: Data("token".utf8))
        let d2 = OrderedAppToken.digest(of: Data("token".utf8))
        XCTAssertEqual(d1, d2)
        XCTAssertEqual(d1.count, 32)
        XCTAssertTrue(d1.allSatisfy { $0.isHexDigit })
    }
}

final class HandoffPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    func testArmedAlwaysSubmits() {
        var s = LimitSettings()
        s.handoffArmed = true
        XCTAssertTrue(HandoffPolicy.shouldSubmit(s, now: now))
    }

    func testRepostAfterThirtyMinutesUpToFour() {
        var s = LimitSettings()
        s.shieldsLatched = true
        s.lastHandoffAt = now.addingTimeInterval(-10 * 60)
        XCTAssertFalse(HandoffPolicy.shouldSubmit(s, now: now), "second open inside 30 minutes")

        s.lastHandoffAt = now.addingTimeInterval(-31 * 60)
        s.handoffPostsToday = 3
        XCTAssertTrue(HandoffPolicy.shouldSubmit(s, now: now))

        s.handoffPostsToday = 4
        XCTAssertFalse(HandoffPolicy.shouldSubmit(s, now: now))
    }

    func testNothingWhenNotLatched() {
        XCTAssertFalse(HandoffPolicy.shouldSubmit(LimitSettings(), now: now))
    }
}

final class LimitSettingsTests: XCTestCase {
    func testDecodingToleratesMissingFields() throws {
        let data = Data(#"{"featureEnabled":true,"sharedMinutes":45}"#.utf8)
        let s = try JSONDecoder().decode(LimitSettings.self, from: data)
        XCTAssertTrue(s.featureEnabled)
        XCTAssertEqual(s.sharedMinutes, 45)
        XCTAssertEqual(s.perAppMinutes, 30)
        XCTAssertEqual(s.mode, .shared)
    }

    func testRingBufferCapsAtFifty() {
        let defaults = UserDefaults(suiteName: "quiosc.tests.\(UUID().uuidString)")!
        let store = LimitStore(defaults: defaults)
        for i in 0..<60 { store.appendLog("event \(i)") }
        XCTAssertEqual(store.events.count, 50)
        XCTAssertEqual(store.events.first?.message, "event 10")
        XCTAssertEqual(store.events.last?.message, "event 59")
    }
}

final class RouterTests: XCTestCase {
    @MainActor
    func testOnlyTodayRouteIsHandled() {
        let router = Router()
        router.tab = .settings
        router.handle(URL(string: "quiosc://saved")!)
        XCTAssertEqual(router.tab, .settings)
        router.handle(URL(string: "quiosc://today")!)
        XCTAssertEqual(router.tab, .today)
    }
}
