// 两种历法的此刻。JUS 历的定义与网页版的 time.ts 一致：
// 从 1999-11-06 07:10:00 UTC 起算，一天 30 小时，一月 30 天，一年 31556736 秒，
// 首年是 0 年，月和日从 1 数起。旧的 Java 与 Go 后端把首年记作 1 年，年份比这里大 1。

import Foundation

enum Era: String {
    case jus, local
    var other: Era { self == .jus ? .local : .jus }
}

nonisolated struct Moment: Equatable {
    var year, month, day, hour, minute, second: Int

    static func jus(_ date: Date) -> Moment {
        let day = 30 * 3600, month = 30 * day, year = 31_556_736
        let total = Int((date.timeIntervalSince1970 - 941_872_200).rounded(.down))
        let inYear = total % year, inMonth = inYear % month, inDay = inMonth % day
        return Moment(
            year: total / year, month: inYear / month + 1, day: inMonth / day + 1,
            hour: inDay / 3600, minute: inDay % 3600 / 60, second: inDay % 60)
    }

    /// 公历，默认用这台设备的时区。
    static func local(_ date: Date, in zone: TimeZone = .current) -> Moment {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return Moment(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!, second: c.second!)
    }

    var pairs: [String] { [hour, minute, second].map(Self.two) }
    var dateText: String { "\(year)-\(Self.two(month))-\(Self.two(day))" }
    var timeText: String { pairs.joined(separator: ":") }

    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
