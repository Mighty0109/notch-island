import XCTest
@testable import NotchIslandPower

/// 실행부 자체는 권한과 무관한 고정 명령으로만 검사한다. 전원/인증 명령은 실행하지 않는다.
final class LidAwakeCommandRunnerTests: XCTestCase {
    func testTimeoutAndLaunchFailureReturnWithoutBlocking() {
        let runner = SystemLidAwakeCommandRunner()
        let start = Date()
        XCTAssertEqual(runner.run(executable: "/bin/sleep", arguments: ["2"], timeout: 0.05), .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        guard case .launchFailed = runner.run(executable: "/nonexistent-notch-island-command", arguments: [], timeout: 1) else {
            return XCTFail("없는 실행 파일은 실행 실패여야 한다")
        }
    }

    func testLargeOutputIsDrainedOnBothStreamsWithBoundedStorage() {
        let result = SystemLidAwakeCommandRunner().run(executable: "/usr/bin/awk", arguments: [
            "BEGIN { for (i = 0; i < 20000; i++) { print \"output1234\"; print \"error12345\" > \"/dev/stderr\" } }"
        ], timeout: 3)
        guard case .completed(let code, let out, let err) = result else { return XCTFail("pipe 가 막힘: \(result)") }
        XCTAssertEqual(code, 0)
        XCTAssertEqual(out.utf8.count, 65_536)
        XCTAssertEqual(err.utf8.count, 65_536)
    }

    func testCommandIdentityUsesTheFullSingleLineShellArguments() throws {
        // 예약 명령 대신 읽기 전용 ps 만 실행해 macOS 의 argv 표시 계약을 확인한다.
        let body = "/bin/ps -ww -p \"$$\" -o command=; :"
        let result = SystemLidAwakeCommandRunner().run(executable: "/bin/sh",
            arguments: ["-c", body, LidAwakeScripts.marker, "60"], timeout: 2)
        if case .completed(_, let output, let error) = result,
           output.isEmpty, error.contains("/bin/ps: Operation not permitted") {
            throw XCTSkip("현재 실행 샌드박스가 ps 를 금지한다. 전체 명령줄 표시는 실기 확인 필요")
        }
        XCTAssertEqual(result, .completed(exitCode: 0, stdout: "/bin/sh -c \(body) \(LidAwakeScripts.marker) 60\n", stderr: ""))
    }

    func testCapturesBothStreamsAndExitStatus() {
        let result = SystemLidAwakeCommandRunner().run(executable: "/bin/sh",
            arguments: ["-c", "printf 'out'; printf 'err' >&2; exit 7"], timeout: 2)
        XCTAssertEqual(result, .completed(exitCode: 7, stdout: "out", stderr: "err"))
    }
}
