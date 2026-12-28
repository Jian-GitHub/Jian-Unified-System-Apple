import XCTest

/// 对着替身（tools/mock.py）走一遍每一页，边走边截图。语言由环境变量给，深浅色由模拟器定，截图落在 SHOTS 指的目录。
final class ArgusUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    @MainActor
    private func launch(key: String? = "demo") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let lang = env["SHOT_LANG"] ?? "en"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang]
        app.launchEnvironment = ["ARGUS_URL": "http://127.0.0.1:21790"]
        app.launchEnvironment["ARGUS_KEY"] = key
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ name: String) throws {
        Thread.sleep(forTimeInterval: 1.2)
        guard let dir = env["SHOTS"] else { return }
        let file = "\(dir)/\(env["SHOT_NAME"] ?? "shot")-\(name).png"
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file))
    }

    /// 走通知点开的那条路：标签栏在折叠屏上会跑到侧面，网址不会。
    @MainActor
    private func go(_ page: String) {
        XCUIDevice.shared.system.open(URL(string: "argus://\(page)")!)
    }

    @MainActor
    func testEveryPage() throws {
        let app = launch()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch
        XCTAssert(first.waitForExistence(timeout: 30))
        try shoot("1-servers")
        first.tap()
        try shoot("2-server")
        app.swipeUp()
        try shoot("3-server-curves")
        // 放到后台半分钟再回来：曲线要补齐，不断开也不越界
        XCUIDevice.shared.press(.home)
        sleep(30)
        app.activate()
        sleep(4)
        try shoot("3-server-curves-back")

        go("services")
        try shoot("4-services")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '%'")).firstMatch.tap()
        try shoot("5-service")
        app.swipeUp()
        try shoot("6-service-latency")

        go("traffic")
        try shoot("7-traffic")
        app.buttons["server.view.1"].tap()
        try shoot("7-traffic-orbit")
        app.buttons["apollo"].firstMatch.tap()
        try shoot("7-traffic-orbit-one")
        app.buttons["server.view.0"].tap()
        app.swipeUp()
        app.swipeUp()
        try shoot("8-traffic-lines")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '→'")).firstMatch.tap()
        try shoot("9-edge")

        go("incidents")
        try shoot("a-incidents")
        app.scrollViews.buttons.firstMatch.tap()
        try shoot("b-incident")

        go("settings")
        try shoot("c-settings")
    }

    /// 地球：转、点一国、翻页。
    @MainActor
    func testGlobe() throws {
        let app = launch()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch.waitForExistence(timeout: 30))
        go("traffic")
        XCTAssert(app.buttons["server.view.2"].waitForExistence(timeout: 10))
        app.buttons["server.view.2"].tap()
        sleep(3)
        try shoot("7-traffic-globe")
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.5)))
        try shoot("7-traffic-globe-turned")
        app.swipeUp()
        let land = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'land.'")).firstMatch
        land.tap()
        try shoot("7-traffic-globe-land")
        land.tap()
        try shoot("7-traffic-globe-list")
        while !app.buttons["pager.next"].firstMatch.isHittable { app.swipeUp() }
        app.buttons["pager.next"].firstMatch.tap()
        try shoot("7-traffic-globe-page")
    }

    /// 管理与令牌：每张表单打开看一眼，改一处真的存一次。
    @MainActor
    func testManaging() throws {
        let app = launch()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch.waitForExistence(timeout: 30))
        func open(_ what: String) {
            go("settings")
            let row = app.buttons[what].firstMatch
            XCTAssert(row.waitForExistence(timeout: 10))
            while !row.isHittable { app.swipeUp() }
            row.tap()
        }
        func shut() {
            app.buttons["close"].firstMatch.tap()
            app.navigationBars.buttons.firstMatch.tap()
        }
        open("servers")
        try shoot("d-servers")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch.tap()
        try shoot("d-servers-edit")
        app.buttons["close"].firstMatch.tap()
        app.buttons["add"].tap()
        try shoot("d-servers-add")
        app.buttons["add.way.1"].tap()
        try shoot("d-servers-add-ssh")
        shut()
        for what in ["services", "rules", "channels"] {
            open(what)
            app.scrollViews.buttons.firstMatch.tap()
            try shoot("e-\(what)-edit")
            shut()
        }
        // 令牌：生成时才在原处确认一次密码，令牌只显示一次；之后删除不再问
        open("tokens")
        try shoot("f-tokens-first")
        app.buttons["add"].tap()
        type("osaka", into: app.textFields.firstMatch)
        try shoot("f-token-new")
        app.buttons["save"].tap()
        let secret = app.secureTextFields.firstMatch
        XCTAssert(secret.waitForExistence(timeout: 5))
        let email = app.textFields.element(boundBy: 1)
        if email.exists {
            type("demo@example.com", into: email)
        }
        type("Correct-Horse-9", into: secret)
        try shoot("f-token-proof")
        app.buttons["save"].tap()
        XCTAssert(secret.waitForNonExistence(timeout: 10))
        try shoot("f-token-made")
        app.buttons["close"].firstMatch.tap()
        XCTAssert(app.buttons["drop"].firstMatch.waitForExistence(timeout: 10))
        try shoot("f-tokens")
        app.buttons["drop"].firstMatch.tap()
        try shoot("f-token-drop")
        app.buttons["save"].tap()
        XCTAssert(app.buttons["save"].waitForNonExistence(timeout: 10))
    }

    /// 机器慢时，点了框光标要过一会儿才到；没到就再点一次。
    @MainActor
    private func type(_ text: String, into box: XCUIElement) {
        XCTAssert(box.waitForExistence(timeout: 20))
        for _ in 0..<5 {
            box.tap()
            for _ in 0..<10 {
                if box.value(forKey: "hasKeyboardFocus") as? Bool == true { return box.typeText(text) }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        XCTFail("光标进不去：\(box)")
    }

    @MainActor
    private func fill(_ app: XCUIApplication, _ password: String = "Correct-Horse-9") {
        let email = app.textFields.firstMatch
        XCTAssert(email.waitForExistence(timeout: 20))
        if (email.value as? String)?.contains("@") != true { type("demo@example.com", into: email) }
        let secret = app.secureTextFields.firstMatch
        type(password, into: secret)
    }

    /// 登录就在应用里：填错说错，填对进去。
    @MainActor
    func testSigningIn() throws {
        let app = launch(key: "stale")
        XCTAssert(app.secureTextFields.firstMatch.waitForExistence(timeout: 20))
        try shoot("0-welcome")
        fill(app, "wrong\n")
        sleep(1)
        try shoot("0-welcome-wrong")
        fill(app, "\u{8}\u{8}\u{8}\u{8}\u{8}Correct-Horse-9\n")
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch.waitForExistence(timeout: 20))
    }
}
