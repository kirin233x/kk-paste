import XCTest
@testable import KKCore

final class SettingsStoreTests: XCTestCase {
    private var dir: URL!
    private var fileURL: URL { dir.appendingPathComponent("settings.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("kkpaste-tests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testMissingFileReturnsDefaults() {
        let result = SettingsStore(fileURL: fileURL).load()
        XCTAssertEqual(result.settings, AppSettings())
        XCTAssertNil(result.error)
    }

    func testRoundTripCreatesDirectory() throws {
        let store = SettingsStore(fileURL: fileURL)
        var s = AppSettings()
        s.theme = .dark
        s.hasCompletedOnboarding = true
        s.hotkeys.set(KeyCombo(keyCode: 0, modifiers: [.command, .option]), for: .openSettings)
        s.hotkeys.set(nil, for: .captureScreen)
        try store.save(s)
        let loaded = store.load()
        XCTAssertNil(loaded.error)
        XCTAssertEqual(loaded.settings, s)
        XCTAssertNil(loaded.settings.hotkeys.combo(for: .captureScreen), "清除的绑定必须保持清除")
        XCTAssertEqual(loaded.settings.hotkeys.combo(for: .openSettings)?.displayString, "⌥⌘A")
    }

    func testMissingKeysFallBackToDefaults() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"theme":"light"}"#.utf8).write(to: fileURL)
        let loaded = SettingsStore(fileURL: fileURL).load()
        XCTAssertNil(loaded.error)
        XCTAssertEqual(loaded.settings.theme, .light)
        XCTAssertFalse(loaded.settings.hasCompletedOnboarding)
        XCTAssertEqual(loaded.settings.hotkeys, HotkeySettings())
    }

    func testUnknownValuesAreIgnored() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = #"{"theme":"sepia","futureKey":42,"hotkeys":{"overrides":{"removedAction":{"combo":{"keyCode":0,"modifiers":8}}}}}"#
        try Data(json.utf8).write(to: fileURL)
        let loaded = SettingsStore(fileURL: fileURL).load()
        XCTAssertNil(loaded.error)
        XCTAssertEqual(loaded.settings.theme, .system)
        XCTAssertEqual(loaded.settings.hotkeys.resolved(), HotkeySettings().resolved())
    }

    func testCorruptFileIsBackedUpAndDefaultsReturned() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fileURL)
        let loaded = SettingsStore(fileURL: fileURL).load()
        XCTAssertNotNil(loaded.error)
        XCTAssertEqual(loaded.settings, AppSettings())
        let backup = try XCTUnwrap(loaded.backupURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testSettingDefaultValueRemovesOverride() {
        var hk = HotkeySettings()
        hk.set(KeyCombo(keyCode: KeyCodes.f5), for: .captureScreen)
        XCTAssertTrue(hk.isCustomized(.captureScreen))
        hk.set(KeyCombo(keyCode: KeyCodes.f1), for: .captureScreen)
        XCTAssertFalse(hk.isCustomized(.captureScreen))
    }
}
