import Foundation

public struct LidAwakeState: Equatable, Sendable {
    public var isEnabled: Bool
    /// 실제 값 읽기만으로는 예약을 알 수 없다. 성공한 켜기 결과에만 시각이 있다.
    public var expiresAt: Date?

    public init(isEnabled: Bool = false, expiresAt: Date? = nil) {
        self.isEnabled = isEnabled
        self.expiresAt = isEnabled ? expiresAt : nil
    }
}

public enum LidAwakeResult: Equatable, Sendable {
    case success(LidAwakeState)
    /// 사용자가 볼 한 줄 이유. 실패는 켜짐/꺼짐을 추측한 성공 값으로 바꾸지 않는다.
    case failure(String)
}

/// 구현을 링크하지 않는 빌드도 이 프로토콜과 순수 값 타입만 사용할 수 있다.
/// 동기 호출이므로 화면에서는 별도 직렬 큐에서 실행한다. 종료용 메서드만 짧은 제한 시간을 쓴다.
public protocol LidAwakeControlling: AnyObject {
    func readState() -> LidAwakeResult
    func enable(minutes: Int) -> LidAwakeResult
    func disable() -> LidAwakeResult
    /// 인증 UI 없이 한 번만 시도한다. 실패해도 기존 예약을 제거하지 않는다.
    func disableSilently() -> LidAwakeResult
}
