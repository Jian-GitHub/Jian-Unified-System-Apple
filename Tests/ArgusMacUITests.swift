import XCTest

/// 在 Mac 上对着替身（tools/mock.py）走一遍每一页，边走边截图。
final class ArgusMacUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    @MainActor
    private func launch(key: String? = "demo") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let lang = env["SHOT_LANG"] ?? "en"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang, "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment = ["ARGUS_URL": "http://127.0.0.1:21790", "ARGUS_LOOK": env["SHOT_LOOK"] ?? "Light", "ARGUS_CHIP": "soft"]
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
        // 分段选择在 Mac 上是一组单选
        let ways = window.radioGroups.firstMatch.radioButtons
        hit(ways.element(boundBy: 1))
        shoot("6-orbit", window)
        hit(ways.element(boundBy: 2))
        sleep(3)
        shoot("7-globe", window)
        let middle = window.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        shoot("7-globe-turned", window)
        window.typeKey("4", modifierFlags: .command)
        shoot("8-incidents", window)
        let rows = window.outlines.firstMatch.cells
        for (i, name) in [(5, "9-rules"), (6, "9-channels"), (7, "9-account")] {
            hit(rows.element(boundBy: i))
            shoot(name, window)
        }
        window.typeKey("1", modifierFlags: .command)
        window.coordinate(withNormalizedOffset: .init(dx: 0.999, dy: 0.999)).press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.4)))
        shoot("a-small", window)
        window.typeKey(",", modifierFlags: .command)
        shoot("b-settings", XCUIScreen.main)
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
        // 刚登录完问一句要不要开启，默认的那个键就是“开启”
        XCTAssert(window.sheets.firstMatch.waitForExistence(timeout: 20))
        shoot("0-offer", window)
        window.typeKey(.return, modifierFlags: [])
        XCTAssert(card(app, "Tokyo Edge").waitForExistence(timeout: 20))
        sleep(2)
        // 账户页与登录页都能用它继续
        hit(window.outlines.firstMatch.cells.element(boundBy: 7))
        shoot("0-account-gate", window)
        hit(window.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", how, how)).firstMatch)
        sleep(3)
        shoot("0-account", window)
        app.terminate()
        let again = launch(key: "stale"), fresh = again.windows.firstMatch
        let use = fresh.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", how, how)).firstMatch
        XCTAssert(use.waitForExistence(timeout: 20))
        shoot("0-welcome-passkey", fresh)
        hit(use)
        XCTAssert(card(again, "Tokyo Edge").waitForExistence(timeout: 20))
    }

    /// 测试的机器没有指纹，按钮上写的是设备密码。
    private var how: String { ["zh-Hans": "设备密码", "ja": "デバイスのパスワード", "ko": "기기 암호"][env["SHOT_LANG"] ?? "en"] ?? "device password" }
}
