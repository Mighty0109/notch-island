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

    func testRootProgramVariesOnlyByTheClampedIntegerMinuteArgument() {
        let shortest = LidAwakeScripts.enable(minutes: 5)
        let longest = LidAwakeScripts.enable(minutes: 480)
        XCTAssertEqual(LidAwakeScripts.enable(minutes: Int.min), shortest)
        XCTAssertEqual(LidAwakeScripts.enable(minutes: Int.max), longest)
        XCTAssertEqual(shortest.replacingOccurrences(of: "\(LidAwakeScripts.marker) 5 </dev/null",
                                                     with: "\(LidAwakeScripts.marker) 480 </dev/null"), longest)
        XCTAssertTrue(LidAwakeScripts.timerScript.contains("seconds=$(($1 * 60));"))
        XCTAssertTrue(LidAwakeScripts.timerScript.contains("[ \"$1\" -ge 5 ] && [ \"$1\" -le 480 ]"))
    }

    func testPidFileIsRootOwnedAndCancellationChecksFullProcessIdentityBeforeKill() {
        XCTAssertTrue(LidAwakeScripts.pidFile.hasPrefix("/var/run/"))
        XCTAssertTrue(LidAwakeScripts.lockDirectory.hasPrefix("/var/run/"))
        let script = LidAwakeScripts.disable
        XCTAssertFalse(script.contains("/tmp/"))
        XCTAssertFalse(script.contains("/Users/"))
        XCTAssertTrue(script.contains("umask 077;"))
        XCTAssertTrue(script.contains("[ ! -L \"$pidfile\" ] && [ -f \"$pidfile\" ]"))
        XCTAssertTrue(script.contains("/usr/bin/stat -f '%u' \"$pidfile\""))
        XCTAssertTrue(script.contains("case \"$pid\" in ''|*[!0-9]*) return 1;; esac;"))
        XCTAssertTrue(script.contains("[ \"$pid\" -gt 1 ] || return 1;"))
        XCTAssertTrue(script.contains("[ \"$owner\" = 0 ] || return 1;"))
        XCTAssertTrue(script.contains("/bin/ps -ww -p \"$1\" -o command="))
        XCTAssertTrue(script.contains("expected=\"/bin/sh -c $timer_script \(LidAwakeScripts.marker) \";"))
        XCTAssertTrue(script.contains("timer_matches \"$pid\" || return 1; /bin/kill -TERM \"$pid\""))
        // 설정 변경 실패 시 예약을 지우지 않는다. 조용한 종료도 같은 본문을 쓴다.
        XCTAssertTrue(script.hasSuffix("/usr/bin/pmset -a disablesleep 0 || exit 1; cancel_timer || exit 1;"))
    }

    func testReservationIsDetachedReadyBeforeEnableAndSerializedWithExpiry() throws {
        let script = LidAwakeScripts.enable(minutes: 60)
        XCTAssertTrue(script.contains("trap '' HUP; /bin/sh -c \"$timer_script\" \(LidAwakeScripts.marker) 60 </dev/null >/dev/null 2>&1 & timer_pid=$!;"))
        XCTAssertFalse(script.contains("nohup"), "관리자 권한 do shell script 에서 nohup 은 콘솔 분리 오류로 실패(2026-10-27)")
        XCTAssertTrue(script.contains("trap '' HUP"), "nohup 대신 SIGHUP 무시를 자식이 상속하게 한다(2026-10-27)")
        XCTAssertTrue(script.contains("printf '%s\\n' \"$timer_pid\" > \"$pidfile\""))
        XCTAssertTrue(script.contains("/bin/mkdir \"$lockdir\""))
        XCTAssertTrue(script.contains("[ \"$ready\" = 1 ] || exit 1; /usr/bin/pmset -a disablesleep 1"))
        let cancel = try XCTUnwrap(script.range(of: "cancel_timer || exit 1; trap '' HUP; /bin/sh -c"))
        let enable = try XCTUnwrap(script.range(of: "/usr/bin/pmset -a disablesleep 1"))
        XCTAssertLessThan(cancel.lowerBound, enable.lowerBound)
        let timer = LidAwakeScripts.timerScript
        XCTAssertFalse(timer.contains("\n"))
        XCTAssertTrue(timer.contains("[ \"$(/bin/cat \"$pidfile\")\" = \"$$\" ] || exit 0; /usr/bin/pmset -a disablesleep 0"))
        XCTAssertTrue(timer.contains("if ! acquire_lock; then /usr/bin/pmset -a disablesleep 0; exit 1; fi;"), "잠금 잔류 시 안전을 위해 꺼짐을 우선한다")
        XCTAssertTrue(timer.contains("-o ppid="))
        XCTAssertTrue(timer.contains("= \"/bin/sleep $seconds\""), "자식 정리도 부모와 명령을 확인한다")
    }

    func testShellProgramsParseWithoutExecutingAnySystemSettingCommand() {
        // -n 은 구문만 파싱한다. 이 테스트는 권한·전원 명령이나 예약 본문을 실행하지 않는다.
        for shell in [LidAwakeScripts.enable(minutes: 5), LidAwakeScripts.enable(minutes: 480),
                      LidAwakeScripts.disable, LidAwakeScripts.timerScript] {
            let result = SystemLidAwakeCommandRunner().run(executable: "/bin/sh", arguments: ["-n", "-c", shell], timeout: 2)
            XCTAssertEqual(result, .completed(exitCode: 0, stdout: "", stderr: ""))
        }
    }
}
