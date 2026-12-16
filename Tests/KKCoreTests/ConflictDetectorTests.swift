import XCTest
@testable import KKCore

final class ConflictDetectorTests: XCTestCase {
    func testDefaultBindingsHaveNoConflicts() {
        XCTAssertTrue(ConflictDetector.duplicates(in: HotkeySettings().resolved()).isEmpty)
    }

    func testDetectsDuplicates() {
        var hk = HotkeySettings()
        hk.set(KeyCombo(keyCode: KeyCodes.f1), for: .openSettings)
        let dups = ConflictDetector.duplicates(in: hk.resolved())
        XCTAssertEqual(dups[KeyCombo(keyCode: KeyCodes.f1)], [.captureScreen, .openSettings])
    }

    func testModifierOrderDoesNotMatter() {
        let a = KeyCombo(keyCode: 0, modifiers: [.command, .shift])
        let b = KeyCombo(keyCode: 0, modifiers: [.shift, .command])
        let bindings: [AppAction: KeyCombo] = [.openSettings: a, .showOnboarding: b]
        XCTAssertEqual(ConflictDetector.actions(using: a, in: bindings, excluding: .openSettings), [.showOnboarding])
    }

    func testDifferentModifiersAreNotConflicts() {
        let bindings = HotkeySettings().resolved()
        let hits = ConflictDetector.actions(using: KeyCombo(keyCode: KeyCodes.f1, modifiers: .command), in: bindings)
        XCTAssertTrue(hits.isEmpty)
    }

    func testExcludingSelf() {
        let bindings = HotkeySettings().resolved()
        XCTAssertTrue(ConflictDetector.actions(using: KeyCombo(keyCode: KeyCodes.f1), in: bindings,
                                               excluding: .captureScreen).isEmpty)
    }

    func testSystemReservation() {
        XCTAssertNotNil(ConflictDetector.systemReservation(for: KeyCombo(keyCode: KeyCodes.space, modifiers: .command)))
        XCTAssertNil(ConflictDetector.systemReservation(for: KeyCombo(keyCode: KeyCodes.f1)))
    }
}
