import XCTest

/// 对着替身（tools/mock.py）走一遍每一页，边走边截图。语言与深浅色由环境变量给，截图落在 SHOTS 指的目录。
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
        XCUIDevice.shared.appearance = env["SHOT_LOOK"] == "dark" ? .dark : .light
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

    @MainActor
    func testEveryPage() throws {
        let app = launch()
        let tabs = app.tabBars.buttons
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tokyo Edge'")).firstMatch
        XCTAssert(first.waitForExistence(timeout: 30))
        try shoot("1-servers")
        first.tap()
        try shoot("2-server")
        app.swipeUp()
        try shoot("3-server-curves")

        tabs.element(boundBy: 1).tap()
        try shoot("4-services")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '%'")).firstMatch.tap()
        try shoot("5-service")
        app.swipeUp()
        try shoot("6-service-latency")

        tabs.element(boundBy: 2).tap()
        try shoot("7-traffic")
        app.swipeUp()
        app.swipeUp()
        try shoot("8-traffic-lines")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '→'")).firstMatch.tap()
        try shoot("9-edge")

        tabs.element(boundBy: 3).tap()
        try shoot("a-incidents")
        app.scrollViews.buttons.firstMatch.tap()
        try shoot("b-incident")

        tabs.element(boundBy: 4).tap()
        try shoot("c-settings")
    }

    @MainActor
    func testSignedOut() throws {
        let app = launch(key: "stale")
        XCTAssert(app.buttons.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.tabBars.count, 0)
        try shoot("0-welcome")
    }
}
