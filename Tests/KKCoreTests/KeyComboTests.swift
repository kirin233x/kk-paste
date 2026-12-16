import XCTest
@testable import KKCore

final class KeyComboTests: XCTestCase {
    func testDisplayStrings() {
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.f1).displayString, "F1")
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.f1, modifiers: .shift).displayString, "⇧F1")
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.digit1, modifiers: [.command, .shift, .option]).displayString, "⌥⇧⌘1")
        XCTAssertEqual(KeyCombo(keyCode: 0, modifiers: [.option, .control]).displayString, "⌃⌥A")
        XCTAssertEqual(KeyCombo(keyCode: 90).displayString, "F20")
        XCTAssertEqual(KeyCombo(keyCode: 200).displayString, "Key200")
    }

    func testValidity() {
        XCTAssertTrue(KeyCombo(keyCode: KeyCodes.f5).isValidGlobalHotkey)
        XCTAssertFalse(KeyCombo(keyCode: 0).isValidGlobalHotkey)
        XCTAssertTrue(KeyCombo(keyCode: 0, modifiers: .command).isValidGlobalHotkey)
    }

    func testCodableRoundTrip() throws {
        let combo = KeyCombo(keyCode: KeyCodes.digit2, modifiers: [.option, .command])
        let data = try JSONEncoder().encode(combo)
        XCTAssertEqual(try JSONDecoder().decode(KeyCombo.self, from: data), combo)
    }

    func testDefaultBindingsMatchSpec() {
        XCTAssertEqual(AppAction.captureScreen.defaultCombo?.displayString, "F1")
        XCTAssertEqual(AppAction.captureLastRegion.defaultCombo?.displayString, "⇧F1")
        XCTAssertEqual(AppAction.captureAndOCR.defaultCombo?.displayString, "⌥F1")
        XCTAssertEqual(AppAction.recordToggle.defaultCombo?.displayString, "F2")
        XCTAssertEqual(AppAction.recordPauseResume.defaultCombo?.displayString, "⇧F2")
        XCTAssertEqual(AppAction.pinClipboard.defaultCombo?.displayString, "F3")
        XCTAssertEqual(AppAction.togglePinsVisibility.defaultCombo?.displayString, "⇧F3")
        XCTAssertEqual(AppAction.colorPicker.defaultCombo?.displayString, "F4")
        XCTAssertEqual(AppAction.disablePinPassthrough.defaultCombo?.displayString, "⇧F4")
        XCTAssertEqual(AppAction.copyHistory3.defaultCombo?.displayString, "⌥⌘3")
        XCTAssertEqual(AppAction.pinHistory2.defaultCombo?.displayString, "⌥⇧⌘2")
    }

    func testAtLeastThirtyBindableActions() {
        XCTAssertGreaterThanOrEqual(AppAction.allCases.count, 30)
    }
}
