import XCTest
import NotchIslandCore
@testable import NotchIslandPower

private final class FakeLidAwakeRunner: LidAwakeCommandRunner {
    struct Call {
        let executable: String
        let arguments: [String]
        let timeout: TimeInterval
    }
    var calls: [Call] = []
    var results: [LidAwakeCommandResult]
    init(_ results: [LidAwakeCommandResult]) { self.results = results }
    func run(executable: String, arguments: [String], timeout: TimeInterval) -> LidAwakeCommandResult {
        calls.append(Call(executable: executable, arguments: arguments, timeout: timeout))
        guard !results.isEmpty else {
            XCTFail("예정에 없던 명령: \(executable)")
            return .launchFailed("가짜 결과 없음")
        }
        return results.removeFirst()
    }
}

final class LidAwakeControllerTests: XCTestCase {
    func testCancellationDenialTimeoutAndLaunchFailureNeverClaimSuccessOrRetryAuthorization() {
        let failures: [(LidAwakeCommandResult, String)] = [
            (.completed(exitCode: 1, stdout: "", stderr: "execution error: User canceled. (-128)"), "취소"),
            (.completed(exitCode: 1, stdout: "", stderr: "not authorized\nsecond line"), "권한"),
            (.timedOut, "시간"),
            (.launchFailed("not executable\nsecond line"), "실행")
        ]
        for (failure, expectedReason) in failures {
            for operation in 0...1 {
                let runner = FakeLidAwakeRunner([failure])
                let controller = PmsetLidAwakeController(runner: runner)
                let result: LidAwakeResult
                switch operation {
                case 0: result = controller.enable()
                default: result = controller.disable()
                }
                guard case .failure(let reason) = result else { XCTFail("실패를 성공으로 표시: \(result)"); continue }
                XCTAssertTrue(reason.contains(expectedReason), reason)
                XCTAssertEqual(reason.split(whereSeparator: \.isNewline).count, 1)
                XCTAssertEqual(runner.calls.count, 1, "실패 뒤 재인증/읽기/예약 삭제를 하지 않는다")
            }
        }
    }

    func testSuccessfulCommandMustBeConfirmedByActualSystemValue() {
        for readResult: LidAwakeCommandResult in [
            .completed(exitCode: 0, stdout: "SleepDisabled 0", stderr: ""),
            .completed(exitCode: 0, stdout: "sleep 1 (sleep prevented by caffeinate)", stderr: ""),
            .completed(exitCode: 1, stdout: "SleepDisabled 1", stderr: "failed"),
            .timedOut
        ] {
            let runner = FakeLidAwakeRunner([.completed(exitCode: 0, stdout: "", stderr: ""), readResult])
            let result = PmsetLidAwakeController(runner: runner).enable()
            guard case .failure = result else { XCTFail("실제 값 확인 실패를 켜짐으로 표시: \(result)"); continue }
            XCTAssertEqual(runner.calls.count, 2)
        }
        let runner = FakeLidAwakeRunner([
            .completed(exitCode: 0, stdout: "", stderr: ""),
            .completed(exitCode: 0, stdout: "SleepDisabled 1", stderr: "")
        ])
        guard case .failure = PmsetLidAwakeController(runner: runner).disable() else { return XCTFail("꺼짐도 확인해야 한다") }
    }


    func testUnknownOrFailedReadIsNeverOffOrOnByGuessing() {
        for response: LidAwakeCommandResult in [
            .completed(exitCode: 0, stdout: "SleepDisabled broken", stderr: ""),
            .completed(exitCode: 1, stdout: "SleepDisabled 1", stderr: "failed"),
            .timedOut, .launchFailed("unavailable")
        ] {
            guard case .failure = PmsetLidAwakeController(runner: FakeLidAwakeRunner([response])).readState() else {
                XCTFail("알 수 없는 상태를 성공으로 표시")
                continue
            }
        }
    }



    func testReadsActualFlagWithoutAuthorizationOrATimer() {
        let runner = FakeLidAwakeRunner([.completed(exitCode: 0, stdout: "SleepDisabled 1\n", stderr: "")])
        let controller = PmsetLidAwakeController(runner: runner)
        XCTAssertEqual(controller.readState(), .success(LidAwakeState(isEnabled: true)))
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertEqual(runner.calls.first?.executable, "/usr/bin/pmset")
        XCTAssertEqual(runner.calls.first?.arguments, ["-g"])
    }
    func testEnableAndDisableUsePasswordPromptOnlyAndConfirmActualValue() throws {
        for enabled in [true, false] {
            let runner = FakeLidAwakeRunner([
                .completed(exitCode: 0, stdout: "", stderr: ""),
                .completed(exitCode: 0, stdout: "SleepDisabled \(enabled ? 1 : 0)", stderr: "")
            ])
            let controller = PmsetLidAwakeController(runner: runner)
            XCTAssertEqual(enabled ? controller.enable() : controller.disable(), .success(LidAwakeState(isEnabled: enabled)))
            XCTAssertEqual(runner.calls.map(\.executable), ["/usr/bin/osascript", "/usr/bin/pmset"])
            let first = try XCTUnwrap(runner.calls.first)
            XCTAssertEqual(first.timeout, 120)
            XCTAssertTrue(try XCTUnwrap(first.arguments.last).hasSuffix(" with administrator privileges"))
            XCTAssertEqual(runner.calls.last?.arguments, ["-g"])
            XCTAssertEqual(runner.calls.last?.timeout, 3)
        }
    }

}
