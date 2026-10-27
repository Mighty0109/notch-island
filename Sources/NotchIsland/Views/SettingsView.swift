import SwiftUI
import NotchIslandCore

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("동작") {
                Toggle("호버하면 펼치기 (0.3초 머무름)", isOn: $settings.hoverExpand)
                Toggle("알림 켜기 (메모리 압박 · 열 상태 · 충전기 연결)", isOn: $settings.alertsEnabled)
            }
            Section("옵션") {
                Toggle("로컬 모델 이름 표시", isOn: $settings.localModelEnabled)
                Text("펼침 동안 5초마다 로컬 서버 목록과 ComfyUI 실행 큐를 확인합니다. 모델 이름과 엔진·포트를 표시합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("덮개 닫아도 안 자기") {
                Stepper("자동 해제: \(settings.lidAwakeMinutes)분", value: $settings.lidAwakeMinutes,
                        in: LidAwakePolicy.minuteRange, step: 5)
                Text("기본 60분. 켜진 동안 시간을 바꾸면 관리자 인증 후 지금부터 다시 예약합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}
