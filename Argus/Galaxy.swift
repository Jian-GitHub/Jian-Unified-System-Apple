// 星系图：每颗星是一个服务，连得越多越大，互相来往的自己聚到一起。
// 点一颗：找它的线是蓝的，它找的线是橙的，够不着的都暗下去，下面列出这些邻居。放大只拉开距离，字与星不变大。

import SwiftUI

/// 力学布局：线把两头拉近，点互相推开，名字不许叠在一起。同样的图每次排成同样的样子。
struct Orbits {
    var spots: [String: CGPoint] = [:]

    /// `boxes`：每颗星连同名字占多大。结果落在 `room` 里。
    init(_ boxes: [(id: String, size: CGSize)], _ links: [(from: String, to: String)], in room: CGSize) {
        guard !boxes.isEmpty, room.width > 0 else { return }
        let index = Dictionary(uniqueKeysWithValues: boxes.enumerated().map { ($1.id, $0) })
        let pairs = links.compactMap { l in index[l.from].flatMap { a in index[l.to].map { (a, $0) } } }.filter { $0.0 != $0.1 }
        let n = boxes.count
        // 从一圈螺旋出发；k 是两点之间舒服的距离
        let k = (room.width * room.height / CGFloat(n)).squareRoot() * 0.8
        var at = (0..<n).map { i in
            let r = k * 0.4 * CGFloat(i + 1).squareRoot()
            return CGPoint(x: cos(CGFloat(i) * 2.4) * r, y: sin(CGFloat(i) * 2.4) * r)
        }
        let tall = room.height / room.width
        for round in 0..<300 {
            var push = Array(repeating: CGVector.zero, count: n)
            for i in 0..<n {
                for j in 0..<i {
                    let (dx, dy) = (at[i].x - at[j].x, at[i].y - at[j].y)
                    let d = max(1, (dx * dx + dy * dy).squareRoot())
                    let f = k * k / d / d
                    push[i].dx += dx * f; push[i].dy += dy * f
                    push[j].dx -= dx * f; push[j].dy -= dy * f
                }
                // 往中间收；竖长的屏幕上，横向收得更紧
                push[i].dx -= at[i].x * 0.35 * tall
                push[i].dy -= at[i].y * 0.35 / tall
            }
            for (a, b) in pairs {
                let (dx, dy) = (at[a].x - at[b].x, at[a].y - at[b].y)
                let f = (dx * dx + dy * dy).squareRoot() / k
                push[a].dx -= dx * f; push[a].dy -= dy * f
                push[b].dx += dx * f; push[b].dy += dy * f
            }
            // 越往后挪得越少，最后停下来
            let most = k * 0.5 * (1 - CGFloat(round) / 300)
            for i in 0..<n {
                let d = max(0.01, (push[i].dx * push[i].dx + push[i].dy * push[i].dy).squareRoot())
                at[i].x += push[i].dx / d * min(d, most)
                at[i].y += push[i].dy / d * min(d, most)
            }
        }

        // 摆进框里，再把叠着的盒子沿着叠得少的那个方向推开
        let half = boxes.map { CGSize(width: $0.size.width / 2, height: $0.size.height / 2) }
        func fit(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat, _ h: CGFloat, _ side: CGFloat) -> CGFloat {
            high - low < 1 ? side / 2 : h + (v - low) / (high - low) * max(0, side - 2 * h)
        }
        let (x0, x1) = (at.map(\.x).min()!, at.map(\.x).max()!), (y0, y1) = (at.map(\.y).min()!, at.map(\.y).max()!)
        for i in 0..<n {
            at[i] = .init(x: fit(at[i].x, x0, x1, half[i].width, room.width), y: fit(at[i].y, y0, y1, half[i].height, room.height))
        }
        for _ in 0..<120 {
            for i in 0..<n {
                for j in 0..<i {
                    let (dx, dy) = (at[i].x - at[j].x, at[i].y - at[j].y)
                    let (ox, oy) = (half[i].width + half[j].width - abs(dx), half[i].height + half[j].height - abs(dy))
                    guard ox > 0, oy > 0 else { continue }
                    if ox < oy {
                        let s = (dx >= 0 ? ox : -ox) * 0.3
                        at[i].x += s; at[j].x -= s
                    } else {
                        let s = (dy >= 0 ? oy : -oy) * 0.3
                        at[i].y += s; at[j].y -= s
                    }
                }
            }
            for i in 0..<n {
                at[i].x = min(max(at[i].x, half[i].width), max(half[i].width, room.width - half[i].width))
                at[i].y = min(max(at[i].y, half[i].height), max(half[i].height, room.height - half[i].height))
            }
        }
        for (i, b) in boxes.enumerated() { spots[b.id] = at[i] }
    }
}

struct Galaxy: View {
    var nodes: [FlowNode]
    var edges: [FlowEdge]
    var span: FlowSpan

    @Environment(Argus.self) private var argus
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var room: CGFloat = 0
    @State private var spots: [String: CGPoint] = [:]
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    private var look: FlowLook { argus.look }
    private var lines: [FlowEdge] { edges.filter { $0.from != $0.to } }
    private var peers: [String: Set<String>] {
        lines.reduce(into: [:]) { out, e in
            out[e.from, default: []].insert(e.to)
            out[e.to, default: []].insert(e.from)
        }
    }
    private var chosen: FlowNode? { nodes.first { $0.id == look.at } }
    private var k: CGFloat { min(3, max(1, zoom * pinch)) }
    private var height: CGFloat { max(360, min(560, CGFloat(nodes.count) * 22 + 40)) }
    private var shape: [String] { [String(Int(room))] + nodes.map(\.id) + lines.map(\.id) }

    var body: some View {
        let near = chosen.map { Sift.reach(lines, $0.id, look.depth) }
        VStack(spacing: 0) {
            ScrollView(k > 1 ? [.horizontal, .vertical] : [], showsIndicators: false) {
                sky(near).frame(width: room * k, height: height * k)
            }
            .frame(height: height)
            .simultaneousGesture(MagnifyGesture().updating($pinch) { v, p, _ in p = v.magnification }.onEnded { zoom = min(3, max(1, zoom * $0.magnification)) })
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.width, initial: true) { _, w in room = w } } }
            Divider()
            legend.padding(14)
        }
        .card(0)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: shape, initial: true) { settle() }
        panel
    }

    private func settle() {
        guard room > 0 else { return }
        let peers = peers
        let boxes = nodes.map { n in (id: n.id, size: CGSize(width: Self.width(n), height: Self.radius(peers[n.id]?.count ?? 0) * 2 + 22)) }
        spots = Orbits(boxes, lines.map { ($0.from, $0.to) }, in: .init(width: room, height: height)).spots
    }
    private static func radius(_ peers: Int) -> CGFloat { 6 + CGFloat(peers).squareRoot() * 3 }
    /// 名字大约多宽，太长的中间省略。
    private static func width(_ n: FlowNode) -> CGFloat {
        min(92, max(44, n.title.reduce(8) { $0 + ($1.isASCII ? 5.6 : 10.5) }))
    }

    // MARK: 天空

    private func sky(_ near: Set<String>?) -> some View {
        let peers = peers
        return ZStack(alignment: .topLeading) {
            Canvas { g, _ in draw(&g, near) }.accessibilityHidden(true)
            ForEach(nodes) { n in
                if let p = spots[n.id] {
                    let r = Self.radius(peers[n.id]?.count ?? 0)
                    Button {
                        withAnimation(still ? nil : .snappy) { look.at = look.at == n.id ? nil : n.id }
                    } label: {
                        star(n, r)
                    }
                    .buttonStyle(.plain)
                    .opacity(near?.contains(n.id) == false ? 0.22 : 1)
                    .position(x: p.x * k, y: p.y * k)
                    .accessibilityLabel(n.title)
                    .accessibilityAddTraits(look.at == n.id ? .isSelected : [])
                }
            }
        }
    }

    private func star(_ n: FlowNode, _ r: CGFloat) -> some View {
        let color = tint(n.ns)
        return VStack(spacing: 3) {
            Circle().fill(color)
                .overlay { Circle().strokeBorder(Color(0xFFFFFF, 0x1B1D26), lineWidth: 1.5) }
                .frame(width: r * 2, height: r * 2)
                .background { Circle().fill(color.opacity(look.at == n.id ? 0.4 : 0.16)).padding(-5) }
                .overlay(alignment: .topTrailing) {
                    if let h = n.judged, h == .partial || h == .down {
                        Circle().fill(h.color).overlay { Circle().strokeBorder(Color(0xFFFFFF, 0x1B1D26), lineWidth: 1) }.frame(width: 8, height: 8)
                    }
                }
            Text(n.title).font(.system(size: 10, weight: look.at == n.id ? .bold : .medium)).lineLimit(1).truncationMode(.middle)
        }
        .frame(width: Self.width(n))
        .contentShape(Rectangle().inset(by: -4))
    }

    private func draw(_ g: inout GraphicsContext, _ near: Set<String>?) {
        let most = max(1e-9, lines.map(\.rps).max() ?? 0)
        let peers = peers
        for e in lines {
            guard let a = spots[e.from], let b = spots[e.to] else { continue }
            let dim = near.map { !$0.contains(e.from) || !$0.contains(e.to) } ?? false
            let color: Color = e.to == look.at ? .series[0] : e.from == look.at ? .series[1] : .secondary
            // 名字在星星下面，圆心比盒子的中心高 9.5
            let (p, q) = (CGPoint(x: a.x * k, y: a.y * k - 9.5), CGPoint(x: b.x * k, y: b.y * k - 9.5))
            let d = max(1, hypot(q.x - p.x, q.y - p.y))
            let (ux, uy) = ((q.x - p.x) / d, (q.y - p.y) / d)
            let (from, to) = (Self.radius(peers[e.from]?.count ?? 0) + 2, d - Self.radius(peers[e.to]?.count ?? 0) - 3)
            guard to > from else { continue }
            let tip = CGPoint(x: p.x + ux * to, y: p.y + uy * to)
            var line = Path()
            line.move(to: .init(x: p.x + ux * from, y: p.y + uy * from))
            line.addLine(to: .init(x: tip.x - ux * 5, y: tip.y - uy * 5))
            var head = Path()
            head.addLines([tip, .init(x: tip.x - ux * 7 - uy * 3.5, y: tip.y - uy * 7 + ux * 3.5), .init(x: tip.x - ux * 7 + uy * 3.5, y: tip.y - uy * 7 - ux * 3.5)])
            let seen = dim ? 0.08 : look.at == e.from || look.at == e.to ? 1 : 0.45
            g.stroke(line, with: .color(color.opacity(seen)), lineWidth: 1 + (e.rps / most).squareRoot() * 2)
            g.fill(head, with: .color(color.opacity(seen)))
        }
    }

    // MARK: 颜色属于命名空间

    private var spaces: [String] {
        Dictionary(grouping: nodes.filter { !$0.ns.isEmpty }, by: \.ns).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
    }
    private func tint(_ ns: String) -> Color {
        guard let i = spaces.firstIndex(of: ns), i < Color.series.count else { return .secondary }
        return .series[i]
    }
    private var legend: some View {
        let spaces = spaces
        return HStack(alignment: .top) {
            FlowLayout(spacing: 12) {
                ForEach(spaces.prefix(Color.series.count), id: \.self) { key($0, tint($0)) }
                if spaces.count > Color.series.count || nodes.contains(where: \.ns.isEmpty) { key(t("traffic.orbit.rest"), .secondary) }
            }
            Spacer(minLength: 8)
            if zoom > 1 {
                Button { withAnimation { zoom = 1 } } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }.buttonStyle(.borderless).accessibilityLabel(t("traffic.zoom_fit"))
            }
        }
    }
    private func key(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: 选中的那颗

    @ViewBuilder
    private var panel: some View {
        if let n = chosen {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.title).font(.headline)
                        if !n.ns.isEmpty { Text(n.ns).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button { look.at = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                        .buttonStyle(.borderless).accessibilityLabel(t("traffic.orbit.clear"))
                }
                Picker(t("traffic.orbit.depth"), selection: Bindable(look).depth) {
                    ForEach([1, 2], id: \.self) { Text(t("traffic.orbit.depth_\($0)")).tag($0) }
                }
                .pickerStyle(.segmented)
                side(t("traffic.inbound"), .series[0], lines.filter { $0.to == n.id }, \.from)
                side(t("traffic.outbound"), .series[1], lines.filter { $0.from == n.id }, \.to)
                NavigationLink(value: Page.node(n.id, span)) { Text(t("traffic.orbit.detail")).frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            }
            .card(14)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("traffic.orbit.hint")).font(.footnote).foregroundStyle(.secondary)
                Text(t("traffic.orbit.most")).font(.subheadline.weight(.semibold))
                let peers = peers
                ForEach(nodes.sorted { (peers[$1.id]?.count ?? 0, $0.id) < (peers[$0.id]?.count ?? 0, $1.id) }.prefix(6)) { n in
                    row(n.id) { Text(peers[n.id]?.count ?? 0, format: .number).foregroundStyle(.secondary) }
                }
            }
            .card(14)
        }
    }

    private func side(_ title: String, _ color: Color, _ list: [FlowEdge], _ other: KeyPath<FlowEdge, String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Capsule().fill(color).frame(width: 14, height: 3)
                Text(title).font(.subheadline.weight(.semibold))
                Text(list.count, format: .number).font(.subheadline).foregroundStyle(.secondary)
            }
            if list.isEmpty { Text(t("traffic.orbit.nobody")).font(.footnote).foregroundStyle(.secondary) }
            ForEach(list.sorted { ($0.rps, $0.bytes) > ($1.rps, $1.bytes) }) { e in row(e[keyPath: other]) { Text(e.amount).foregroundStyle(e.color) } }
        }
    }

    /// 点邻居，视线就移过去。
    private func row(_ id: String, @ViewBuilder _ end: () -> some View) -> some View {
        let end = end()
        return Button { withAnimation(still ? nil : .snappy) { look.at = id } } label: {
            HStack {
                Text(nodes.first { $0.id == id }?.title ?? id).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                end.monospacedDigit()
            }
            .font(.subheadline)
            .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
    }
}
