import Foundation

public struct LidAwakeState: Equatable, Sendable {
    public var isEnabled: Bool
    public init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }
}

public enum LidAwakeResult: Equatable, Sendable {
    case success(LidAwakeState)
    /// 사용자가 볼 한 줄 이유. 실패는 켜짐/꺼짐을 추측한 성공 값으로 바꾸지 않는다.
    case failure(String)
}

/// 구현을 링크하지 않는 빌드도 이 프로토콜과 순수 값 타입만 사용할 수 있다.
/// 동기 호출이므로 화면에서는 별도 직렬 큐에서 실행한다. 호출은 직렬로 처리한다.
public protocol LidAwakeControlling: AnyObject {
    func readState() -> LidAwakeResult
    func enable() -> LidAwakeResult
    func disable() -> LidAwakeResult
}
