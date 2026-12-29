// 各页共用的零件：文字与数字的写法、标志、背景、卡片、曲线。写法与网页一致（src/format.ts、src/charts.ts）。

import Charts
import SwiftUI

// MARK: - 文字

/// 取一句文案并填上 {名字}。文案与网页同源；“单数 | 复数”按 count 挑。
func t(_ key: String, _ fill: [String: String] = [:], count: Int? = nil) -> String {
    var s = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    #if os(macOS)
    // 几句说法不同（“这台 Mac”），和只有 Mac 用的，在它自己那张表里
    s = Bundle.main.localizedString(forKey: key, value: s, table: "Mac")
    #endif
    if let count {
        let forms = s.components(separatedBy: " | ")
        s = forms.count > 1 && count != 1 ? forms[1] : forms[0]
        s = s.replacingOccurrences(of: "{n}", with: String(count))
    }
    for (k, v) in fill { s = s.replacingOccurrences(of: "{\(k)}", with: v) }
    return s
}

/// 界面此刻的语言，也是通知要用的：zh en ja ko。
var language: String { String((Bundle.main.preferredLocalizations.first ?? "en").prefix(2)) }
/// 日期与时长跟着界面的语言走，不跟手机的地区，免得一句话里两种文字。
private var locale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en") }

func explain(_ e: Error) -> String {
    switch e {
    case ApiError.unreachable: t("common.offline_body")
    case ApiError.refused(let s) where s >= 500: t("common.offline_body")
    case ApiError.refused(404): t("common.not_found")
    case ApiError.refused(429): t("common.rate_limited")
    default: t("common.failed")
    }
}

// MARK: - 数字

enum Say {
    /// 三位有效数字：9.53、95.3、953。
    private static func scale(_ v: Double, _ base: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var (n, i) = (max(0, v), 0)
        while n >= base * 0.9995, i < units.count - 1 { (n, i) = (n / base, i + 1) }
        let digits = i == 0 || n >= 100 ? 0 : n >= 10 ? 1 : 2
        return "\(String(format: "%.\(digits)f", n)) \(units[i])"
    }
    /// 容量按 1024 进位；整数不带多余的零。
    static func bytes(_ v: Double) -> String { scale(v, 1024).replacing(#/\.0+ /#, with: " ") }
    /// 卡片上的规格：12G、7.6G、1.5T。
    static func size(_ v: Double) -> String {
        let g = v / 1_073_741_824
        let (n, unit) = g >= 999.5 ? (g / 1024, "T") : (g, "G")
        return (n >= 9.95 ? String(Int(n.rounded())) : plain(n)) + unit
    }
    /// 2C4T；不知道几个物理核心就只写线程。
    static func cores(_ h: Host) -> String { (h.physical.map { $0 > 0 ? "\($0)C" : "" } ?? "") + "\(h.cores)T" }
    /// 速率按 1000 进位。
    static func speed(_ v: Double) -> String { scale(v, 1000) + "/s" }
    static func percent(_ v: Double, _ digits: Int = 1) -> String { v >= 100 ? "100%" : String(format: "%.\(digits)f%%", v) }
    static func share(_ used: Double, _ total: Double) -> Double { total > 0 ? min(100, used / total * 100) : 0 }
    /// 不到 100 就不写成 100。
    static func uptime(_ ok: Double, _ bad: Double) -> String {
        bad == 0 ? "100%" : String(format: "%.2f%%", (ok / (ok + bad) * 10_000).rounded(.down) / 100)
    }
    static func ms(_ v: Double) -> String {
        v == 0 ? "0 ms" : v >= 1000 ? String(format: "%.2f s", v / 1000) : v >= 10 ? "\(Int(v.rounded())) ms" : String(format: "%.1f ms", v)
    }
    static func plain(_ v: Double) -> String {
        let s = String(format: abs(v) >= 100 ? "%.0f" : "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
    /// 每秒不到一次就按分钟说，再少按小时说。`like`：一张图里用同一个单位。
    static func rate(_ v: Double, like: Double? = nil) -> String {
        let l = like ?? v
        let (k, unit) = l >= 1 || l == 0 ? (1.0, "s") : l * 60 >= 1 ? (60.0, "min") : (3600.0, "h")
        let n = v * k
        var s = String(format: n >= 100 || n == 0 ? "%.0f" : n >= 10 ? "%.1f" : "%.2f", n)
        if s.contains(".") { s = s.replacing(#/\.?0+$/#, with: "") }
        return t("traffic.per.\(unit)", ["n": s])
    }
    static func errors(_ share: Double) -> String { share == 0 ? "0%" : share < 0.0005 ? "<0.1%" : percent(share * 100) }

    /// 一段时间；parts = 1 只写最大的单位（“12 天”）。
    static func span(_ seconds: Double, long: Bool = false, parts: Int = 1) -> String {
        let style = Duration.UnitsFormatStyle(
            allowedUnits: [.days, .hours, .minutes, .seconds], width: long ? .wide : .abbreviated,
            maximumUnitCount: parts, fractionalPart: .hide(rounded: .down))
        return Duration.seconds(max(0, seconds.rounded())).formatted(style.locale(locale))
    }
    static func moment(_ at: Double) -> String {
        Date(timeIntervalSince1970: at).formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().locale(locale))
    }
    static func day(_ at: Double) -> String { Date(timeIntervalSince1970: at).formatted(.dateTime.month().day().locale(locale)) }
    static func clock(_ at: Date) -> String {
        at.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
    }
    /// 2027-03-01 → 本地日历里的那一天。
    static func date(_ iso: String) -> Date? {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    static func iso(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func full(_ d: Date) -> String { d.formatted(.dateTime.year().month().day().locale(locale)) }
    static func daysUntil(_ d: Date) -> Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: d).day ?? 0
    }
    static func region(_ code: String) -> String { locale.localizedString(forRegionCode: code) ?? code }
    /// JP → 🇯🇵。台湾没有合适的表情，用的是图（下面的 Flag），这里给空的。
    static func flag(_ code: String) -> String {
        guard code != "TW", code.count == 2, code.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return "" }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { UnicodeScalar(0x1F1E6 + $0.value - 65) }))
    }
}

/// 一面旗。台湾用自己画的梅花旗，不是官方旗帜，为的是不替任何一方表态；网页那边是 assets/flag-tw.svg，两边一致。
struct Flag: View {
    var code: String
    /// 与旁边表情旗帜一样宽。
    var width: CGFloat = 19
    var body: some View {
        if code == "TW" {
            Image("flag-tw").resizable().frame(width: width, height: width * 0.75)
                .clipShape(.rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.gray.opacity(0.35), lineWidth: 0.5) }
        } else {
            Text(verbatim: Say.flag(code))
        }
    }
}

// MARK: - 颜色与标志

extension Color {
    /// 状态色只用来说状态，旁边总有文字。
    static let up = Color(0x2E9E5B, 0x43B873)
    static let warn = Color(0xE39A0B, 0xE8AC38)
    static let down = Color(0xE0483E, 0xEF6B62)
    /// 系列色按固定顺序分给对象，筛选时不换。
    static let series = [
        Color(0x257DE0, 0x338CED), Color(0xF47230, 0xE76624), Color(0x00B894, 0x00A888), Color(0xF2A600, 0xD28E05),
        Color(0xEE7FAC, 0xE24D8B), Color(0x008A17, 0x0AAC23), Color(0x6A4CE2, 0x9887EF), Color(0xEC4647, 0xEB6263),
    ]
}

extension Service {
    var color: Color { paused ? .secondary : health.color }
    var word: String { t(paused ? "service.state.paused" : "service.state.\(health.rawValue)") }
}
extension Service.Health {
    var color: Color {
        switch self {
        case .waiting: .secondary
        case .up: .up
        case .partial: .warn
        case .down: .down
        }
    }
}

/// 上下两道不相接的弧、一个环：睁着的眼。Argus 是百眼巨人。
struct Eye: View {
    /// 画在 32 × 32 的格子里，上下各空着 5。
    static let path: Path = {
        var p = Path()
        p.move(to: .init(x: 2, y: 16))
        p.addCurve(to: .init(x: 16, y: 7), control1: .init(x: 5.5, y: 10), control2: .init(x: 10.5, y: 7))
        p.addCurve(to: .init(x: 30, y: 16), control1: .init(x: 21.5, y: 7), control2: .init(x: 26.5, y: 10))
        p.move(to: .init(x: 7, y: 20.5))
        p.addCurve(to: .init(x: 16, y: 25), control1: .init(x: 9.7, y: 23.5), control2: .init(x: 12.7, y: 25))
        p.addCurve(to: .init(x: 25, y: 20.5), control1: .init(x: 19.3, y: 25), control2: .init(x: 22.3, y: 23.5))
        p.addEllipse(in: .init(x: 12, y: 12, width: 8, height: 8))
        return p
    }()

    var body: some View {
        Canvas { g, size in
            let k = min(size.width / 32, size.height / 22)
            g.translateBy(x: size.width / 2, y: size.height / 2)
            g.scaleBy(x: k, y: k)
            g.translateBy(x: -16, y: -16)
            g.stroke(Self.path, with: .foreground, style: .init(lineWidth: 1.9, lineCap: .round))
        }
        .foregroundStyle(.primary)
        .accessibilityHidden(true)
    }
}

struct Dot: View {
    var color: Color
    var body: some View { Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true) }
}

extension View {
    /// 每一页都一样的外框：左右与系统的大标题对齐，断线时最上面说一声。
    func page(_ widest: CGFloat = Room.page) -> some View { modifier(PageFrame(widest: widest)) }
}

private struct PageFrame: ViewModifier {
    var widest: CGFloat
    @Environment(Argus.self) private var argus

    func body(content: Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if argus.stale {
                    Label(t("common.stale"), systemImage: "wifi.slash").font(.footnote).foregroundStyle(Color.down).card()
                }
                content
            }
            .padding(.horizontal, Room.side)
            .padding(.top, 8).padding(.bottom, Room.side)
            .frame(maxWidth: widest)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink)
        .background(Backdrop())
    }
}

/// 一节：标题在卡片外面，左缘与卡片的边对齐。
struct Block<Content: View, Side: View>: View {
    var title: String
    @ViewBuilder var side: Side
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                side
            }
            content
        }
    }
}

extension Block where Side == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, side: { EmptyView() }, content: content)
    }
}

/// 竖着排的行，中间有分隔线，装在一张卡里；多了就分页。换了条件要回到第一页的，给它一个跟着条件变的 `id`。
struct Rows<Item: Identifiable, Row: View>: View {
    var items: [Item]
    /// 后端已经切好页的，由外面管翻页。
    var whole = false
    @ViewBuilder var row: (Item) -> Row
    @AppStorage(Pager.key) private var size = 20
    @State private var page = 1

    var body: some View {
        let last = max(1, (items.count + size - 1) / size), at = min(page, last)
        let shown = whole ? items[...] : items.dropFirst((at - 1) * size).prefix(size)
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                ForEach(shown) { x in
                    if x.id != shown.first?.id { Divider().padding(.leading, 14) }
                    row(x).padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            .card(0)
            if !whole { Pager(total: items.count, page: .init { at } set: { page = $0 }) }
        }
    }
}

/// 翻页条：第几条到第几条、每页几条、前后翻。最小的一页都装得下时，整条不出现。
struct Pager: View {
    static let key = "page-size", sizes = [10, 20, 50, 100]
    var total: Int
    @Binding var page: Int
    /// 全应用一个选择。
    @AppStorage(Pager.key) private var size = 20

    private var last: Int { max(1, (total + size - 1) / size) }
    private var first: Int { (page - 1) * size + 1 }

    var body: some View {
        if total > Self.sizes[0] {
            HStack(spacing: 4) {
                Menu {
                    Picker(t("pager.size"), selection: .init { size } set: { n in
                        // 换大小后，刚才最上面的那条仍在这一页里
                        let to = (first - 1) / n + 1
                        size = n
                        page = to
                    }) {
                        ForEach(Self.sizes, id: \.self) { Text(t("pager.per", ["n": String($0)])).tag($0) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(t("pager.shown", ["a": String(first), "b": String(min(total, first + size - 1)), "n": String(total)])).monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.footnote).foregroundStyle(Color.quiet)
                    .frame(minHeight: Room.tap)
                    .contentShape(Rectangle())
                }
                .bareMenu()
                .tint(.secondary)
                .accessibilityHint(t("pager.size"))
                .accessibilityIdentifier("pager-size")
                Spacer(minLength: 4)
                turn("chevron.left", "pager.prev", page - 1)
                Text("\(page) / \(last)").font(.footnote.weight(.medium)).monospacedDigit()
                turn("chevron.right", "pager.next", page + 1)
            }
        }
    }

    private func turn(_ icon: String, _ name: String, _ to: Int) -> some View {
        Button { page = to } label: {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).frame(width: Room.tap, height: Room.tap).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(to < 1 || to > last)
        .accessibilityLabel(t(name))
        .accessibilityIdentifier(name)
    }
}

struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
}

/// 事实一览：标签在上、值在下；窄屏两列。
struct Facts: View {
    var facts: [(String, String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .topLeading)], alignment: .leading, spacing: 12) {
            ForEach(facts, id: \.0) { k, v in
                VStack(alignment: .leading, spacing: 2) {
                    Text(k).font(.caption).foregroundStyle(Color.quiet)
                    Text(v).font(.subheadline.weight(.medium)).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card(14)
    }
}

/// 地球和概览卡的总数。直接显示第一笔读数，只在数值变化时过渡。
struct SummaryCount: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let value: Int

    var body: some View {
        Text(value, format: .number).monospacedDigit()
            .contentTransition(still ? .identity : .numericText(value: Double(value)))
            .animation(still ? nil : .easeOut(duration: 0.24), value: value)
    }
}

/// 总数卡；点了就只看那些。
struct Tile: View {
    var title: String
    var color: Color
    var n: Int
    var chosen: Bool
    var tap: () -> Void

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 7) {
                    Dot(color: color)
                    SummaryCount(value: n).font(.title3.weight(.semibold))
                }
                .frame(minHeight: 28)
            }
            .card()
            .overlay { if chosen { RoundedRectangle(cornerRadius: Room.round, style: .continuous).strokeBorder(Color.main, lineWidth: 1.5) } }
        }
        .pressable()
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// 空着或出错的一页。
struct Blank: View {
    var title: String
    var text: String
    var icon: String

    var body: some View {
        ContentUnavailableView(title, systemImage: icon, description: Text(text)).padding(.top, 40)
    }
}

// MARK: - 曲线

struct Line: Identifiable {
    var name: String
    var color: Color
    var points: [(at: Double, value: Double?)]
    var id: String { name }

    /// 断开的地方没有数据，不连过去。
    func runs(_ step: Double) -> [[(at: Double, value: Double)]] {
        var out: [[(at: Double, value: Double)]] = []
        var last = -Double.infinity
        for p in points {
            guard let v = p.value else { last = -.infinity; continue }
            if p.at - last > step * 2.5 { out.append([]) }
            out[out.count - 1].append((p.at, v))
            last = p.at
        }
        return out
    }

    /// 抚平锯齿：每一点换成左右几个点的加权平均；只影响画出来的线，按住时读到的仍是原值。
    static func smooth(_ run: [(at: Double, value: Double)], _ sigma: Double) -> [(at: Double, value: Double)] {
        guard sigma > 0, run.count > 2 else { return run }
        var (out, from): ([(at: Double, value: Double)], Int) = ([], 0)
        for (i, p) in run.enumerated() {
            if let l = out.last, i < run.count - 1, p.at - l.at < sigma * 0.6 { continue }
            while run[from].at < p.at - sigma * 3 { from += 1 }
            var (sum, weight, j) = (0.0, 0.0, from)
            while j < run.count, run[j].at <= p.at + sigma * 3 {
                let d = (run[j].at - p.at) / sigma
                let w = exp(-d * d / 2)
                sum += run[j].value * w
                weight += w
                j += 1
            }
            out.append((p.at, sum / weight))
        }
        return out
    }
}

/// 一张曲线卡：左上是名字，右上是此刻的值；按住曲线，读那一刻的数。
/// 每一块的位置都先留好：没有说明、没有数据、正在读数时，卡片都一样大，曲线也从同一处起。
struct Curve: View {
    var title: String
    var now = ""
    var sub = ""
    var lines: [Line]
    var from: Double
    var to: Double
    var step: Double
    var top: Double?
    var mark: Double?
    var say: (Double) -> String

    @State private var picked: Date?

    private struct Bit: Identifiable {
        var id: String
        var line: Line
        var points: [(at: Double, value: Double)]
    }
    private var bits: [Bit] {
        // 横向大约 300 点宽，抚平的宽度取 4 点
        // 早于左边界的点不画，否则线会伸到刻度文字上
        lines.flatMap { l in Line(name: l.name, color: l.color, points: l.points.filter { $0.at >= from }).runs(step).enumerated().map { Bit(id: "\(l.id)-\($0)", line: l, points: Line.smooth($1, (to - from) / 75)) } }
    }
    private var most: Double {
        if let top { return top }
        let m = max(lines.flatMap { $0.points.compactMap(\.value) }.max() ?? 0, mark ?? 0)
        return m > 0 ? m * 1.1 : 1
    }
    private func value(_ l: Line, _ at: Double) -> Double? {
        let near = l.points.min { abs($0.at - at) < abs($1.at - at) }
        return near.flatMap { abs($0.at - at) <= max(step * 2, (to - from) / 60) ? $0.value : nil }
    }
    private func time(_ d: Date) -> String { to - from > 86_400 * 1.5 ? Say.moment(d.timeIntervalSince1970) : Say.clock(d) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(now.isEmpty ? " " : now).font(.subheadline.weight(.semibold))
                    Text(sub.isEmpty ? " " : sub).font(.caption).foregroundStyle(Color.quiet)
                }
                .opacity(picked == nil ? 1 : 0)
                .overlay(alignment: .topTrailing) { if let picked { Text(time(picked)).font(.subheadline).foregroundStyle(Color.quiet).fixedSize() } }
                .monospacedDigit().lineLimit(1)
            }
            Group {
                if lines.allSatisfy({ $0.points.isEmpty }) {
                    Text(t("server.no_history")).font(.footnote).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { chart }
            }
            .frame(height: 140)
            legend
        }
        .card(14)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        Chart {
            ForEach(bits) { b in
                ForEach(b.points, id: \.at) { p in
                    let x = PlottableValue.value("t", Date(timeIntervalSince1970: p.at))
                    if lines.count == 1 {
                        AreaMark(x: x, y: .value("v", p.value), series: .value("s", b.id))
                            .foregroundStyle(LinearGradient(colors: [b.line.color.opacity(0.28), b.line.color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                    }
                    LineMark(x: x, y: .value("v", p.value), series: .value("s", b.id))
                        .foregroundStyle(b.line.color)
                        .lineStyle(.init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
            }
            if let mark {
                RuleMark(y: .value("m", mark)).foregroundStyle(Color.down.opacity(0.7)).lineStyle(.init(lineWidth: 1, dash: [4, 3]))
            }
            if let picked { RuleMark(x: .value("p", picked)).foregroundStyle(.secondary.opacity(0.6)).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: Date(timeIntervalSince1970: from)...Date(timeIntervalSince1970: to))
        .chartYScale(domain: 0...most)
        .chartXAxis {
            AxisMarks(values: [0.02, 0.5, 0.98].map { Date(timeIntervalSince1970: from + (to - from) * $0) }) { v in
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : v.index == 1 ? .top : .topTrailing) {
                    if let d = v.as(Date.self) { Text(to - from > 86_400 * 1.5 ? Say.day(d.timeIntervalSince1970) : Say.clock(d)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, most / 2, most]) { v in
                AxisGridLine()
                AxisValueLabel { if let n = v.as(Double.self) { Text(say(n)).lineLimit(1).minimumScaleFactor(0.75).frame(width: 56, alignment: .leading) } }
            }
        }
        #if os(iOS)
        .chartXSelection(value: $picked)
        #else
        .chartOverlay { chart in
            GeometryReader { g in
                Color.clear.contentShape(Rectangle()).onContinuousHover { hover in
                    // 指针移过去就读数，不必按住
                    if case .active(let at) = hover, let plot = chart.plotFrame { picked = chart.value(atX: at.x - g[plot].minX) } else { picked = nil }
                }
            }
        }
        #endif
        .chartLegend(.hidden)
    }

    /// 只占一行，多了横着滑；数值的位置先按最长的刻度留好，读数时谁也不挪。
    private var legend: some View {
        let widest = [0, most / 2, most].map(say).max { $0.count < $1.count } ?? ""
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(lines) { l in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(l.color).frame(width: 8, height: 8)
                        Text(l.name).foregroundStyle(Color.quiet)
                        Text(widest).fontWeight(.medium).hidden().overlay(alignment: .leading) {
                            if let picked { Text(value(l, picked.timeIntervalSince1970).map(say) ?? "—").fontWeight(.medium).fixedSize() }
                        }
                    }
                }
            }
            .font(.caption).monospacedDigit().lineLimit(1)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

/// 一行放不下就换行。
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (_, size) = place(subviews, proposal.width ?? .infinity)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(subviews, bounds.width).0) {
            v.place(at: .init(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .init(width: bounds.width, height: nil))
        }
    }

    private func place(_ subviews: Subviews, _ width: CGFloat) -> ([CGPoint], CGSize) {
        var (out, x, y, line, widest): ([CGPoint], CGFloat, CGFloat, CGFloat, CGFloat) = ([], 0, 0, 0, 0)
        for v in subviews {
            let s = v.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + s.width > width { (x, y, line) = (0, y + line + 6, 0) }
            out.append(.init(x: x, y: y))
            x += s.width + spacing
            line = max(line, s.height)
            widest = max(widest, x - spacing)
        }
        return (out, .init(width: widest, height: y + line))
    }
}
