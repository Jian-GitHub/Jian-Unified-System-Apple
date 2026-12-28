import XCTest

/// 在 Mac 上对着替身（tools/mock.py）走一遍每一页，边走边截图。
final class ArgusMacUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    @MainActor
    private func launch(key: String? = "demo") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let lang = env["SHOT_LANG"] ?? "en"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang, "-ApplePersistenceIgnoreState", "YES", "-AppleInterfaceStyle", env["SHOT_LOOK"] ?? "Light"]
        app.launchEnvironment = ["ARGUS_URL": "http://127.0.0.1:21790"]
        app.launchEnvironment["ARGUS_KEY"] = key
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ name: String, _ what: XCUIScreenshotProviding) throws {
        Thread.sleep(forTimeInterval: 1.2)
        guard let dir = env["SHOTS"] else { return }
        try what.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOT_NAME"] ?? "shot")-\(name).png"))
    }

    @MainActor
    private func card(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.windows.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    func testEveryPage() throws {
        let app = launch(), window = app.windows.firstMatch
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 30))
        try shoot("1-servers", window)
        app.typeKey("n", modifierFlags: .command)
        try shoot("1-servers-add", window)
        app.typeKey(.escape, modifierFlags: [])
        card(app, "Tokyo Edge").click()
        try shoot("2-server", window)
        app.typeKey("[", modifierFlags: .command)
        app.typeKey("2", modifierFlags: .command)
        try shoot("3-services", window)
        card(app, "%").click()
        try shoot("4-service", window)
        app.typeKey("3", modifierFlags: .command)
        try shoot("5-traffic", window)
        // 分段选择在 Mac 上是一组单选
        let ways = window.radioGroups.firstMatch.radioButtons
        ways.element(boundBy: 1).click()
        try shoot("6-orbit", window)
        ways.element(boundBy: 2).click()
        sleep(3)
        try shoot("7-globe", window)
        let middle = window.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        try shoot("7-globe-turned", window)
        app.typeKey("4", modifierFlags: .command)
        try shoot("8-incidents", window)
        let rows = window.outlines.firstMatch.cells
        for (i, name) in [(5, "9-rules"), (6, "9-channels"), (7, "9-account")] {
            rows.element(boundBy: i).click()
            try shoot(name, window)
        }
        app.typeKey("1", modifierFlags: .command)
        window.coordinate(withNormalizedOffset: .init(dx: 0.999, dy: 0.999)).press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.4)))
        try shoot("a-small", window)
        app.typeKey(",", modifierFlags: .command)
        try shoot("b-settings", app.windows.element(boundBy: 0))
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("w", modifierFlags: .command)
        // 窗口都关了，菜单栏里还在
        let eye = app.menuBars.statusItems.firstMatch
        XCTAssert(eye.waitForExistence(timeout: 5))
        eye.click()
        try shoot("c-menubar", XCUIScreen.main)
    }

    @MainActor
    func testSigningIn() throws {
        let app = launch(key: "stale"), secret = app.secureTextFields.firstMatch
        XCTAssert(secret.waitForExistence(timeout: 20))
        let email = app.textFields.firstMatch
        email.click()
        email.typeKey("a", modifierFlags: .command)
        email.typeText("demo@example.com")
        secret.click()
        secret.typeText("wrong\n")
        sleep(1)
        try shoot("0-welcome", app.windows.firstMatch)
        secret.click()
        secret.typeKey("a", modifierFlags: .command)
        secret.typeText("Correct-Horse-9\n")
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 20))
    }
}
