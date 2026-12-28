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
        let small = app.windows.firstMatch.frame
        tripleClick(app)
        sleep(3)
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, small.width, "三击进全屏")
        XCTAssertNotEqual(try isDark(app), dark, "三击不动明暗")
        try shoot(app, "4-fullscreen")
        tripleClick(app)
        sleep(3)
        XCTAssertEqual(app.windows.firstMatch.frame.width, small.width, "再三击退出全屏")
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

    #if os(macOS)
    /// XCTest 只有单击与双击，三击自己发。
    @MainActor
    private func tripleClick(_ app: XCUIApplication) {
        let frame = app.windows.firstMatch.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        for n in 1...3 {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                event?.post(tap: .cghidEventTap)
                usleep(40_000)
            }
        }
    }
    #endif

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
