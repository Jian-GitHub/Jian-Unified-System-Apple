import XCTest
@testable import Chronos

/// 与网页版 chronos/test/time.test.ts 用同一组数。
final class ChronosTests: XCTestCase {
    private func text(_ m: Moment) -> String { "\(m.dateText) \(m.timeText)" }
    private func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

    func testJus() {
        for (iso, want) in [
            ("1999-11-06T07:10:00Z", "0-01-01 00:00:00"),
            ("1999-11-07T13:09:59Z", "0-01-01 29:59:59"),
            ("1999-11-07T13:10:00Z", "0-01-02 00:00:00"),
            ("1999-12-13T19:10:00Z", "0-02-01 00:00:00"),
            // 一年 292 天又 5 小时 45 分 36 秒：最后一天是 10 月 23 日，只走到 05:45:35
            ("2000-11-05T07:09:59Z", "0-10-22 29:59:59"),
            ("2000-11-05T07:10:00Z", "0-10-23 00:00:00"),
            ("2000-11-05T12:55:35Z", "0-10-23 05:45:35"),
            ("2000-11-05T12:55:36Z", "1-01-01 00:00:00"),
            ("2027-11-06T00:26:47Z", "27-10-23 05:45:35"),
            ("2027-11-06T00:26:48Z", "28-01-01 00:00:00"),
        ] {
            XCTAssertEqual(text(.jus(date(iso))), want)
        }
    }

    func testLocal() {
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        XCTAssertEqual(text(.local(date("2026-06-30T16:05:09Z"), in: shanghai)), "2026-07-01 00:05:09")
    }
}
