import XCTest
import Combine
@testable import NotchIsland
import NotchIslandCore

/// 모든 앱 테스트는 이 가짜만 주입한다. 시스템 실행부는 가져오지 않는다.
final class LidAwakeTestController: LidAwakeControlling {
    private let lock = NSLock()
    private var storedRead: LidAwakeResult = .success(LidAwakeState())
    private var storedCalls: [String] = []
    var now = Date(timeIntervalSince1970: 1_000)
    var failure: String?
    var silentFailure: String?
    var firstEnableGate: DispatchSemaphore?
    var readResult: LidAwakeResult {
        get { lock.withLock { storedRead } }
        set { lock.withLock { storedRead = newValue } }
    }
    var calls: [String] { lock.withLock { storedCalls } }
    func readState() -> LidAwakeResult {
        lock.withLock { storedCalls.append("read"); return storedRead }
    }
    func enable(minutes: Int) -> LidAwakeResult {
        let first = lock.withLock {
            storedCalls.append("enable:\(minutes)")
            return storedCalls.filter { $0.hasPrefix("enable:") }.count == 1
        }
        if first { _ = firstEnableGate?.wait(timeout: .now() + 2) }
        return lock.withLock {
            if let failure { return .failure(failure) }
            let state = LidAwakeState(isEnabled: true, expiresAt: now.addingTimeInterval(Double(minutes * 60)))
            storedRead = .success(LidAwakeState(isEnabled: true))
            return .success(state)
        }
    }
    func disable() -> LidAwakeResult {
        lock.withLock {
            storedCalls.append("disable")
            if let failure { return .failure(failure) }
            storedRead = .success(LidAwakeState())
            return storedRead
        }
    }
    func disableSilently() -> LidAwakeResult {
        lock.withLock {
            storedCalls.append("silent")
            if let silentFailure { return .failure(silentFailure) }
            storedRead = .success(LidAwakeState())
            return storedRead
        }
    }
}

final class LidAwakeTestScheduler: NotchIslandCore.Scheduler {
    final class Token: NotchIslandCore.Cancellable {
        var cancelled = false
        func cancel() { cancelled = true }
    }
    var items: [(delay: TimeInterval, token: Token, action: () -> Void)] = []
    func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) -> NotchIslandCore.Cancellable {
        let token = Token()
        items.append((seconds, token, block))
        return token
    }
    var activeCount: Int { items.filter { !$0.token.cancelled }.count }
    func fire() {
        let pending = items
        items.removeAll()
        for item in pending where !item.token.cancelled { item.action() }
    }
}

@MainActor
final class LidAwakeModelTests: XCTestCase {
    private func makeModel(_ controller: LidAwakeTestController, scheduler: NotchIslandCore.Scheduler = DispatchScheduler(),
                           now: (() -> Date)? = nil) -> (IslandModel, SettingsStore) {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        addTeardownBlock { d.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: d)
        settings.hoverExpand = false
        settings.localModelEnabled = false
        let model = IslandModel(settings: settings, sensors: nil, lidAwake: controller,
                                lidAwakeNow: now ?? { controller.now }, lidAwakeScheduler: scheduler)
        return (model, settings)
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("모델 작업이 완료되지 않음", file: file, line: line)
    }

    func testEnableDisableAndDuplicateClickHaveOneOperationAndPersistExpiry() async throws {
        let controller = LidAwakeTestController()
        let timer = LidAwakeTestScheduler()
        let (model, settings) = makeModel(controller, scheduler: timer)
        XCTAssertNil(model.lidAwakeText)
        model.toggleLidAwake()
        model.toggleLidAwake()
        XCTAssertTrue(model.lidAwakeStatus.isBusy)
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(controller.calls, ["enable:60"])
        XCTAssertEqual(settings.lidAwakeExpiresAt, controller.now.addingTimeInterval(3600))
        XCTAssertEqual(model.lidAwakeText, "덮개")
        XCTAssertEqual(timer.activeCount, 1)
        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(controller.calls, ["enable:60", "disable"])
        XCTAssertNil(settings.lidAwakeExpiresAt)
        XCTAssertNil(model.lidAwakeText)
        XCTAssertEqual(timer.activeCount, 0)
    }

    func testCancelAndFailureStayOffAndShowOneLine() async throws {
        for reason in ["관리자 인증이 취소되었습니다.", "권한 거부\n다시 시도하세요."] {
            let controller = LidAwakeTestController()
            controller.failure = reason
            let (model, settings) = makeModel(controller)
            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.error != nil }
            XCTAssertFalse(model.lidAwakeStatus.state.isEnabled)
            XCTAssertNil(model.lidAwakeText)
            XCTAssertNil(settings.lidAwakeExpiresAt)
            XCTAssertFalse(model.lidAwakeHelp.contains("\n"))
            XCTAssertFalse(model.lidAwakeStatus.isBusy)
        }
    }

    func testStartReadsActualOnWithoutReservationAndReadFailureDoesNotInventState() async throws {
        let controller = LidAwakeTestController()
        controller.readResult = .success(LidAwakeState(isEnabled: true))
        let (model, _) = makeModel(controller)
        model.start()
        defer { model.stop() }
        try await waitFor { model.lidAwakeStatus.state.isEnabled }
        XCTAssertNil(model.lidAwakeStatus.state.expiresAt)
        XCTAssertTrue(model.lidAwakeHelp.contains("예약 시각 알 수 없음"))
        controller.readResult = .failure("읽기 실패")
        model.refreshLidAwakeState()
        try await waitFor { model.lidAwakeStatus.error != nil }
        XCTAssertTrue(model.lidAwakeStatus.state.isEnabled, "마지막 실제 켜짐 값은 읽기 실패로 지우지 않는다")
    }

    func testFailedChangeFromOnRechecksActualValueAndKeepsTheErrorVisible() async throws {
        let controller = LidAwakeTestController()
        let (model, settings) = makeModel(controller)
        model.toggleLidAwake()
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        controller.failure = "예약 정리에 실패했습니다."
        controller.readResult = .success(LidAwakeState())
        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && model.lidAwakeStatus.error != nil }
        XCTAssertEqual(controller.calls, ["enable:60", "disable", "read"])
        XCTAssertEqual(model.lidAwakeStatus.error, controller.failure)
        XCTAssertNil(settings.lidAwakeExpiresAt)
        XCTAssertNil(model.lidAwakeText)
    }

    func testRestoredExpiryOneShotReadsActualOffWithoutAuthorization() async throws {
        let controller = LidAwakeTestController()
        let timer = LidAwakeTestScheduler()
        var now = controller.now
        let (model, settings) = makeModel(controller, scheduler: timer, now: { now })
        settings.lidAwakeExpiresAt = now.addingTimeInterval(300)
        controller.readResult = .success(LidAwakeState(isEnabled: true))
        model.refreshLidAwakeState()
        try await waitFor { model.lidAwakeStatus.state.isEnabled }
        XCTAssertEqual(model.lidAwakeStatus.state.expiresAt, settings.lidAwakeExpiresAt)
        XCTAssertEqual(timer.activeCount, 1)
        XCTAssertEqual(timer.items.last?.delay, 301)
        now = now.addingTimeInterval(301)
        controller.readResult = .success(LidAwakeState())
        timer.fire()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled }
        XCTAssertEqual(controller.calls, ["read", "read"])
        XCTAssertNil(settings.lidAwakeExpiresAt)
        XCTAssertEqual(timer.activeCount, 0)
    }

    func testExpiredReservationDoesNotHideActualOnOrSchedulePolling() async throws {
        let controller = LidAwakeTestController()
        let timer = LidAwakeTestScheduler()
        let (model, settings) = makeModel(controller, scheduler: timer)
        settings.lidAwakeExpiresAt = controller.now.addingTimeInterval(-1)
        controller.readResult = .success(LidAwakeState(isEnabled: true))
        model.refreshLidAwakeState()
        try await waitFor { model.lidAwakeStatus.state.isEnabled }
        XCTAssertTrue(model.lidAwakeHelp.contains("자동 해제 확인 필요"))
        XCTAssertEqual(timer.activeCount, 0)
    }

    func testRepeatedReadsPublishNothingAndWakeAndOpeningReadOnce() async throws {
        let controller = LidAwakeTestController()
        let (model, _) = makeModel(controller)
        var publishes = 0
        let sub = model.$lidAwakeStatus.dropFirst().sink { _ in publishes += 1 }
        defer { sub.cancel() }
        model.refreshLidAwakeState()
        try await waitFor { controller.calls.count == 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        model.systemDidWake()
        try await waitFor { controller.calls.count == 2 }
        try await Task.sleep(nanoseconds: 30_000_000)
        model.click(.head)
        try await waitFor { controller.calls.count == 3 }
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(publishes, 0)
        XCTAssertEqual(controller.calls, ["read", "read", "read"])
        model.close()
    }

    func testChangingDurationReplacesActiveReservationWithOneOperation() async throws {
        let controller = LidAwakeTestController()
        let (model, settings) = makeModel(controller)
        model.toggleLidAwake()
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        settings.lidAwakeMinutes = 90
        settings.lidAwakeMinutes = 120
        try await waitFor { controller.calls.contains("enable:120") && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(controller.calls, ["enable:60", "enable:120"])
        XCTAssertEqual(settings.lidAwakeExpiresAt, controller.now.addingTimeInterval(7200))
        model.stop()
    }

    func testDurationChangedDuringAuthorizationUsesLatestValueWithoutDuplicatePrompt() async throws {
        let controller = LidAwakeTestController()
        let gate = DispatchSemaphore(value: 0)
        controller.firstEnableGate = gate
        defer { gate.signal() }
        let (model, settings) = makeModel(controller)
        model.toggleLidAwake()
        try await waitFor { controller.calls == ["enable:60"] }
        settings.lidAwakeMinutes = 120
        gate.signal()
        try await waitFor { controller.calls.contains("enable:120") && !model.lidAwakeStatus.isBusy }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(controller.calls, ["enable:60", "enable:120"], "자동 반영 뒤 설정 debounce가 추가 인증을 만들지 않아야 함")
        XCTAssertEqual(settings.lidAwakeExpiresAt, controller.now.addingTimeInterval(7200))
        model.stop()
    }

    func testTerminationAttemptsSilentOnceAndFailureKeepsReservation() async throws {
        for failure in [nil, "인증 없음"] as [String?] {
            let controller = LidAwakeTestController()
            controller.silentFailure = failure
            let (model, settings) = makeModel(controller)
            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            let expiry = settings.lidAwakeExpiresAt
            model.disableLidAwakeOnTermination()
            model.disableLidAwakeOnTermination()
            XCTAssertEqual(controller.calls, ["enable:60", "silent"])
            XCTAssertEqual(model.lidAwakeStatus.state.isEnabled, failure != nil)
            XCTAssertEqual(settings.lidAwakeExpiresAt, failure == nil ? nil : expiry)
        }
        let controller = LidAwakeTestController()
        let (off, _) = makeModel(controller)
        off.disableLidAwakeOnTermination()
        XCTAssertTrue(controller.calls.isEmpty)
    }
}
