import XCTest
@testable import NotchIslandCore

final class LidAwakeSettingsTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testDefaultAndExistingSettingsRemainCompatible() {
        let d = defaults()
        d.set(SettingsStore.currentVersion, forKey: "settingsVersion")
        d.set(false, forKey: "hoverExpand")
        d.set(false, forKey: "localModelEnabled")
        let settings = SettingsStore(defaults: d)
        XCTAssertEqual(settings.lidAwakeMinutes, 60)
        XCTAssertNil(settings.lidAwakeExpiresAt)
        XCTAssertFalse(settings.hoverExpand)
        XCTAssertFalse(settings.localModelEnabled)
    }

    func testClampSaveAndRestoreMinutes() {
        let d = defaults()
        let settings = SettingsStore(defaults: d)
        for (input, expected) in [(-10, 5), (0, 5), (5, 5), (125, 125), (480, 480), (999, 480)] {
            settings.lidAwakeMinutes = input
            XCTAssertEqual(settings.lidAwakeMinutes, expected)
            XCTAssertEqual(SettingsStore(defaults: d).lidAwakeMinutes, expected)
        }
        d.set(-100, forKey: "lidAwakeMinutes")
        XCTAssertEqual(SettingsStore(defaults: d).lidAwakeMinutes, 5)
        d.set("broken", forKey: "lidAwakeMinutes")
        XCTAssertEqual(SettingsStore(defaults: d).lidAwakeMinutes, 60)
    }

    func testExpirySaveRestoreAndClear() {
        let d = defaults()
        let settings = SettingsStore(defaults: d)
        let expiry = Date(timeIntervalSince1970: 123_456)
        settings.lidAwakeExpiresAt = expiry
        XCTAssertEqual(SettingsStore(defaults: d).lidAwakeExpiresAt, expiry)
        settings.lidAwakeExpiresAt = nil
        XCTAssertNil(SettingsStore(defaults: d).lidAwakeExpiresAt)
        XCTAssertNil(d.object(forKey: "lidAwakeExpiresAt"))
    }
}
