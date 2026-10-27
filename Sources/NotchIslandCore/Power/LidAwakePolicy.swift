import Foundation

/// 덮개 동작의 순수 정책. 시스템 접근이나 화면 상태를 갖지 않는다.
public enum LidAwakePolicy {
    public static let defaultMinutes = 60
    public static let minuteRange = 5...480

    public static func clamp(minutes: Int) -> Int {
        min(minuteRange.upperBound, max(minuteRange.lowerBound, minutes))
    }

    /// 예약 시각이 없으면 만료를 추측하지 않는다. 실제 켜짐 여부는 별도로 읽어야 한다.
    public static func isExpired(expiresAt: Date?, now: Date) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }

    /// 전용 플래그만 읽는다. 다른 앱이 잠자기를 막는다는 문구는 이 설정과 무관하다.
    public static func parseSleepDisabled(_ output: String) -> Bool? {
        let rows = output.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
            .filter { $0.first == "SleepDisabled" }
        guard rows.count == 1, let fields = rows.first, fields.count == 2 else { return nil }
        switch fields[1] {
        case "0": return false
        case "1": return true
        default: return nil
        }
    }
}
