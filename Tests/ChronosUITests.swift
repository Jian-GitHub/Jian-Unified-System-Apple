import ImageIO
import XCTest

/// 双击换明暗、长按换历法、重开还记得；边走边截图，落在 SHOTS 指的目录。
final class ChronosUITests: XCTestCase {
    @MainActor
    func testGestures() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let clock = app.descendants(matching: .any)["clock"].firstMatch
        let date = app.staticTexts["date"].firstMatch
        XCTAssert(clock.waitForExistence(timeout: 30))
        try shoot(app, "1-start")

        let before = clock.label
        sleep(2)
        XCTAssertNotEqual(clock.label, before, "钟在走")

        let dark = try isDark(app)
        let jus = isJus(date)
        doubleTap(app)
        sleep(2)
        XCTAssertNotEqual(try isDark(app), dark, "双击换了明暗")
        XCTAssertEqual(isJus(date), jus, "双击不动历法")
        try shoot(app, "2-double")

        hold(app)
        sleep(1)
        XCTAssertNotEqual(isJus(date), jus, "长按换了历法")
        XCTAssertNotEqual(try isDark(app), dark, "长按不动明暗")
        #if os(iOS)
        XCTAssertEqual(app.menuItems.count, 0, "长按没有弹出选择菜单")
        #endif
        try shoot(app, "3-hold")

        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        try shoot(app, "4-landscape")
        XCUIDevice.shared.orientation = .portrait
        #else
        app.typeKey("f", modifierFlags: [.control, .command])
        sleep(3)
        try shoot(app, "4-fullscreen")
        app.typeKey("f", modifierFlags: [.control, .command])
        sleep(3)
        #endif

        app.terminate()
        app.launch()
        XCTAssert(clock.waitForExistence(timeout: 30))
        sleep(1)
        XCTAssertNotEqual(isJus(date), jus, "重开还记得历法")
        XCTAssertNotEqual(try isDark(app), dark, "重开还记得明暗")
    }

    /// 公历是四位数的年，JUS 历还只有两位。
    @MainActor
    private func isJus(_ date: XCUIElement) -> Bool {
        let text = date.label.isEmpty ? date.value as? String ?? "" : date.label
        return text.prefix { $0 != "-" }.count < 4
    }

    @MainActor
    private func doubleTap(_ app: XCUIApplication) {
        #if os(iOS)
        app.windows.firstMatch.doubleTap()
        #else
        app.windows.firstMatch.doubleClick()
        #endif
    }

    @MainActor
    private func hold(_ app: XCUIApplication) {
        #if os(iOS)
        app.windows.firstMatch.press(forDuration: 1)
        #else
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.click(forDuration: 1, thenDragTo: middle)
        #endif
    }

    /// 看左下方一点的底色。
    @MainActor
    private func isDark(_ app: XCUIApplication) throws -> Bool {
        let png = app.windows.firstMatch.screenshot().pngRepresentation
        let image = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let spot = try XCTUnwrap(image.cropping(to: CGRect(x: image.width / 10, y: image.height * 9 / 10, width: 1, height: 1)))
        var pixel: UInt8 = 0
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        try XCTUnwrap(context).draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel < 128
    }

    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        #if os(iOS)
        let file = "\(dir)/ios-\(name).png"
        #else
        let file = "\(dir)/mac-\(name).png"
        #endif
        try app.windows.firstMatch.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file))
    }
}
