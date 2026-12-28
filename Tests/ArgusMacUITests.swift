import XCTest

/// 在 Mac 上对着替身（tools/mock.py）走一遍每一页，边走边截图。
final class ArgusMacUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    @MainActor
    private func launch(key: String? = "demo") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let lang = env["SHOT_LANG"] ?? "en"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang, "-ApplePersistenceIgnoreState", "YES", "-NSAutoFillHeuristicControllerEnabled", "NO"]
        // 光标进了密码框，系统会弹出自动填充的小条；测试把它当成拦路的弹窗，去别处找权限询问，一找就是几分钟
        addUIInterruptionMonitor(withDescription: "自动填充") { _ in true }
        app.launchEnvironment = ["ARGUS_URL": "http://127.0.0.1:21790", "ARGUS_LOOK": env["SHOT_LOOK"] ?? "Light"]
        app.launchEnvironment["ARGUS_KEY"] = key
        app.launch()
        return app
    }

    /// 测试进程在沙盒里，写不了外面的文件，所以附在测试结果里，再由工作流取出来。
    @MainActor
    private func shoot(_ name: String, _ what: XCUIScreenshotProviding) {
        Thread.sleep(forTimeInterval: 1.2)
        let x = XCTAttachment(screenshot: what.screenshot(), quality: .original)
        (x.name, x.lifetime) = ("\(env["SHOT_LANG"] ?? "en")-\(name)", .keepAlways)
        add(x)
    }

    /// 按坐标点，键也敲给窗口而不是整个应用：GitHub 的机器上，一数到苹果菜单里的“最近使用的项目”就卡住。
    @MainActor
    private func hit(_ x: XCUIElement) {
        XCTAssert(x.waitForExistence(timeout: 10))
        x.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
    }

    @MainActor
    private func card(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.windows.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    func testEveryPage() throws {
        let app = launch(), window = app.windows.firstMatch
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 30))
        shoot("1-servers", window)
        window.typeKey("n", modifierFlags: .command)
        shoot("1-servers-add", window)
        hit(window.buttons["add.way.1"])
        shoot("1-servers-add-ssh", window)
        window.typeKey(.escape, modifierFlags: [])
        hit(card(app, "Tokyo Edge"))
        shoot("2-server", window)
        window.typeKey("[", modifierFlags: .command)
        window.typeKey("2", modifierFlags: .command)
        shoot("3-services", window)
        hit(card(app, "%"))
        shoot("4-service", window)
        window.typeKey("3", modifierFlags: .command)
        shoot("5-traffic", window)
        hit(window.buttons["server.view.1"])
        shoot("6-orbit", window)
        hit(window.buttons["server.view.2"])
        sleep(3)
        shoot("7-globe", window)
        let middle = window.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        shoot("7-globe-turned", window)
        window.typeKey("4", modifierFlags: .command)
        shoot("8-incidents", window)
        let rows = window.outlines.firstMatch.cells
        for (i, name) in [(5, "9-rules"), (6, "9-channels"), (7, "9-tokens")] {
            hit(rows.element(boundBy: i))
            shoot(name, window)
            guard i < 7 else { continue }
            hit(window.buttons["add"])
            shoot("\(name)-add", window)
            window.typeKey(.escape, modifierFlags: [])
        }
        window.typeKey("1", modifierFlags: .command)
        window.coordinate(withNormalizedOffset: .init(dx: 0.999, dy: 0.999)).press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.4)))
        shoot("a-small", window)
        window.typeKey(",", modifierFlags: .command)
        shoot("b-settings", XCUIScreen.main)
    }

    /// 令牌：生成时才在原处确认一次密码，令牌只显示一次；之后删除不再问。
    @MainActor
    func testTokens() throws {
        let app = launch(), window = app.windows.firstMatch
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 30))
        hit(window.outlines.firstMatch.cells.element(boundBy: 7))
        hit(window.buttons["add"])
        hit(window.sheets.textFields.firstMatch)
        window.typeText("osaka")
        shoot("d-token-new", window)
        hit(window.sheets.buttons["save"])
        let secret = window.sheets.secureTextFields.firstMatch
        XCTAssert(secret.waitForExistence(timeout: 5))
        shoot("d-token-proof", window)
        let email = window.sheets.textFields.element(boundBy: 1)
        if email.exists {
            hit(email)
            window.typeKey("a", modifierFlags: .command)
            window.typeText("demo@example.com\t")
        }
        // 光标已经在密码框里，不必去点
        window.typeText("wrong\n")
        shoot("d-token-wrong", window)
        window.typeKey("a", modifierFlags: .command)
        window.typeText("Correct-Horse-9\n")
        XCTAssert(secret.waitForNonExistence(timeout: 10))
        shoot("d-token-made", window)
        window.typeKey(.escape, modifierFlags: [])
        let drops = window.buttons.matching(identifier: "drop")
        XCTAssert(drops.firstMatch.waitForExistence(timeout: 10))
        shoot("d-tokens", window)
        let before = drops.count
        hit(drops.firstMatch)
        shoot("d-token-drop", window)
        hit(window.sheets.buttons["save"])
        XCTAssert(secret.waitForNonExistence(timeout: 1))
        sleep(2)
        XCTAssertEqual(drops.count, before - 1)
    }

    /// 窗口关了，菜单栏里还在。
    @MainActor
    func testMenuBar() throws {
        let app = launch()
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 30))
        app.windows.firstMatch.typeKey("w", modifierFlags: .command)
        let eye = app.statusItems.firstMatch
        XCTAssert(eye.waitForExistence(timeout: 5))
        hit(eye)
        shoot("c-menubar", XCUIScreen.main)
    }

    @MainActor
    func testSigningIn() throws {
        let app = launch(key: "stale"), window = app.windows.firstMatch, secret = app.secureTextFields.firstMatch
        XCTAssert(secret.waitForExistence(timeout: 20))
        shoot("0-welcome", window)
        let email = app.textFields.firstMatch
        hit(email)
        window.typeKey("a", modifierFlags: .command)
        window.typeText("demo@example.com\tCorrect-Horse-9\n")
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 20))
    }
}
