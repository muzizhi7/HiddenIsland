#if canImport(XCTest)
import XCTest
#else
import Foundation
#endif
@testable import IslandCore

final class TaskStateTests: XCTestCase {
    func event(_ kind: String, _ time: Double, session: String = "a", turn: String? = "t", progress: Double? = nil) -> TaskEvent {
        TaskEvent(appId: "codex", sessionId: session, turnId: turn, kind: kind, timestamp: time, project: "Project", progress: progress)
    }

    func testConcurrentSessionsAndTurnsRemainSeparate() {
        var ledger = TaskLedger()
        XCTAssertTrue(ledger.ingest(event("started", 10)))
        ledger.ingest(event("started", 11, session: "b"))
        XCTAssertEqual(ledger.tasks.count, 2)
        ledger.ingest(event("completed", 12))
        XCTAssertEqual(ledger.tasks.first { $0.sessionId == "b" }?.status, .running)
        ledger.ingest(event("started", 13, turn: "next"))
        XCTAssertEqual(ledger.tasks.first { $0.turnId == "next" }?.startedAt, 13)
    }

    func testLateActivityCannotResurrectCompletedTask() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        ledger.ingest(event("completed", 20))
        ledger.ingest(event("activity", 19))
        XCTAssertEqual(ledger.tasks.first?.status, .completed)
        XCTAssertEqual(ledger.tasks.first?.updatedAt, 20)
    }

    func testSessionOnlyNewPromptResetsClock() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10, turn: nil))
        ledger.ingest(event("completed", 20, turn: nil))
        ledger.ingest(event("started", 30, turn: nil))
        XCTAssertEqual(ledger.tasks.first?.status, .running)
        XCTAssertEqual(ledger.tasks.first?.startedAt, 30)
    }

    func testWaitingResumesOnlyOnNewActivity() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        ledger.ingest(event("waiting", 20))
        ledger.expire(now: 10000)
        XCTAssertEqual(ledger.tasks.first?.status, .waiting)
        ledger.ingest(event("activity", 10001))
        XCTAssertEqual(ledger.tasks.first?.status, .running)
    }

    func testLongSilenceBecomesUnknownNeverCompleted() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        ledger.expire(now: 1000)
        XCTAssertEqual(ledger.tasks.first?.status, .unknown)
    }

    func testSessionEndClosesActiveTurnsWithoutClaimingSuccess() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        ledger.ingest(event("ended", 12, turn: nil))
        XCTAssertEqual(ledger.tasks.first?.status, .unknown)
    }

    func testIdleAfterFailureCannotClaimSuccessfulCompletion() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        ledger.ingest(event("failed", 20))
        ledger.ingest(event("completed", 21))
        XCTAssertEqual(ledger.tasks.first?.status, .failed)
        ledger.ingest(event("started", 30))
        XCTAssertEqual(ledger.tasks.first?.status, .running)
    }

    func testExplicitDisconnectClearsWaitingWithoutCompletingIt() {
        var ledger = TaskLedger()
        ledger.ingest(event("waiting", 10))
        ledger.markDisconnected()
        XCTAssertEqual(ledger.tasks.first?.status, .unknown)
    }

    func testSessionEndRejectsLateEventsForPreviouslyUnseenTurn() {
        var ledger = TaskLedger()
        ledger.ingest(event("ended", 20, turn: nil))
        ledger.ingest(event("started", 10))
        XCTAssertTrue(ledger.tasks.isEmpty)
        ledger.ingest(event("started", 30, turn: "next"))
        XCTAssertEqual(ledger.tasks.count, 1)
        ledger.ingest(event("ended", 40, turn: nil))
        ledger.ingest(event("started", 35, turn: "late"))
        XCTAssertEqual(ledger.tasks.count, 1)
        XCTAssertEqual(ledger.tasks.first?.status, .unknown)
    }

    func testProgressDoesNotInventOrAcceptInvalidPercentages() {
        for value in [Double.nan, .infinity, -0.1, 1.1] {
            var ledger = TaskLedger()
            ledger.ingest(event("started", 10, progress: value))
            XCTAssertNil(ledger.tasks.first?.progress)
        }
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10, progress: 0.25))
        XCTAssertEqual(ledger.tasks.first?.progress, 0.25)
    }

    func testCompletionTimeoutAndDisabledSourcesAreRespected() {
        var ledger = TaskLedger()
        ledger.ingest(event("started", 10))
        XCTAssertTrue(ledger.visibleTasks(enabledApps: [], showCompleted: true, now: 11).isEmpty)
        ledger.ingest(event("completed", 20))
        XCTAssertEqual(ledger.visibleTasks(enabledApps: ["codex"], showCompleted: true, now: 21).count, 1)
        XCTAssertTrue(ledger.visibleTasks(enabledApps: ["codex"], showCompleted: false, now: 21).isEmpty)
        XCTAssertTrue(ledger.visibleTasks(enabledApps: ["codex"], showCompleted: true, now: 40).isEmpty)
    }

    func testInvalidIdentityAndFutureSchemasAreRejected() {
        var ledger = TaskLedger()
        var invalid = event("started", 10)
        invalid.schemaVersion = 2
        XCTAssertFalse(ledger.ingest(invalid))
        invalid.schemaVersion = 1
        invalid.appId = "unrecognized"
        XCTAssertFalse(ledger.ingest(invalid))
        invalid.appId = "codex"
        invalid.sessionId = ""
        XCTAssertFalse(ledger.ingest(invalid))
        XCTAssertTrue(ledger.tasks.isEmpty)
    }

    func testIslandLivesBesidePhysicalNotchWithoutAddingHeight() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let result = NotchGeometry.islandFrames(screen: screen, safeTop: 32,
                                               auxiliaryLeft: CGRect(x: 0, y: 950, width: 663, height: 32),
                                               auxiliaryRight: CGRect(x: 848, y: 950, width: 664, height: 32), appCount: 1, compact: true)
        XCTAssertEqual(result?.left, CGRect(x: 631, y: 950, width: 32, height: 32))
        XCTAssertEqual(result?.right, CGRect(x: 848, y: 950, width: 28, height: 32))
        XCTAssertEqual(result?.notch, CGRect(x: 663, y: 950, width: 185, height: 32))
        XCTAssertEqual(result?.frame, CGRect(x: 631, y: 950, width: 245, height: 32))
    }

    func testIslandUsesReportedNotchEdgesOnOffsetDisplays() {
        let result = NotchGeometry.islandFrames(screen: CGRect(x: 1512, y: -80, width: 1512, height: 982), safeTop: 32,
                                               auxiliaryLeft: CGRect(x: 1512, y: 870, width: 663, height: 32),
                                               auxiliaryRight: CGRect(x: 2360, y: 870, width: 664, height: 32), appCount: 2, compact: true)
        XCTAssertEqual(result?.left, CGRect(x: 2115, y: 870, width: 60, height: 32))
        XCTAssertEqual(result?.right, CGRect(x: 2360, y: 870, width: 28, height: 32))
        XCTAssertEqual(result?.frame, CGRect(x: 2115, y: 870, width: 273, height: 32))
    }

    func testIdleAndMissingNotchNeverCreateAnOverlay() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: 0, y: 950, width: 663, height: 32)
        let right = CGRect(x: 848, y: 950, width: 664, height: 32)
        XCTAssertNil(NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left, auxiliaryRight: right, appCount: 0, compact: true))
        XCTAssertNil(NotchGeometry.islandFrames(screen: screen, safeTop: 0, auxiliaryLeft: nil, auxiliaryRight: nil, appCount: 1, compact: true))
        XCTAssertNil(NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: nil, auxiliaryRight: right, appCount: 1, compact: true))
    }

    func testManyAppsIncreaseWidthOnlyWithinACappedArea() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let result = NotchGeometry.islandFrames(screen: screen, safeTop: 32,
                                               auxiliaryLeft: CGRect(x: 0, y: 950, width: 663, height: 32),
                                               auxiliaryRight: CGRect(x: 848, y: 950, width: 664, height: 32), appCount: 20, compact: true)
        XCTAssertEqual(result?.left.width, 88)
        XCTAssertEqual(result?.left.height, 32)
        XCTAssertEqual(result?.left.maxX, 663)
        XCTAssertEqual(result?.right.minX, 848)
    }

    func testFullscreenDetectionUsesTheCorrectDisplayOrigin() {
        let secondary = CGRect(x: 1512, y: -80, width: 1512, height: 982)
        XCTAssertFalse(NotchGeometry.isFullscreen(window: CGRect(x: 0, y: 32, width: 1512, height: 950), screen: secondary, primaryTop: 982, safeTop: 32))
        XCTAssertTrue(NotchGeometry.isFullscreen(window: CGRect(x: 1512, y: 112, width: 1512, height: 950), screen: secondary, primaryTop: 982, safeTop: 32))
        XCTAssertFalse(NotchGeometry.isFullscreen(window: CGRect(x: 1512, y: 112, width: 1512, height: 850), screen: secondary, primaryTop: 982, safeTop: 32))
    }

    func testMusicAndQuickControlsStayInTheTopSafeArea() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: 0, y: 950, width: 663, height: 32)
        let right = CGRect(x: 848, y: 950, width: 664, height: 32)
        let music = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left, auxiliaryRight: right, appCount: 0, compact: true, music: true)
        XCTAssertEqual(music?.frame, CGRect(x: 631, y: 950, width: 245, height: 32))
        let controls = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left, auxiliaryRight: right, appCount: 0, compact: true, music: true, transport: true)
        XCTAssertEqual(controls?.frame, CGRect(x: 631, y: 950, width: 301, height: 32))
        let both = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left, auxiliaryRight: right, appCount: 20, compact: true, music: true)
        XCTAssertEqual(both?.left.width, 60)
    }

    func testExpandedIslandKeepsItsTopAnchor() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        guard let placement = NotchGeometry.islandFrames(screen: screen, safeTop: 32,
            auxiliaryLeft: CGRect(x: 0, y: 950, width: 663, height: 32),
            auxiliaryRight: CGRect(x: 848, y: 950, width: 664, height: 32), appCount: 1, compact: true) else { return XCTAssertTrue(false) }
        let frame = NotchGeometry.expandedFrame(placement: placement, screen: screen, contentHeight: 196)
        XCTAssertEqual(frame, CGRect(x: 575, y: 754, width: 360, height: 228))
        XCTAssertEqual(frame?.maxY, screen.maxY)
        XCTAssertNil(NotchGeometry.expandedFrame(placement: placement, screen: screen, contentHeight: -1))
    }

    func testUtilitiesWorkAloneAndNeverExceedThreeSlots() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: 0, y: 950, width: 663, height: 32)
        let right = CGRect(x: 848, y: 950, width: 664, height: 32)
        let utility = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left,
            auxiliaryRight: right, appCount: 0, compact: true, utilityCount: 1)
        XCTAssertEqual(utility?.frame, CGRect(x: 631, y: 950, width: 245, height: 32))
        let all = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left,
            auxiliaryRight: right, appCount: 20, compact: true, music: true, utilityCount: 2)
        XCTAssertEqual(all?.left.width, 88)
        XCTAssertEqual(all?.frame.height, 32)
        let negative = NotchGeometry.islandFrames(screen: screen, safeTop: 32, auxiliaryLeft: left,
            auxiliaryRight: right, appCount: 0, compact: true, utilityCount: -1)
        XCTAssertNil(negative)
    }
}
