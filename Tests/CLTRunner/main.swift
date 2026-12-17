import Foundation

// Command Line Tools lacks XCTest's platform bundle. Run the same assertions locally.
class XCTestCase {}
var failures = 0
func XCTAssertTrue(_ value: @autoclosure () -> Bool, file: StaticString = #file, line: UInt = #line) {
    if !value() { failures += 1; print("FAIL \(file):\(line): expected true") }
}
func XCTAssertFalse(_ value: @autoclosure () -> Bool, file: StaticString = #file, line: UInt = #line) {
    XCTAssertTrue(!value(), file: file, line: line)
}
func XCTAssertEqual<T: Equatable>(_ lhs: @autoclosure () -> T, _ rhs: @autoclosure () -> T, file: StaticString = #file, line: UInt = #line) {
    let left = lhs(), right = rhs()
    if left != right { failures += 1; print("FAIL \(file):\(line): \(left) != \(right)") }
}
func XCTAssertNil<T>(_ value: @autoclosure () -> T?, file: StaticString = #file, line: UInt = #line) {
    XCTAssertTrue(value() == nil, file: file, line: line)
}
func XCTAssertLessThanOrEqual<T: Comparable>(_ lhs: @autoclosure () -> T, _ rhs: @autoclosure () -> T, file: StaticString = #file, line: UInt = #line) {
    XCTAssertTrue(lhs() <= rhs(), file: file, line: line)
}

let suite = TaskStateTests()
let tests: [(String, () -> Void)] = [
    ("concurrent sessions", suite.testConcurrentSessionsAndTurnsRemainSeparate),
    ("late activity", suite.testLateActivityCannotResurrectCompletedTask),
    ("new prompt clock", suite.testSessionOnlyNewPromptResetsClock),
    ("waiting lifecycle", suite.testWaitingResumesOnlyOnNewActivity),
    ("stale state", suite.testLongSilenceBecomesUnknownNeverCompleted),
    ("session end", suite.testSessionEndClosesActiveTurnsWithoutClaimingSuccess),
    ("failure remains failure", suite.testIdleAfterFailureCannotClaimSuccessfulCompletion),
    ("disconnect waiting", suite.testExplicitDisconnectClearsWaitingWithoutCompletingIt),
    ("session end watermark", suite.testSessionEndRejectsLateEventsForPreviouslyUnseenTurn),
    ("progress validity", suite.testProgressDoesNotInventOrAcceptInvalidPercentages),
    ("visibility", suite.testCompletionTimeoutAndDisabledSourcesAreRespected),
    ("invalid events", suite.testInvalidIdentityAndFutureSchemasAreRejected),
    ("island stays at notch height", suite.testIslandLivesBesidePhysicalNotchWithoutAddingHeight),
    ("offset notch edges", suite.testIslandUsesReportedNotchEdgesOnOffsetDisplays),
    ("idle adds no overlay", suite.testIdleAndMissingNotchNeverCreateAnOverlay),
    ("multiple app area cap", suite.testManyAppsIncreaseWidthOnlyWithinACappedArea),
    ("fullscreen display origin", suite.testFullscreenDetectionUsesTheCorrectDisplayOrigin),
    ("music and compact controls", suite.testMusicAndQuickControlsStayInTheTopSafeArea),
    ("expanded top anchor", suite.testExpandedIslandKeepsItsTopAnchor),
    ("utility slot cap", suite.testUtilitiesWorkAloneAndNeverExceedThreeSlots)
]
for (name, test) in tests {
    let before = failures
    test()
    print("\(before == failures ? "PASS" : "FAIL") \(name)")
}
print("\(tests.count) tests, \(failures) failed assertions")
exit(failures == 0 ? 0 : 1)
