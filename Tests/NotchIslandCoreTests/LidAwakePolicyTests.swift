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
