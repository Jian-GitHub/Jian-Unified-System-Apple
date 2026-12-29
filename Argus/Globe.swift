// 地球：请求从哪里来。陆地是一格格的点，来过的国家点得更亮；蓝点是城市，越大来得越多；绿点是自己的机器；弧线从城市飞向接待它的机器。
// 与网页那一份（src/components/Globe.vue、OriginPanel.vue）同一套数据与画法。陆地的点出自 Natural Earth（公有领域），见 land.txt。

import SwiftUI

/// 说不出地方的用 0（查不出）、-1（内网）、-2（只看得到 Cloudflare 的机房）。
struct Origins: Decodable {
    struct Place: Decodable {
        var id: Int
        var country: String
        var names: [String: String?]
        var lat, lon: Double
    }
    struct Home: Decodable, Equatable { var name: String; var lat, lon: Double }
    /// 接上了 Cloudflare 才有；`problem` 是它这会儿为什么答不上来。
    struct Cloudflare: Decodable { var problem: String? }
    var configured, partial: Bool
    var cloudflare: Cloudflare?
    var nodes: [FlowNode]
    var places: [Place]
    var homes: [Home]
    /// [nodes 里的第几个, 地方, 次数, 其中答了 4xx、5xx 的]
    var hits: [[Int]]
}

/// 一个地方来了多少，由哪几台机器接待。
struct Origin: Identifiable, Equatable {
    var id: Int
    var land = "", city = ""
    var lat = 0.0, lon = 0.0
    var n = 0, bad = 0
    var to: Set<String> = []

    var known: Bool { id > 0 }
    var title: String { !known ? t("traffic.globe.\(lost)") : city.isEmpty ? Say.region(land) : city }
    var under: String { known ? to.sorted().joined(separator: " · ") : t("traffic.globe.\(lost)_why") }
    private var lost: String { id == -1 ? "inside" : id == -2 ? "relayed" : "nowhere" }

    /// 每国一行，下面是它的城市；查不到城市的几处并成一条，加起来正好是这一国的数。
    static func lands(_ rows: [Origin]) -> [(land: Origin, cities: [Origin])] {
        Dictionary(grouping: rows.filter(\.known), by: \.land).map { code, all in
            func add(_ all: [Origin]) -> Origin {
                all.dropFirst().reduce(into: all[0]) { a, b in
                    (a.n, a.bad) = (a.n + b.n, a.bad + b.bad)
                    a.to.formUnion(b.to)
                }
            }
            let (dark, lit) = (all.filter { $0.city.isEmpty }, all.filter { !$0.city.isEmpty })
            var whole = add(all)
            whole.city = ""
            return (whole, (lit + (dark.isEmpty ? [] : [add(dark)])).sorted { ($1.n, $0.id) < ($0.n, $1.id) })
        }
        .sorted { ($1.land.n, $0.land.land) < ($0.land.n, $1.land.land) }
    }

    static func sum(_ o: Origins, _ picked: [FlowPick: Set<String>]) -> [Origin] {
        let keep = o.nodes.map { Sift.matches($0, picked) }
        let places = Dictionary(uniqueKeysWithValues: o.places.map { ($0.id, $0) })
        var out: [Int: Origin] = [:]
        for h in o.hits where h.count == 4 && keep.indices.contains(h[0]) && keep[h[0]] {
            var x = out[h[1]] ?? Origin(id: h[1])
            if let p = places[h[1]] {
                (x.land, x.lat, x.lon) = (p.country, p.lat, p.lon)
                x.city = (p.names[language] ?? nil) ?? (p.names["en"] ?? nil) ?? ""
            }
            x.n += h[2]
            x.bad += h[3]
            x.to.formUnion(o.nodes[h[0]].on)
            out[h[1]] = x
        }
        return out.values.sorted { ($1.n, $0.id) < ($0.n, $1.id) }
    }
}

// MARK: - 地球上的方向

/// 单位球上的一点：z 朝向人。
struct Way {
    var x, y, z: Double

    init(x: Double, y: Double, z: Double) { (self.x, self.y, self.z) = (x, y, z) }
    init(lat: Double, lon: Double) {
        let (a, o) = (lat * .pi / 180, lon * .pi / 180)
        self.init(x: cos(a) * sin(o), y: sin(a), z: cos(a) * cos(o))
    }

    /// 地心指向太阳的方向，与网页的 solar.ts 共用同一套算法。
    /// https://aa.usno.navy.mil/faq/sun_approx · https://aa.usno.navy.mil/faq/GAST
    static func sun(at date: Date) -> Way {
        let rad = Double.pi / 180
        let days = (date.timeIntervalSince1970 - 946_728_000) / 86_400  // 从 2000-01-01 12:00 UTC 起算
        let anomaly = (357.529 + 0.98560028 * days) * rad
        let longitude = (280.459 + 0.98564736 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * rad
        let tilt = (23.439 - 0.00000036 * days) * rad

        // 先从黄道转到赤道，再按格林尼治恒星时转入随地球自转的坐标系。
        let east = sin(longitude) * cos(tilt), north = sin(longitude) * sin(tilt), front = cos(longitude)
        let angle = (18.697375 + 24.065709824279 * days) * 15 * rad
        return Way(x: east * cos(angle) - front * sin(angle), y: north, z: east * sin(angle) + front * cos(angle))
    }

    static func * (a: Way, k: Double) -> Way { .init(x: a.x * k, y: a.y * k, z: a.z * k) }
    static func + (a: Way, b: Way) -> Way { .init(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }

    /// 与另一点隔着多大的角。
    func angle(_ b: Way) -> Double { acos(min(1, max(-1, x * b.x + y * b.y + z * b.z))) }
    /// 沿着大圆走到 `k`（0 在自己，1 在对面）。
    func toward(_ b: Way, _ k: Double) -> Way {
        let a = angle(b)
        return a < 1e-6 ? self : self * (sin((1 - k) * a) / sin(a)) + b * (sin(k * a) / sin(a))
    }
    /// 几个地方的“重心”在哪个经纬度，跨过 180° 也算得对。
    static func center(_ all: [(Way, Double)]) -> (lat: Double, lon: Double) {
        let c = all.reduce(Way(x: 0, y: 0, z: 0)) { $0 + $1.0 * $1.1 }
        return (atan2(c.y, hypot(c.x, c.z)) * 180 / .pi, atan2(c.x, c.z) * 180 / .pi)
    }
}

/// 陆地：每行一条纬线，写成“国家码 + 连着几个点”，`-` 是海。
enum Land {
    static let dots: [(way: Way, land: String)] = {
        guard let url = Bundle.main.url(forResource: "land", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }()

    static func parse(_ text: String) -> [(way: Way, land: String)] {
        let rows = text.split(separator: "\n")
        return rows.enumerated().flatMap { i, row in
            let runs = row.matches(of: #/([A-Z]{2}|-)(\d+)/#).map { (String($0.1), Int($0.2) ?? 0) }
            let n = Double(runs.reduce(0) { $0 + $1.1 })
            let lat = 90 - (Double(i) + 0.5) * 180 / Double(rows.count)
            var at = 0
            return runs.flatMap { code, many in
                defer { at += many }
                return code == "-" ? [] : (at..<(at + many)).map { (Way(lat: lat, lon: -180 + (Double($0) + 0.5) * 360 / n), code) }
            }
        }
    }
}

/// 此刻朝着哪里、放大了多少。画每一帧时往前走一步，不惊动界面。
final class Spin {
    var lat = 18.0, lon = 0.0, zoom = 1.0
    var goal: (lat: Double, lon: Double)?
    var held = false
    /// 刚碰过的几秒里不自转。
    var rest = Date.distantPast
    private var last: Date?

    static func near(_ d: Double) -> Double { d - 360 * (d / 360).rounded() }

    func step(_ now: Date, drift: Bool, still: Bool) {
        // 系统时钟可能倒拨，不能让聚焦插值倒着走。
        let dt = min(0.1, max(0, last.map { now.timeIntervalSince($0) } ?? 0))
        last = now
        if let g = goal {
            let k = still ? 1 : 1 - exp(-dt / 0.16)
            lon += Self.near(g.lon - lon) * k
            lat += (g.lat - lat) * k
            if abs(Self.near(g.lon - lon)) + abs(g.lat - lat) < 0.2 { goal = nil }
        } else if drift, !still, !held, now > rest {
            lon = Self.near(lon + dt * 4)
        }
    }

    func turn(_ v: Way) -> Way {
        let (l, p) = (lon * .pi / 180, lat * .pi / 180)
        let x = v.x * cos(l) - v.z * sin(l), z = v.x * sin(l) + v.z * cos(l)
        return Way(x: x, y: v.y * cos(p) - z * sin(p), z: v.y * sin(p) + z * cos(p))
    }

    func face(_ all: [Origin]) {
        guard !all.isEmpty else { return }
        let c = Way.center(all.map { (Way(lat: $0.lat, lon: $0.lon), Double($0.n)) })
        goal = (max(-55, min(55, c.lat)), c.lon)
    }
}

// MARK: - 地球

struct Globe: View {
    var rows: [Origin]
    var homes: [Origins.Home]
    @Binding var land: String?

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var spin = Spin()
    /// 要求减少动态时没有逐帧的画面，动过手就自己记一笔，好重画。
    @State private var strokes = 0

    private var hue: Color { .series[0] }
    private static let page = Color(0xFFFFFF, 0x10141D)
    private static let ice = Color(0x73C6FF, 0x73C6FF)
    private static let sky = Color(0x257DE0, 0x61B3FF)
    private static let midnight = Color(0x06142E, 0x06142E)
    private static let dusk = Color(0xFFB067, 0xFFB067)
    private static let gold = Color(0xFFDA89, 0xFFDA89)
    private static let daySea = Gradient(colors: [Color(0xF2FBFF, 0x336488), Color(0xBDDDF8, 0x19416A)])
    private static let nightSea = Gradient(colors: [Color(0x102B50, 0x102B50), midnight])
    private static let dayLand = Color(0x5983AE, 0xD5ECFF)
    private static let nightLand = Color(0x9ACAF5, 0x9ACAF5).opacity(0.33)

    var body: some View {
        // 同时只用一种时钟。减少动态时，地球静止，但太阳仍随真实时间走。
        ZStack {
            if phase != .active {
                globe(at: .now)
            } else if still {
                TimelineView(.periodic(from: .now, by: 30)) { _ in globe(at: .now) }
            } else {
                TimelineView(.animation(minimumInterval: 1 / 40)) { time in globe(at: time.date) }
            }
        }
        .clipped()
        .overlay { Hand(pan: pan, pinch: pinch, tap: tap) }
        .frame(height: Room.globe)
        .accessibilityElement()
        .accessibilityLabel(says)
        .onAppear {
            home()
            if let land { spin.face(rows.filter { $0.land == land }) }
            if let g = spin.goal { (spin.lat, spin.lon, spin.goal) = (g.lat, g.lon, nil) }
            if still { strokes += 1 }
        }
        .onChange(of: land) { _, land in
            spin.rest = .now + 4
            if let land { spin.face(rows.filter { $0.land == land }) }
            strokes += 1
        }
    }

    private func globe(at date: Date) -> some View {
        Canvas { g, size in
            _ = strokes
            if phase == .active { spin.step(date, drift: land == nil, still: still) }
            paint(&g, size, date)
        }
    }

    private var says: String {
        let lands = Dictionary(grouping: rows.filter(\.known), by: \.land).mapValues { $0.reduce(0) { $0 + $1.n } }.sorted { $0.value > $1.value }
        return t("traffic.globe.says", ["n": rows.reduce(0) { $0 + $1.n }.formatted(), "m": String(lands.count),
                                        "top": lands.prefix(3).map { Say.region($0.key) }.joined(separator: ", ")])
    }

    // MARK: 手

    /// 一开始朝着自己的机器；说不出在哪，就朝着来得最多的地方。
    private func home() {
        let mine = homes.map { Origin(id: 1, lat: $0.lat, lon: $0.lon, n: 1) }
        spin.face(mine.isEmpty ? Array(rows.filter(\.known).prefix(1)) : mine)
    }
    private func pan(_ d: CGPoint, _ over: Bool) {
        let k = 180 / .pi / (150 * spin.zoom)
        spin.goal = nil
        spin.lon = Spin.near(spin.lon - d.x * k)
        spin.lat = max(-80, min(80, spin.lat + d.y * k))
        spin.held = !over
        spin.rest = .now + 4
        if still { strokes += 1 }
    }
    private func pinch(_ by: CGFloat) {
        spin.zoom = max(1, min(6, spin.zoom * by))
        spin.rest = .now + 4
        if still { strokes += 1 }
    }
    private func tap(_ at: CGPoint, _ size: CGSize) {
        let hit = spots(size).first { hypot($0.at.x - at.x, $0.at.y - at.y) < max(22, $0.r + 6) }?.of.land
        land = hit == land ? nil : hit
    }

    // MARK: 画

    private var shown: [Origin] { rows.filter { $0.known && (land == nil || $0.land == land) } }
    private func radius(_ size: CGSize) -> Double { min(size.width, size.height) * 0.43 * spin.zoom }
    /// 朝着人的这一面上，各个城市画在哪里、多大；来得多的在前。
    private func spots(_ size: CGSize) -> [(at: CGPoint, r: Double, of: Origin, way: Way)] {
        let r = radius(size), top = Double(max(1, shown.first?.n ?? 1))
        return shown.compactMap { x in
            let v = spin.turn(Way(lat: x.lat, lon: x.lon))
            guard v.z > 0.03 else { return nil }
            return (.init(x: size.width / 2 + v.x * r, y: size.height / 2 - v.y * r), 2.5 + (Double(x.n) / top).squareRoot() * 6, x, v)
        }
    }

    /// 屏幕上朝太阳的方向为局部 +x。晨昏线在正投影下是半个椭圆：
    /// x = -sun.z × √(r² - y²)。沿球缘左半圆返回，就围出了背光的一面。
    private static func twilight(radius r: Double, z: Double) -> (edge: Path, night: Path) {
        var edge = Path()
        if abs(z) < 1e-8 {
            edge.move(to: .init(x: 0, y: -r))
            edge.addLine(to: .init(x: 0, y: r))
        } else {
            edge.addArc(center: .zero, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90),
                        clockwise: false, transform: .init(scaleX: -z, y: 1))
        }
        var night = edge
        night.addArc(center: .zero, radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        night.closeSubpath()
        return (edge, night)
    }

    private func ocean(_ context: GraphicsContext, _ center: CGPoint, _ r: Double, _ sun: Way) {
        var g = context
        g.translateBy(x: center.x, y: center.y)
        g.rotate(by: .radians(atan2(-sun.y, sun.x)))
        let globe = Path(ellipseIn: .init(x: -r, y: -r, width: 2 * r, height: 2 * r))
        let reach = hypot(sun.x, sun.y)
        let bright = CGPoint(x: r * 0.62 * reach, y: 0)
        g.fill(globe, with: .radialGradient(Self.daySea, center: bright, startRadius: 0, endRadius: 1.5 * r))
        let shade = GraphicsContext.Shading.radialGradient(Self.nightSea, center: .zero, startRadius: 0, endRadius: r)
        if reach < 1e-8 {
            if sun.z < 0 { g.fill(globe, with: shade) }
            return
        }
        let (edge, dark) = Self.twilight(radius: r, z: sun.z)
        g.clip(to: globe)
        g.fill(dark, with: shade)
        // 几层同心描边只沿晨昏线铺开，不必每帧模糊整张画布。
        let strength = min(1, reach / 0.25)
        let spread = min(24, max(6, r * 0.06))
        for i in 1...8 {
            let k = Double(i) / 8
            g.stroke(edge, with: .color(Self.dusk.opacity(strength * (0.09 - k * 0.08))),
                     style: .init(lineWidth: 2 * spread * k, lineCap: .round))
        }
        g.stroke(edge, with: .color(Self.gold.opacity(strength)), lineWidth: 1.1)
    }

    private func paint(_ g: inout GraphicsContext, _ size: CGSize, _ date: Date) {
        let (cx, cy, r) = (size.width / 2, size.height / 2, radius(size))
        guard r > 0 else { return }
        let sun = spin.turn(Way.sun(at: date))
        let now = date.timeIntervalSinceReferenceDate
        func night(_ v: Way) -> Bool { v.x * sun.x + v.y * sun.y + v.z * sun.z < 0 }
        func xy(_ v: Way, _ up: Double = 1) -> CGPoint { .init(x: cx + v.x * r * up, y: cy - v.y * r * up) }
        func disk(_ c: CGPoint, _ r: Double) -> Path { Path(ellipseIn: .init(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
        let middle = CGPoint(x: cx, y: cy)

        g.fill(disk(middle, r * 1.14), with: .radialGradient(Gradient(colors: [hue.opacity(0.2), hue.opacity(0)]), center: middle, startRadius: r * 0.92, endRadius: r * 1.14))
        ocean(g, middle, r, sun)

        // 陆地：按国家来得多少分几档深浅，同一档一次画完
        var lands: [String: Int] = [:]
        for x in rows where x.known { lands[x.land, default: 0] += x.n }
        let most = Double(max(1, lands.values.max() ?? 1))
        let levels = lands.mapValues { 1 + min(3, Int((Double($0) / most).squareRoot() * 4)) }
        var layers = Array(repeating: Path(), count: 12)
        let dot = r * 1.75 / 112
        for d in Land.dots {
            let v = spin.turn(d.way)
            guard v.z > 0.02 else { continue }
            let p = xy(v), s = dot * (0.35 + 0.65 * v.z)
            guard p.x > -4, p.y > -4, p.x < size.width + 4, p.y < size.height + 4 else { continue }
            let level = land.map { $0 == d.land ? 5 : 0 } ?? levels[d.land] ?? 0
            layers[level + (night(v) ? 6 : 0)].addEllipse(in: .init(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s))
        }
        let shades = [0, 0.42, 0.56, 0.7, 0.85, 1]
        let faint = Self.dayLand.opacity(scheme == .dark ? 0.32 : 0.42)
        for i in shades.indices {
            g.fill(layers[i], with: .color(i == 0 ? faint : Self.sky.opacity(shades[i])))
            g.fill(layers[i + 6], with: .color(i == 0 ? Self.nightLand : Self.ice.opacity(shades[i])))
        }

        // 弧线：太多就只画最多的二十四个地方
        let shown = shown
        let top = Double(max(1, shown.first?.n ?? 1))
        let ends = Dictionary(homes.map { ($0.name, Way(lat: $0.lat, lon: $0.lon)) }, uniquingKeysWith: { a, _ in a })
        for (i, x) in shown.prefix(24).enumerated() {
            let a = Way(lat: x.lat, lon: x.lon)
            let tint = night(spin.turn(a)) ? Self.ice : Self.sky
            for b in x.to.compactMap({ ends[$0] }) {
                let angle = a.angle(b)
                guard angle > 0.02 else { continue }
                func arc(_ from: Double, _ to: Double) -> Path {
                    var path = Path(), pen = false
                    for s in 0...36 {
                        let k = from + (to - from) * Double(s) / 36
                        let v = spin.turn(a.toward(b, k))
                        let p = xy(v, 1 + sin(.pi * k) * (0.03 + 0.2 * angle / .pi))
                        let on = v.z > 0 || hypot(p.x - cx, p.y - cy) > r
                        if on { if pen { path.addLine(to: p) } else { path.move(to: p) } }
                        pen = on
                    }
                    return path
                }
                let wide = (Double(x.n) / top).squareRoot()
                g.stroke(arc(0, 1), with: .color(tint.opacity(0.40)), style: .init(lineWidth: 1 + wide, lineCap: .round))
                if still { continue }
                let k = (now / 2.6 + Double(i) * 0.381).truncatingRemainder(dividingBy: 1) * 1.25
                g.stroke(arc(max(0, k - 0.22), min(1, k)), with: .color(tint.opacity(0.95)), style: .init(lineWidth: 1.6 + wide, lineCap: .round))
            }
        }

        var written: [CGRect] = []
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
        func write(_ s: String, _ at: CGPoint, _ weight: Font.Weight, dark: Bool) {
            guard bounds.contains(at), bounds.width > 12 else { return }
            let ink: Color = dark ? .white : .primary
            let text = g.resolve(Text(s).font(.system(size: 10, weight: weight)).foregroundStyle(ink))
            let fit = text.measure(in: .init(width: min(160, bounds.width - 6), height: 14))
            let width = ceil(fit.width) + 6, height = ceil(fit.height) + 2
            let left = min(bounds.maxX - width, max(bounds.minX, at.x - width / 2))
            let box = CGRect(x: left, y: at.y - height / 2, width: width, height: height)
            guard bounds.contains(box), !written.contains(where: box.intersects) else { return }
            written.append(box)
            g.fill(Path(roundedRect: box, cornerRadius: 4), with: .color((dark ? Self.midnight : Self.page).opacity(0.88)))
            g.draw(text, in: box.insetBy(dx: 3, dy: 1))
        }
        let spots = spots(size)
        for (p, s, _, v) in spots.reversed() {
            let dark = night(v), tint = dark ? Self.ice : Self.sky
            g.fill(disk(p, s + 3), with: .color(tint.opacity(0.22)))
            g.fill(disk(p, s), with: .color(tint))
            g.stroke(disk(p, s), with: .color(dark ? Self.midnight : Self.page), lineWidth: 1.25)
        }
        for h in homes {
            let v = spin.turn(Way(lat: h.lat, lon: h.lon))
            guard v.z > 0.03 else { continue }
            let p = xy(v)
            g.fill(disk(p, 5), with: .color(.up))
            g.stroke(disk(p, 5), with: .color(night(v) ? Self.midnight : Self.page), lineWidth: 1.5)
            write(h.name, .init(x: p.x, y: p.y - 14), .semibold, dark: night(v))
        }
        for (p, s, x, v) in spots.prefix(land == nil ? 5 : 10) {
            write(x.title, .init(x: p.x, y: p.y + s + 9), .medium, dark: night(v))
        }
    }
}

// MARK: - 地球连着列表

struct OriginView: View {
    var origins: Origins
    var span: FlowSpan
    @Environment(Argus.self) private var argus

    var body: some View {
        let look = argus.look
        let rows = Origin.sum(origins, look.picked)
        let lands = Origin.lands(rows)
        // 换了条件，选着的国家可能不在了
        let land = look.land.flatMap { l in lands.contains { $0.land.land == l } ? l : nil }
        if let why = origins.cloudflare?.problem {
            Text([t("cloudflare.problem.\(why)"), why == "unreachable" ? "" : t("app.on_web")].filter { !$0.isEmpty }.joined(separator: " ")).font(.footnote).foregroundStyle(Color.alarmText).card()
        }
        if !origins.configured || rows.isEmpty {
            Text(t(origins.configured ? "traffic.globe.none" : "traffic.globe.off")).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, minHeight: 120).card()
        } else {
            let total = rows.reduce(0) { $0 + $1.n }
            VStack(spacing: 0) {
                Globe(rows: rows, homes: origins.homes, land: .init { land } set: { x in
                    look.land = x
                    if let x { look.open.insert(x) }
                })
                Divider()
                FlowLayout(spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(total, format: .number).font(.title2.weight(.semibold)).monospacedDigit()
                        Text(t("traffic.globe.sum", ["m": String(lands.count)])).font(.caption).foregroundStyle(Color.quiet)
                    }
                    .accessibilityElement(children: .combine)
                    FlowLayout(spacing: 14) {
                        key(.series[0], "traffic.globe.key_from")
                        if !origins.homes.isEmpty { key(.up, "traffic.globe.key_home") }
                        HStack(spacing: 6) {
                            Circle().fill(LinearGradient(stops: [
                                .init(color: Color(0x102B50, 0x102B50), location: 0.45),
                                .init(color: Color(0xFFDA89, 0xFFDA89), location: 0.45),
                                .init(color: Color(0xFFDA89, 0xFFDA89), location: 0.55),
                                .init(color: Color(0xBDDDF8, 0xBDDDF8), location: 0.55)
                            ], startPoint: .leading, endPoint: .trailing))
                            .frame(width: 11, height: 11).rotationEffect(.degrees(25))
                            .overlay(Circle().strokeBorder(Color.rule, lineWidth: 0.5))
                            Text(t("traffic.globe.key_daylight")).font(.caption).foregroundStyle(Color.quiet)
                        }
                    }
                    .padding(.top, 9)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .card(0)
            .clipShape(RoundedRectangle(cornerRadius: Room.round, style: .continuous))

            Block(t("traffic.globe.places")) {
                LandRows(lands: lands, lost: rows.filter { !$0.known }, total: total, land: land).id("\(span.rawValue)\(look.picked)")
                Text([t("traffic.globe.about"), origins.cloudflare != nil ? t("traffic.globe.estimate") : "", origins.partial ? t("traffic.globe.partial") : ""].filter { !$0.isEmpty }.joined(separator: " "))
                    .font(.caption).foregroundStyle(Color.quiet)
            }
        }
    }

    private func key(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(t(name)).font(.caption).foregroundStyle(Color.quiet)
        }
    }
}

/// 国家一行，点开在原处接着列它的城市；可以同时开着几个。说不出国家的那几类排在每一页的最后。
private struct LandRows: View {
    var lands: [(land: Origin, cities: [Origin])]
    var lost: [Origin]
    var total: Int
    var land: String?
    @Environment(Argus.self) private var argus
    @Environment(\.accessibilityReduceMotion) private var still
    @AppStorage(Pager.key) private var size = 20
    @State private var page = 1
    /// 名字从这里起头；城市与分隔线都和它对齐。
    private static let edge: CGFloat = 66

    var body: some View {
        let at = min(page, max(1, (lands.count + size - 1) / size))
        let shown = Array(lands.dropFirst((at - 1) * size).prefix(size))
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                ForEach(shown, id: \.land.land) { x in
                    if x.land.land != shown.first?.land.land { line }
                    whole(x.land, deep: deep(x))
                    if deep(x), argus.look.open.contains(x.land.land) {
                        VStack(spacing: 0) {
                            ForEach(x.cities) { c in
                                line
                                row(c.city.isEmpty ? t("traffic.globe.no_city") : c.city, c, small: true)
                            }
                        }
                        .background(Color.quiet.opacity(0.06))
                        .transition(.opacity)
                    }
                }
                ForEach(lost) { x in
                    if !shown.isEmpty || x.id != lost.first?.id { line }
                    row(x.title, x)
                }
            }
            .card(0)
            .clipShape(RoundedRectangle(cornerRadius: Room.round, style: .continuous))
            Pager(total: lands.count, page: .init { at } set: { page = $0 })
        }
        // 在地球上点的，列表翻到它那一页
        .onChange(of: land) { _, land in
            if let i = lands.firstIndex(where: { $0.land.land == land }) { page = i / size + 1 }
        }
    }

    private var line: some View { Divider().padding(.leading, Self.edge) }
    private func deep(_ x: (land: Origin, cities: [Origin])) -> Bool { x.cities.contains { !$0.city.isEmpty } }

    private func whole(_ x: Origin, deep: Bool) -> some View {
        let look = argus.look, on = deep ? look.open.contains(x.land) : land == x.land
        return Button {
            withAnimation(still ? nil : .snappy(duration: 0.25)) {
                if on { look.open.remove(x.land) } else if deep { look.open.insert(x.land) }
            }
            if !on { look.land = x.land } else if look.land == x.land { look.land = nil }
        } label: {
            row(Say.region(x.land), x)
                .overlay(alignment: .leading) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet)
                            .rotationEffect(.degrees(on ? 90 : 0)).opacity(deep ? 1 : 0).frame(width: 14)
                        Flag(code: x.land).frame(width: 22)
                    }
                    .padding(.leading, 12).accessibilityHidden(true)
                }
                .background(Color.main.opacity(land == x.land ? 0.1 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(deep ? t(on ? "app.unfolded" : "app.folded") : "")
        .accessibilityIdentifier("land.\(x.land)")
    }

    private func row(_ title: String, _ x: Origin, small: Bool = false) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(small ? .regular : .medium)).multilineTextAlignment(.leading)
                Text(x.under).font(.caption).foregroundStyle(Color.quiet).lineLimit(x.known ? 1 : 2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(t("traffic.globe.times", ["n": x.n.formatted()])).font(.subheadline.weight(small ? .medium : .semibold))
                Text([Say.errors(Double(x.n) / Double(total)), x.bad > 0 ? t("traffic.globe.bad", ["v": Say.errors(Double(x.bad) / Double(x.n))]) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.quiet)
            }
            .monospacedDigit().lineLimit(1).fixedSize()
        }
        .padding(.leading, Self.edge).padding(.trailing, 14).padding(.vertical, small ? 8 : 11)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
