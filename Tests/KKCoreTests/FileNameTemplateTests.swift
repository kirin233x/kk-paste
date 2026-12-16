import XCTest
@testable import KKCore

final class FileNameTemplateTests: XCTestCase {
    // 2024-03-05 07:08:09.123 UTC
    let date = Date(timeIntervalSince1970: 1_709_622_489.123)
    let utc = TimeZone(identifier: "UTC")!

    func ctx(app: String = "Safari", counter: Int = 7, w: Int = 1920, h: Int = 1080) -> FileNameTemplate.Context {
        .init(date: date, appName: app, counter: counter, width: w, height: h, timeZone: utc)
    }

    func testDateVariables() {
        XCTAssertEqual(FileNameTemplate("{yyyy}{MM}{dd}{HH}{mm}{ss}").render(ctx()), "20240305070809")
        XCTAssertEqual(FileNameTemplate("{yy}-{SSS}").render(ctx()), "24-123")
    }

    func testDefaultPattern() {
        XCTAssertEqual(FileNameTemplate().render(ctx()), "kkpaste_20240305_070809")
    }

    func testAppSizeCounter() {
        XCTAssertEqual(FileNameTemplate("{app}_{w}x{h}_{counter}").render(ctx()), "Safari_1920x1080_7")
        XCTAssertEqual(FileNameTemplate("shot{counter:4}").render(ctx(counter: 42)), "shot0042")
        XCTAssertEqual(FileNameTemplate("{app}").render(ctx(app: "")), "Unknown")
    }

    func testUnknownTokensKeptAndUnclosedBrace() {
        XCTAssertEqual(FileNameTemplate("{foo}_{yyyy").render(ctx()), "{foo}_{yyyy")
    }

    func testSanitize() {
        XCTAssertEqual(FileNameTemplate("{app}").render(ctx(app: "A/B:C")), "A-B-C")
        XCTAssertEqual(FileNameTemplate("..hidden").render(ctx()), "hidden")
        XCTAssertEqual(FileNameTemplate("").render(ctx()), "kkpaste")
    }

    func testUsesCounter() {
        XCTAssertTrue(FileNameTemplate("a{counter:3}").usesCounter)
        XCTAssertFalse(FileNameTemplate("a{yyyy}").usesCounter)
    }

    func testUniqueURL() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        var existing: Set<String> = ["/tmp/x/a.png", "/tmp/x/a 2.png"]
        let url = FileNameTemplate("a").uniqueURL(in: dir, ext: "png", context: ctx()) { existing.contains($0.path) }
        XCTAssertEqual(url.lastPathComponent, "a 3.png")
        existing.removeAll()
        XCTAssertEqual(FileNameTemplate("a").uniqueURL(in: dir, ext: "png", context: ctx()) { existing.contains($0.path) }.lastPathComponent, "a.png")
    }
}

final class CustomCommandTests: XCTestCase {
    func testShellQuoting() {
        let c = CustomCommand(name: "预览", command: "open -a Preview {file}")
        XCTAssertEqual(c.shellCommand(file: "/tmp/a b.png"), "open -a Preview '/tmp/a b.png'")
        XCTAssertEqual(c.shellCommand(file: "/tmp/it's.png"), "open -a Preview '/tmp/it'\\''s.png'")
        let noPlaceholder = CustomCommand(name: "x", command: "echo")
        XCTAssertEqual(noPlaceholder.shellCommand(file: "/a"), "echo '/a'")
    }
}
