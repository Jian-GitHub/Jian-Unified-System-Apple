// 地球：请求从哪里来。陆地是一格格的点，来过的国家点得更亮；圆点是城市，越大来得越多；弧线从城市飞向接待它的机器。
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
    var configured, partial: Bool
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
    var under: String {
        guard known else { return t("traffic.globe.\(lost)_why") }
        return ([city.isEmpty ? t("traffic.globe.no_city") : Say.region(land)] + to.sorted()).joined(separator: " · ")
    }
    private var lost: String { id == -1 ? "inside" : id == -2 ? "relayed" : "nowhere" }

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
        let dt = min(0.1, last.map { now.timeIntervalSince($0) } ?? 0)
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
    private var page: Color { Color(0xFFFFFF, 0x10141D) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: still || phase != .active)) { time in
            Canvas { g, size in
                _ = strokes
                spin.step(time.date, drift: land == nil, still: still)
                paint(&g, size, time.date.timeIntervalSinceReferenceDate)
            }
        }
        .overlay { Hand(pan: pan, pinch: pinch, tap: tap) }
        .frame(height: 340)
        .accessibilityElement()
        .accessibilityLabel(says)
        .onAppear {
            home()
            if let land { spin.face(rows.filter { $0.land == land }) }
            if let g = spin.goal { (spin.lat, spin.lon, spin.goal) = (g.lat, g.lon, nil) }
        }
        .onChange(of: land) { _, land in
            spin.rest = .now + 4
            if let land { spin.face(rows.filter { $0.land == land }) }
            strokes += 1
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
    private func spots(_ size: CGSize) -> [(at: CGPoint, r: Double, of: Origin)] {
        let r = radius(size), top = Double(max(1, shown.first?.n ?? 1))
        return shown.compactMap { x in
            let v = spin.turn(Way(lat: x.lat, lon: x.lon))
            guard v.z > 0.03 else { return nil }
            return (.init(x: size.width / 2 + v.x * r, y: size.height / 2 - v.y * r), 2.5 + (Double(x.n) / top).squareRoot() * 6, x)
        }
    }

    private func paint(_ g: inout GraphicsContext, _ size: CGSize, _ now: Double) {
        let (cx, cy, r) = (size.width / 2, size.height / 2, radius(size))
        func xy(_ v: Way, _ up: Double = 1) -> CGPoint { .init(x: cx + v.x * r * up, y: cy - v.y * r * up) }
        func disk(_ c: CGPoint, _ r: Double) -> Path { Path(ellipseIn: .init(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
        let middle = CGPoint(x: cx, y: cy)

        g.fill(disk(middle, r * 1.14), with: .radialGradient(Gradient(colors: [hue.opacity(0.2), hue.opacity(0)]), center: middle, startRadius: r * 0.92, endRadius: r * 1.14))
        g.fill(disk(middle, r), with: .radialGradient(Gradient(colors: [Color(0xFFFFFF, 0x141A26), Color(0xDFEBFB, 0x1B2A42)]),
                                                      center: .init(x: cx - r * 0.35, y: cy - r * 0.45), startRadius: r * 0.1, endRadius: r * 1.5))

        // 陆地：按国家来得多少分几档深浅，同一档一次画完
        var lands: [String: Int] = [:]
        for x in rows where x.known { lands[x.land, default: 0] += x.n }
        let most = Double(max(1, lands.values.max() ?? 1))
        let levels = lands.mapValues { 1 + min(3, Int((Double($0) / most).squareRoot() * 4)) }
        var layers = Array(repeating: Path(), count: 6)
        let dot = r * 1.75 / 112
        for d in Land.dots {
            let v = spin.turn(d.way)
            guard v.z > 0.02 else { continue }
            let p = xy(v), s = dot * (0.35 + 0.65 * v.z)
            guard p.x > -4, p.y > -4, p.x < size.width + 4, p.y < size.height + 4 else { continue }
            let level = land.map { $0 == d.land ? 5 : 0 } ?? levels[d.land] ?? 0
            layers[level].addEllipse(in: .init(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s))
        }
        let shades = [0, 0.42, 0.56, 0.7, 0.85, 1]
        for (i, layer) in layers.enumerated() { g.fill(layer, with: .color(i == 0 ? .primary.opacity(0.2) : hue.opacity(shades[i]))) }

        // 弧线：太多就只画最多的二十四个地方
        let shown = shown
        let top = Double(max(1, shown.first?.n ?? 1))
        let ends = Dictionary(homes.map { ($0.name, Way(lat: $0.lat, lon: $0.lon)) }, uniquingKeysWith: { a, _ in a })
        for (i, x) in shown.prefix(24).enumerated() {
            let a = Way(lat: x.lat, lon: x.lon)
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
                g.stroke(arc(0, 1), with: .color(hue.opacity(0.3)), style: .init(lineWidth: 1 + wide, lineCap: .round))
                if still { continue }
                let k = (now / 2.6 + Double(i) * 0.381).truncatingRemainder(dividingBy: 1) * 1.25
                g.stroke(arc(max(0, k - 0.22), min(1, k)), with: .color(hue.opacity(0.95)), style: .init(lineWidth: 1.6 + wide, lineCap: .round))
            }
        }

        var written: [CGRect] = []
        func write(_ s: String, _ at: CGPoint, _ weight: Font.Weight) {
            let text = g.resolve(Text(s).font(.system(size: 10, weight: weight)).foregroundStyle(.primary))
            let size = text.measure(in: .init(width: 160, height: 20))
            let box = CGRect(x: at.x - size.width / 2 - 3, y: at.y - size.height / 2 - 1, width: size.width + 6, height: size.height + 2)
            guard !written.contains(where: box.intersects) else { return }
            written.append(box)
            g.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(page.opacity(0.72)))
            g.draw(text, at: at)
        }
        let spots = spots(size)
        for (p, s, _) in spots.reversed() {
            g.fill(disk(p, s + 3), with: .color(hue.opacity(0.22)))
            g.fill(disk(p, s), with: .color(hue))
            g.stroke(disk(p, s), with: .color(page), lineWidth: 1.25)
        }
        for h in homes {
            let v = spin.turn(Way(lat: h.lat, lon: h.lon))
            guard v.z > 0.03 else { continue }
            let p = xy(v)
            var mark = Path()
            mark.addLines([.init(x: p.x, y: p.y - 6), .init(x: p.x + 6, y: p.y), .init(x: p.x, y: p.y + 6), .init(x: p.x - 6, y: p.y)])
            mark.closeSubpath()
            g.fill(mark, with: .color(.series[1]))
            g.stroke(mark, with: .color(page), lineWidth: 1.5)
            write(h.name, .init(x: p.x, y: p.y - 14), .semibold)
        }
        for (p, s, x) in spots.prefix(land == nil ? 5 : 10) { write(x.title, .init(x: p.x, y: p.y + s + 9), .medium) }
    }
}

/// 横着拖才转地球，竖着划仍归页面滚动；两指放大，点一下选国家。
private struct Hand: UIViewRepresentable {
    var pan: (CGPoint, Bool) -> Void
    var pinch: (CGFloat) -> Void
    var tap: (CGPoint, CGSize) -> Void

    func makeCoordinator() -> Grip { Grip() }
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), c = context.coordinator
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Grip.panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: c, action: #selector(Grip.pinched)))
        v.addGestureRecognizer(UITapGestureRecognizer(target: c, action: #selector(Grip.tapped)))
        return v
    }
    func updateUIView(_: UIView, context: Context) { context.coordinator.hand = self }

    final class Grip: NSObject, UIGestureRecognizerDelegate {
        var hand: Hand?

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let g = g as? UIPanGestureRecognizer else { return true }
            let v = g.velocity(in: g.view)
            return abs(v.x) > abs(v.y)
        }
        @objc func panned(_ g: UIPanGestureRecognizer) {
            hand?.pan(g.translation(in: g.view), [.ended, .cancelled, .failed].contains(g.state))
            g.setTranslation(.zero, in: g.view)
        }
        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            hand?.pinch(g.scale)
            g.scale = 1
        }
        @objc func tapped(_ g: UITapGestureRecognizer) { hand?.tap(g.location(in: g.view), g.view?.bounds.size ?? .zero) }
    }
}

// MARK: - 地球连着排名与明细

struct OriginView: View {
    var origins: Origins
    var span: FlowSpan
    @Environment(Argus.self) private var argus

    var body: some View {
        let look = argus.look
        let rows = Origin.sum(origins, look.picked)
        let lands = Dictionary(grouping: rows.filter(\.known), by: \.land).map { (land: $0.key, n: $0.value.reduce(0) { $0 + $1.n }) }.sorted { ($1.n, $0.land) < ($0.n, $1.land) }
        // 换了条件，选着的国家可能不在了
        let land = look.land.flatMap { l in lands.contains { $0.land == l } ? l : nil }
        if !origins.configured || rows.isEmpty {
            Text(t(origins.configured ? "traffic.globe.none" : "traffic.globe.off")).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120).card()
        } else {
            let total = rows.reduce(0) { $0 + $1.n }
            VStack(spacing: 0) {
                Globe(rows: rows, homes: origins.homes, land: .init { land } set: { look.land = $0 })
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(total, format: .number).font(.title.weight(.semibold)).monospacedDigit()
                        Text(t("traffic.globe.sum", ["m": String(lands.count)])).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(top(lands, land), id: \.land) { x in rank(x.land, x.n, total, lands[0].n, on: x.land == land) }
                    FlowLayout(spacing: 14) {
                        key(Circle(), .series[0], "traffic.globe.key_from")
                        if !origins.homes.isEmpty { key(Rectangle().rotation(.degrees(45)), .series[1], "traffic.globe.key_home") }
                    }
                }
                .padding(14)
            }
            .card(0)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Block(title: land.map(Say.region) ?? t("traffic.globe.places")) {
                if land != nil { Button(t("traffic.globe.all")) { look.land = nil }.font(.subheadline) }
            } content: {
                Rows(items: land == nil ? rows : rows.filter { $0.land == land }) { x in row(x, total) }
                    .id("\(land ?? "")\(span.rawValue)\(look.picked)")
                Text([t("traffic.globe.about"), origins.partial ? t("traffic.globe.partial") : ""].filter { !$0.isEmpty }.joined(separator: " "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// 前六名；选着的那个若在后面，也列出来。
    private func top(_ all: [(land: String, n: Int)], _ on: String?) -> [(land: String, n: Int)] {
        all.enumerated().filter { $0.offset < 6 || $0.element.land == on }.map(\.element)
    }

    private func rank(_ land: String, _ n: Int, _ total: Int, _ most: Int, on: Bool) -> some View {
        Button { argus.look.land = on ? nil : land } label: {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    mark(land)
                    Text(Say.region(land)).fontWeight(on ? .semibold : .regular)
                    Spacer(minLength: 8)
                    Text(Say.errors(Double(n) / Double(total))).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline)
                GeometryReader { g in Capsule().fill(Color.series[0].opacity(on ? 1 : 0.55)).frame(width: max(3, g.size.width * Double(n) / Double(most))) }.frame(height: 3)
            }
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 行首的旗；没有旗的（内网、查不出、不画旗的地区）都是同一个灰点。
    private func mark(_ land: String) -> some View {
        Group {
            if case let flag = Say.flag(land), !flag.isEmpty { Text(flag) } else { Circle().fill(.secondary.opacity(0.4)).frame(width: 8, height: 8) }
        }
        .frame(width: 22).accessibilityHidden(true)
    }

    private func key(_ shape: some Shape, _ color: Color, _ name: String) -> some View {
        HStack(spacing: 6) {
            shape.fill(color).frame(width: 8, height: 8)
            Text(t(name)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ x: Origin, _ total: Int) -> some View {
        HStack(spacing: 10) {
            mark(x.known ? x.land : "")
            VStack(alignment: .leading, spacing: 2) {
                Text(x.title).font(.subheadline.weight(.medium))
                Text(x.under).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(t("traffic.globe.times", ["n": x.n.formatted()])).font(.subheadline.weight(.semibold))
                Text([Say.errors(Double(x.n) / Double(total)), x.bad > 0 ? t("traffic.globe.bad", ["v": Say.errors(Double(x.bad) / Double(x.n))]) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
