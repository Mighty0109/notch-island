import XCTest
@testable import NotchIslandPower

final class LidAwakeScriptTests: XCTestCase {
    func testBothQuotingLayersPreserveQuotesBackslashesAndLineBreaks() {
        XCTAssertEqual(LidAwakeScripts.shellQuote("a'b"), "'a'\\''b'")
        XCTAssertEqual(LidAwakeScripts.shellQuote("$(untrusted); \"text\""), "'$(untrusted); \"text\"'")
        let text = "a\"b\\c\n\r"
        let quoted = "\"a\\\"b\\\\c\\n\\r\""
        XCTAssertEqual(LidAwakeScripts.appleScriptQuote(text), quoted)
        XCTAssertEqual(LidAwakeScripts.authorized(text), "do shell script \(quoted) with administrator privileges")
    }




    func testShellProgramsParseWithoutExecutingAnySystemSettingCommand() {
        // -n 은 구문만 파싱한다. 이 테스트는 권한·전원 명령이나 예약 본문을 실행하지 않는다.
        for shell in [LidAwakeScripts.enable, LidAwakeScripts.disable] {
            let result = SystemLidAwakeCommandRunner().run(executable: "/bin/sh", arguments: ["-n", "-c", shell], timeout: 2)
            XCTAssertEqual(result, .completed(exitCode: 0, stdout: "", stderr: ""))
        }
    }
    func testEnableTurnsOnWithoutBackgroundTimerOrPidFileWrite() {
        let script = LidAwakeScripts.enable
        XCTAssertTrue(script.hasSuffix("/usr/bin/pmset -a disablesleep 1"))
        for forbidden in ["/bin/sleep", "timer", "pidfile=", "> ", " &", "/bin/kill"] {
            XCTAssertFalse(script.contains(forbidden), forbidden)
        }
    }

    func testEnableAndDisableClearOnlyTheLegacyReservationFiles() {
        let cleanup = "PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; /bin/rm -f \(LidAwakeScripts.shellQuote(LidAwakeScripts.legacyPidFile)); /bin/rmdir \(LidAwakeScripts.shellQuote(LidAwakeScripts.legacyLockDirectory)) 2>/dev/null; "
        XCTAssertEqual(LidAwakeScripts.enable, cleanup + "/usr/bin/pmset -a disablesleep 1")
        XCTAssertEqual(LidAwakeScripts.disable, cleanup + "/usr/bin/pmset -a disablesleep 0")
    }

}
