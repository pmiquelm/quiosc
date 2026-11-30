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

final class UsageMilestoneTests: XCTestCase {
    private let a = "aaaa0000aaaa0000aaaa0000aaaa0000"
    private let today = "2026-11-29"

    func testNamesRoundTripAndDoNotCollideWithBudgets() {
        let shared = UsageMilestones.eventName(percent: 25, scope: .shared)
        let app = UsageMilestones.eventName(percent: 75, scope: .app(digest: a))
        XCTAssertEqual(UsageMilestones.parse(shared), UsageMilestones.Milestone(percent: 25, scope: .shared))
        XCTAssertEqual(UsageMilestones.parse(app), UsageMilestones.Milestone(percent: 75, scope: .app(digest: a)))
        XCTAssertNil(UsageMilestones.parse(Latching.sharedEventName))
        XCTAssertNil(UsageMilestones.parse(Latching.perAppPrefix + a))
        XCTAssertNil(UsageMilestones.parse("quiosc.milestone.100"))
        XCTAssertEqual(Latching.latchedSet(after: shared, mode: .shared, current: .empty, knownDigests: [a]), .unknownEvent)
    }

    func testThresholdsAreQuartersInSeconds() {
        XCTAssertEqual(UsageMilestones.threshold(percent: 25, of: 30), DateComponents(minute: 7, second: 30))
        XCTAssertEqual(UsageMilestones.threshold(percent: 50, of: 30), DateComponents(minute: 15, second: 0))
        XCTAssertEqual(UsageMilestones.threshold(percent: 25, of: 5), DateComponents(minute: 1, second: 15))
    }

    func testCopy() {
        let c = UsageMilestones.copy(for: UsageMilestones.Milestone(percent: 50, scope: .shared), budgetMinutes: 30)
        XCTAssertEqual(c.title, "50% of today’s time used")
        XCTAssertTrue(c.body.hasPrefix("15 of 30 minutes"))
    }

    func testPostsOncePerDayAndNotWhenShielded() {
        var s = LimitSettings()
        s.featureEnabled = true
        let name = UsageMilestones.eventName(percent: 25, scope: .shared)
        let m = UsageMilestones.Milestone(percent: 25, scope: .shared)
        XCTAssertTrue(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: today))

        s.milestonesDay = today
        s.milestonesPosted = [name]
        XCTAssertFalse(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: today))
        XCTAssertTrue(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: "2026-11-30"))

        s.milestonesPosted = []
        s.shieldsLatched = true
        XCTAssertFalse(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: today))

        s.shieldsLatched = false
        s.milestoneNotifications = false
        XCTAssertFalse(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: today))
    }

    func testPerAppSkipsAnAppAlreadyShielded() {
        var s = LimitSettings()
        s.featureEnabled = true
        s.mode = .perApp
        let m = UsageMilestones.Milestone(percent: 50, scope: .app(digest: a))
        let name = UsageMilestones.eventName(percent: 50, scope: m.scope)
        XCTAssertTrue(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: .empty, today: today))
        let latched = LatchState(appDigests: [a], categories: false)
        XCTAssertFalse(UsageMilestones.shouldPost(name, milestone: m, settings: s, latch: latched, today: today))
    }
}
