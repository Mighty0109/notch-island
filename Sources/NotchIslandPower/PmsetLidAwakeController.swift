import Foundation
import NotchIslandCore

/// 시스템 값은 매 요청마다 읽는다. 이 계층은 폴링이나 화면 상태를 갖지 않는다.
public final class PmsetLidAwakeController: LidAwakeControlling {
    private let runner: LidAwakeCommandRunner
    public init(runner: LidAwakeCommandRunner = SystemLidAwakeCommandRunner()) {
        self.runner = runner
    }

    public func enable() -> LidAwakeResult {
        change(shell: LidAwakeScripts.enable, enabled: true)
    }

    public func disable() -> LidAwakeResult {
        change(shell: LidAwakeScripts.disable, enabled: false)
    }

    public func readState() -> LidAwakeResult {
        readState(timeout: 3)
    }

    private func readState(timeout: TimeInterval) -> LidAwakeResult {
        let result = runner.run(executable: "/usr/bin/pmset", arguments: ["-g"], timeout: timeout)
        switch result {
        case .completed(let code, let output, _) where code == 0:
            guard let enabled = LidAwakePolicy.parseSleepDisabled(output) else {
                return .failure("전원 설정에서 현재 값을 확인할 수 없습니다.")
            }
            return .success(LidAwakeState(isEnabled: enabled))
        case .timedOut: return .failure("전원 설정 확인 시간이 초과되었습니다.")
        default: return .failure("전원 설정을 읽지 못했습니다.")
        }
    }

    private func change(shell: String, enabled: Bool) -> LidAwakeResult {
        let result = runner.run(executable: "/usr/bin/osascript", arguments: ["-e", LidAwakeScripts.authorized(shell)], timeout: 120)
        switch result {
        case .timedOut: return .failure("전원 설정 변경 시간이 초과되었습니다.")
        case .launchFailed: return .failure("전원 설정 명령을 실행하지 못했습니다.")
        case .completed(let code, _, let error) where code != 0:
            if error.contains("(-128)") { return .failure("관리자 인증이 취소되었습니다.") }
            return .failure("관리자 권한 또는 전원 설정 변경에 실패했습니다.")
        default: break
        }
        // 명령 종료 코드만으로 켜짐을 단정하지 않는다. 실제 시스템 값을 다시 읽어 확인한다.
        switch readState(timeout: 3) {
        case .success(let state) where state.isEnabled == enabled:
            return .success(state)
        case .failure(let reason): return .failure(reason)
        default: return .failure("전원 설정이 요청한 값으로 바뀌지 않았습니다.")
        }
    }
}
