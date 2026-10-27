import XCTest
@testable import NotchIslandCore

final class LidAwakePolicyTests: XCTestCase {
    func testMissingMalformedOrAmbiguousFlagsAreUnknown() {
        for output in ["", "sleep 1 (sleep prevented by caffeinate)", "SleepDisabled", "SleepDisabled 2",
                       "SleepDisabled true", "SleepDisabled 1 extra", "NotSleepDisabled 1", "sleepdisabled 1",
                       "SleepDisabled 0\nSleepDisabled 1"] {
            XCTAssertNil(LidAwakePolicy.parseSleepDisabled(output), output)
        }
        XCTAssertEqual(LidAwakePolicy.parseSleepDisabled("\tSleepDisabled\t1\r\n"), true)
    }

    func testTimerMinutesHaveASafeDefaultAndClampBeforeArithmetic() {
        XCTAssertEqual(LidAwakePolicy.defaultMinutes, 60)
        for (input, expected) in [(Int.min, 5), (0, 5), (5, 5), (60, 60), (480, 480), (Int.max, 480)] {
            XCTAssertEqual(LidAwakePolicy.clamp(minutes: input), expected)
        }
    }

    func testExpiryIncludesBoundaryAndNeverInventsUnknownReservation() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(LidAwakePolicy.isExpired(expiresAt: nil, now: now))
        XCTAssertFalse(LidAwakePolicy.isExpired(expiresAt: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(LidAwakePolicy.isExpired(expiresAt: now, now: now))
        XCTAssertTrue(LidAwakePolicy.isExpired(expiresAt: now.addingTimeInterval(-1), now: now))
    }

    func testReadsOnlyTheDedicatedSystemFlag() {
        let output = """
        System-wide power settings:
        Currently in use:
         SleepDisabled       0
         sleep               1 (sleep prevented by powerd, Amphetamine, caffeinate)
        """
        XCTAssertEqual(LidAwakePolicy.parseSleepDisabled(output), false)
        XCTAssertEqual(LidAwakePolicy.parseSleepDisabled(output.replacingOccurrences(of: "SleepDisabled       0", with: "SleepDisabled       1")), true)
    }
}
