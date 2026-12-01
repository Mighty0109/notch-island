import XCTest
import Combine
@testable import NotchIsland
import NotchIslandCore

/// 모든 앱 테스트는 이 가짜만 주입한다. 시스템 실행부는 가져오지 않는다.
final class LidAwakeTestController: LidAwakeControlling {
    private let lock = NSLock()
    private var storedRead: LidAwakeResult = .success(LidAwakeState())
    private var storedCalls: [String] = []
    var failure: String?
    var firstEnableGate: DispatchSemaphore?
    var readResult: LidAwakeResult {
        get { lock.withLock { storedRead } }
        set { lock.withLock { storedRead = newValue } }
    }
    var calls: [String] { lock.withLock { storedCalls } }
    func readState() -> LidAwakeResult {
        lock.withLock { storedCalls.append("read"); return storedRead }
    }
    func enable() -> LidAwakeResult {
        let first = lock.withLock {
            storedCalls.append("enable")
            return storedCalls.filter { $0 == "enable" }.count == 1
        }
        if first { _ = firstEnableGate?.wait(timeout: .now() + 2) }
        return lock.withLock {
            if let failure { return .failure(failure) }
            let state = LidAwakeState(isEnabled: true)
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

}

@MainActor
final class LidAwakeModelTests: XCTestCase {
    private func makeModel(_ controller: LidAwakeTestController) -> (IslandModel, SettingsStore) {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        addTeardownBlock { d.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: d)
        settings.hoverExpand = false
        settings.localModelEnabled = false
        let model = IslandModel(settings: settings, sensors: nil, lidAwake: controller)
        return (model, settings)
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("모델 작업이 완료되지 않음", file: file, line: line)
    }

    func testEnableDisableAndDuplicateClickHaveOneOperation() async throws {
        let controller = LidAwakeTestController()
        let (model, _) = makeModel(controller)
        XCTAssertNil(model.lidAwakeText)
        model.toggleLidAwake()
        model.toggleLidAwake()
        XCTAssertTrue(model.lidAwakeStatus.isBusy)
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(controller.calls, ["enable"])
        XCTAssertEqual(model.lidAwakeText, "덮개")
        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(controller.calls, ["enable", "disable"])
        XCTAssertNil(model.lidAwakeText)
    }

    func testCancelAndFailureStayOffAndShowOneLine() async throws {
        for reason in ["관리자 인증이 취소되었습니다.", "권한 거부\n다시 시도하세요."] {
            let controller = LidAwakeTestController()
            controller.failure = reason
            let (model, _) = makeModel(controller)
            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.error != nil }
            XCTAssertFalse(model.lidAwakeStatus.state.isEnabled)
            XCTAssertNil(model.lidAwakeText)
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
        controller.readResult = .failure("읽기 실패")
        model.refreshLidAwakeState()
        try await waitFor { model.lidAwakeStatus.error != nil }
        XCTAssertTrue(model.lidAwakeStatus.state.isEnabled, "마지막 실제 켜짐 값은 읽기 실패로 지우지 않는다")
    }

    func testFailedChangeFromOnRechecksActualValueAndKeepsTheErrorVisible() async throws {
        let controller = LidAwakeTestController()
        let (model, _) = makeModel(controller)
        model.toggleLidAwake()
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        controller.failure = "권한 실패"
        controller.readResult = .success(LidAwakeState())
        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && model.lidAwakeStatus.error != nil }
        XCTAssertEqual(controller.calls, ["enable", "disable", "read"])
        XCTAssertEqual(model.lidAwakeStatus.error, controller.failure)
        XCTAssertNil(model.lidAwakeText)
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




    func testHelpTextHasNoMinutesOrAutomaticRelease() async throws {
        let controller = LidAwakeTestController()
        let (model, _) = makeModel(controller)
        XCTAssertEqual(model.lidAwakeHelp, "덮개 닫아도 안 자기")
        model.toggleLidAwake()
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertEqual(model.lidAwakeHelp, "덮개 닫아도 안 자기 켜짐 · 직접 끌 때까지 유지")
    }

    func testTerminationWhileOnDisablesOnceThroughPasswordPathAndFinishes() async throws {
        let controller = LidAwakeTestController()
        controller.readResult = .success(LidAwakeState(isEnabled: true))
        let (model, _) = makeModel(controller)
        var replies = 0
        model.disableLidAwakeForTermination { replies += 1 }
        model.disableLidAwakeForTermination { replies += 1 }
        try await waitFor { replies == 2 }
        XCTAssertEqual(controller.calls, ["read", "disable"])
        XCTAssertFalse(model.lidAwakeStatus.state.isEnabled)
        model.disableLidAwakeForTermination { replies += 1 }
        XCTAssertEqual(replies, 3)
        XCTAssertEqual(controller.calls, ["read", "disable"])
    }

    func testTerminationCancelledStillFinishesAndLeavesItOn() async throws {
        for reason in ["취소", "실패", "시간 초과"] {
            let controller = LidAwakeTestController()
            controller.readResult = .success(LidAwakeState(isEnabled: true))
            controller.failure = reason
            let (model, _) = makeModel(controller)
            var replies = 0
            model.disableLidAwakeForTermination { replies += 1 }
            try await waitFor { replies == 1 }
            XCTAssertEqual(controller.calls, ["read", "disable"])
            XCTAssertTrue(model.lidAwakeStatus.state.isEnabled)
            XCTAssertEqual(model.lidAwakeStatus.error, reason)
        }
    }

    func testTerminationWhileOffNeverPromptsAndFinishes() async throws {
        let controller = LidAwakeTestController()
        let (model, _) = makeModel(controller)
        var replies = 0
        model.disableLidAwakeForTermination { replies += 1 }
        try await waitFor { replies == 1 }
        XCTAssertEqual(controller.calls, ["read"])
        XCTAssertFalse(model.lidAwakeStatus.state.isEnabled)
    }

    func testTerminationReadFailureUsesLastStateAndAlwaysReplies() async throws {
        for wasOn in [false, true] {
            let controller = LidAwakeTestController()
            let (model, _) = makeModel(controller)
            if wasOn {
                model.toggleLidAwake()
                try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            }
            controller.readResult = .failure("읽기 실패")
            var replies = 0
            model.disableLidAwakeForTermination { replies += 1 }
            try await waitFor { replies == 1 }
            XCTAssertEqual(controller.calls, wasOn ? ["enable", "read", "disable"] : ["read"])
        }
    }

    func testTerminationWithoutControllerRepliesImmediately() {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        addTeardownBlock { d.removePersistentDomain(forName: suite) }
        let model = IslandModel(settings: SettingsStore(defaults: d), sensors: nil)
        var replies = 0
        model.disableLidAwakeForTermination { replies += 1 }
        XCTAssertEqual(replies, 1)
    }

    func testTerminationWaitsForInFlightEnable() async throws {
        let controller = LidAwakeTestController()
        let gate = DispatchSemaphore(value: 0)
        controller.firstEnableGate = gate
        defer { gate.signal() }
        let (model, _) = makeModel(controller)
        model.toggleLidAwake()
        try await waitFor { controller.calls == ["enable"] }
        var replies = 0
        model.disableLidAwakeForTermination { replies += 1 }
        gate.signal()
        try await waitFor { replies == 1 }
        XCTAssertEqual(controller.calls, ["enable", "read", "disable"])
        XCTAssertFalse(model.lidAwakeStatus.state.isEnabled)
    }

}
