import XCTest
@testable import NotchIslandCore

final class LidAwakeSettingsTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testLegacyMinuteAndExpiryKeysAreClearedWithoutVersionMigration() {
        let d = defaults()
        d.set(SettingsStore.currentVersion, forKey: "settingsVersion")
        d.set(false, forKey: "hoverExpand")
        d.set(false, forKey: "localModelEnabled")
        d.set(120, forKey: "lidAwakeMinutes")
        d.set(Date(), forKey: "lidAwakeExpiresAt")
        let settings = SettingsStore(defaults: d)
        XCTAssertEqual(SettingsStore.currentVersion, 3)
        XCTAssertEqual(d.integer(forKey: "settingsVersion"), 3)
        XCTAssertFalse(settings.hoverExpand)
        XCTAssertFalse(settings.localModelEnabled)
        XCTAssertNil(d.object(forKey: "lidAwakeMinutes"))
        XCTAssertNil(d.object(forKey: "lidAwakeExpiresAt"))
    }
}
