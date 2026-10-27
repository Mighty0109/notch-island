import Foundation

public enum LidAwakeCommandResult: Equatable, Sendable {
    case completed(exitCode: Int32, stdout: String, stderr: String)
    case timedOut
    case launchFailed(String)
}

/// 테스트는 이 경계에 가짜를 주입하며 실제 시스템 설정 명령을 실행하지 않는다.
public protocol LidAwakeCommandRunner {
    func run(executable: String, arguments: [String], timeout: TimeInterval) -> LidAwakeCommandResult
}
