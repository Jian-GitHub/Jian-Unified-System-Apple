// 流量图：从左往右分层，点是链接，线上的读数也是链接。线的颜色说好坏（纯 TCP 是蓝的），粗细说多少，流动的小点说方向与快慢。
// 布局只看有哪些点、哪些线，与读数无关：同样的图永远排成同样的样子，刷新时不会跳。

import SwiftUI

/// 分层布局：去环、按最长路径定列、来回扫几遍减少交叉、再把每个点往它的邻居中间靠。
struct Placed {
    static let node = CGSize(width: 148, height: 46)
    static let label = CGSize(width: 62, height: 18)
    private static let gapX: CGFloat = 84, gapY: CGFloat = 12, pad: CGFloat = 14

    var size = CGSize.zero
    /// 点的中心。
    var nodes: [String: CGPoint] = [:]
    /// 线经过的点：起点右缘、途中让开别的点的弯、终点左缘。
    var edges: [String: [CGPoint]] = [:]
    var labels: [String: CGPoint] = [:]

    typealias Spot = (id: String, group: String)
    typealias Link = (id: String, from: String, to: String)

    /// 互不相干的几摊各排各的，线多的在上，摞在一起。
    init(_ ids: [Spot], _ links: [Link]) {
        var root = Dictionary(uniqueKeysWithValues: ids.map { ($0.id, $0.id) })
        func top(_ n: String) -> String {
            var n = n
            while let up = root[n], up != n { n = up }
            return n
        }
        let links = links.filter { root[$0.from] != nil && root[$0.to] != nil && $0.from != $0.to }
        for l in links { root[top(l.from)] = top(l.to) }
        let parts = Dictionary(grouping: ids) { top($0.id) }.map { key, spots in (spots, links.filter { top($0.from) == key }) }
        for (spots, links) in parts.sorted(by: { ($1.1.count, $0.0[0].id) < ($0.1.count, $1.0[0].id) }) {
            let part = Placed(part: spots, links)
            let down = CGAffineTransform(translationX: 0, y: size.height == 0 ? 0 : size.height - Self.pad)
            nodes.merge(part.nodes.mapValues { $0.applying(down) }) { a, _ in a }
            edges.merge(part.edges.mapValues { $0.map { $0.applying(down) } }) { a, _ in a }
            labels.merge(part.labels.mapValues { $0.applying(down) }) { a, _ in a }
            size = .init(width: max(size.width, part.size.width), height: part.size.height + down.ty)
        }
    }

    private init(part ids: [Spot], _ links: [Link]) {
        let order = ids.sorted { ($0.group, $0.id) < ($1.group, $1.id) }.map(\.id)
        let known = Set(order)
        let links = links.sorted { $0.id < $1.id }

        // 去环：深度优先时指回祖先的线，布局时当它反着
        let out = Dictionary(grouping: links, by: \.from)
        var (seen, stack, back): (Set<String>, Set<String>, Set<String>) = ([], [], [])
        func visit(_ n: String) {
            seen.insert(n)
            stack.insert(n)
            for l in out[n] ?? [] {
                if stack.contains(l.to) { back.insert(l.id) } else if !seen.contains(l.to) { visit(l.to) }
            }
            stack.remove(n)
        }
        let entered = Set(links.map(\.to))
        for n in order.filter({ !entered.contains($0) }) + order where !seen.contains(n) { visit(n) }
        let dag = links.map { back.contains($0.id) ? (id: $0.id, from: $0.to, to: $0.from) : $0 }

        // 定列：离源头最远有几步；只往外发的点挪到它找的人跟前
        var column = Dictionary(uniqueKeysWithValues: order.map { ($0, 0) })
        for _ in order { for l in dag { column[l.to] = max(column[l.to]!, column[l.from]! + 1) } }
        let after = Dictionary(grouping: dag, by: \.from), before = Dictionary(grouping: dag, by: \.to)
        for n in order where before[n] == nil { if let near = after[n]?.map({ column[$0.to]! }).min() { column[n] = near - 1 } }

        // 跨列的线在途经的每一列占一个位子，才不会从别的点身上压过去
        var columns = Array(repeating: [String](), count: (column.values.max() ?? 0) + 1)
        for n in order { columns[column[n]!].append(n) }
        var chains: [String: [String]] = [:]
        var near: [String: (left: [String], right: [String])] = [:]
        for l in dag {
            var chain = [l.from]
            for c in column[l.from]! + 1..<column[l.to]! {
                let stop = "\(l.id)#\(c)"
                columns[c].append(stop)
                chain.append(stop)
            }
            chain.append(l.to)
            chains[l.id] = chain
            for (a, b) in zip(chain, chain.dropFirst()) {
                near[a, default: ([], [])].right.append(b)
                near[b, default: ([], [])].left.append(a)
            }
        }
        func height(_ n: String) -> CGFloat { known.contains(n) ? Self.node.height : 14 }

        var y: [String: CGFloat] = [:]
        func stackUp(_ c: Int, _ wish: (String) -> CGFloat) {
            var (floor, drift): (CGFloat, CGFloat) = (-.infinity, 0)
            for n in columns[c] {
                let h = height(n) / 2
                let at = max(wish(n), floor + h)
                drift += wish(n) - at
                y[n] = at
                floor = at + h + Self.gapY
            }
            // 只往下推会越推越偏，整列一起挪回来
            let back = drift / CGFloat(max(1, columns[c].count))
            for n in columns[c] { y[n]! += back }
        }
        for c in columns.indices { stackUp(c) { _ in 0 } }
        for round in 0..<12 {
            let right = round % 2 == 0
            for c in right ? Array(columns.indices) : columns.indices.reversed() {
                func pull(_ n: String) -> CGFloat {
                    let to = right ? near[n]?.left ?? [] : near[n]?.right ?? []
                    return to.isEmpty ? y[n]! : to.reduce(0) { $0 + y[$1]! } / CGFloat(to.count)
                }
                let wish = Dictionary(uniqueKeysWithValues: columns[c].map { ($0, pull($0)) })
                columns[c] = columns[c].enumerated().sorted { (wish[$0.element]!, $0.offset) < (wish[$1.element]!, $1.offset) }.map(\.element)
                stackUp(c) { wish[$0]! }
            }
        }

        // 顺序已定，把每一列收拢：空当不超过半个点高，再让各列的中线对齐，图里就没有大片空白
        for c in columns.indices {
            var last: (at: CGFloat, half: CGFloat)?
            for n in columns[c] {
                let half = height(n) / 2
                y[n] = last.map { min(y[n]!, $0.at + $0.half + Self.gapY * 2 + half) } ?? y[n]!
                last = (y[n]!, half)
            }
            guard let first = columns[c].first, let end = columns[c].last else { continue }
            let middle = (y[first]! - height(first) / 2 + y[end]! + height(end) / 2) / 2
            for n in columns[c] { y[n]! -= middle }
        }

        let top = columns.flatMap { $0 }.map { y[$0]! - height($0) / 2 }.min() ?? 0
        let bottom = columns.flatMap { $0 }.map { y[$0]! + height($0) / 2 }.max() ?? 0
        func place(_ n: String, _ c: Int) -> CGPoint {
            .init(x: Self.pad + Self.node.width / 2 + CGFloat(c) * (Self.node.width + Self.gapX), y: y[n]! - top + Self.pad)
        }
        size = .init(width: Self.pad * 2 + CGFloat(columns.count) * (Self.node.width + Self.gapX) - Self.gapX, height: bottom - top + Self.pad * 2)
        for n in order { nodes[n] = place(n, column[n]!) }

        var taken: [CGRect] = []
        for l in dag {
            let chain = chains[l.id]!
            var points: [CGPoint] = []
            for (i, n) in chain.enumerated() {
                let p = place(n, column[l.from]! + i)
                let half = Self.node.width / 2
                if i > 0 { points.append(.init(x: p.x - half, y: p.y)) }
                if i < chain.count - 1 { points.append(.init(x: p.x + half, y: p.y)) }
            }
            // 读数写在线上；几条线挤在一处时，沿着线错开
            let spots = stride(from: 0, to: points.count - 1, by: 2).flatMap { i in
                [0.5, 0.36, 0.64, 0.24, 0.76].map { Self.along(points[i], points[i + 1], $0) }
            }
            func box(_ p: CGPoint) -> CGRect { .init(x: p.x - Self.label.width / 2, y: p.y - Self.label.height / 2, width: Self.label.width, height: Self.label.height) }
            let spot = spots.first { p in !taken.contains { $0.intersects(box(p)) } } ?? spots[0]
            taken.append(box(spot))
            labels[l.id] = spot
            edges[l.id] = back.contains(l.id) ? points.reversed() : points
        }
    }

    /// 两点之间是一条先平、再斜、又平的三次曲线；k 处的位置。
    static func along(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) -> CGPoint {
        let m = (a.x + b.x) / 2, j = 1 - k
        let (p, q, r, s) = (j * j * j, 3 * j * j * k, 3 * j * k * k, k * k * k)
        return .init(x: p * a.x + (q + r) * m + s * b.x, y: (p + q) * a.y + (r + s) * b.y)
    }

    static func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for i in 1..<points.count {
            let (a, b) = (points[i - 1], points[i])
            let m = (a.x + b.x) / 2
            path.addCurve(to: b, control1: .init(x: m, y: a.y), control2: .init(x: m, y: b.y))
        }
        return path
    }
}

struct FlowGraph: View {
    var nodes: [FlowNode]
    var edges: [FlowEdge]
    var label: FlowEdge.Label
    var span: FlowSpan

    @Environment(Argus.self) private var argus
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var placed: Placed?
    @State private var room: CGFloat = 0
    @State private var zoom: CGFloat = 0.85
    @GestureState private var pinch: CGFloat = 1

    private var shape: [String] { nodes.map(\.id) + edges.map(\.id) }
    private var k: CGFloat { min(1.6, max(0.3, zoom * pinch)) }

    var body: some View {
        VStack(spacing: 0) {
            opened
            ScrollViewReader { reader in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    if let placed {
                        sheet(placed)
                            .frame(width: placed.size.width, height: placed.size.height)
                            .scaleEffect(k, anchor: .topLeading)
                            .frame(width: placed.size.width * k, height: placed.size.height * k, alignment: .topLeading)
                            .background(alignment: .topLeading) { Color.clear.frame(width: 1, height: 1).id("busiest").padding(.top, busiest(placed) * k) }
                            .frame(minWidth: room)
                            // 一眼看不全，从最忙的源头看起
                            .onAppear { reader.scrollTo("busiest", anchor: .leading) }
                    }
                }
            }
            .frame(height: min(Room.graph, (placed?.size.height ?? 300) * k))
            .simultaneousGesture(MagnifyGesture().updating($pinch) { v, p, _ in p = v.magnification }.onEnded { zoom = min(1.6, max(0.3, zoom * $0.magnification)) })
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.width, initial: true) { _, w in room = w } } }
            Divider()
            HStack(spacing: 12) {
                FlowLayout(spacing: 12) {
                    key(t("traffic.tone.up"), .up)
                    key(t("traffic.tone.partial"), .warn)
                    key(t("traffic.tone.down"), .down)
                    key("TCP", .series[0])
                }
                Button {
                    withAnimation { zoom = zoom == whole ? 0.85 : whole }
                } label: {
                    Image(systemName: zoom == whole ? "plus.magnifyingglass" : "arrow.down.right.and.arrow.up.left").frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(t(zoom == whole ? "traffic.zoom_in" : "traffic.zoom_fit"))
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        }
        .card(0)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: shape, initial: true) {
            placed = Placed(nodes.map { ($0.id, $0.ns) }, edges.map { ($0.id, $0.from, $0.to) })
        }
    }

    /// 展开着的组，点一下收回去。
    @ViewBuilder
    private var opened: some View {
        let open = argus.look.opened.sorted()
        if !open.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(open, id: \.self) { name in
                    Button { argus.look.opened.remove(name) } label: {
                        Label(name, systemImage: "minus").font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .accessibilityLabel(t("traffic.fold.close", ["name": name]))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            Divider()
        }
    }

    /// 归并的组点开看里面；别的进详情。
    @ViewBuilder
    private func door(_ ids: [String], _ page: Page, @ViewBuilder _ label: () -> some View) -> some View {
        let groups = ids.filter { $0.hasPrefix(Sift.group) }.map { String($0.dropFirst(Sift.group.count)) }
        if groups.isEmpty {
            NavigationLink(value: page, label: label)
        } else {
            Button { argus.look.opened.formUnion(groups) } label: { label() }
        }
    }

    /// 界面测试要等画面静下来才肯动手，点就停在原处。
    private static var posing: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["ARGUS_KEY"] != nil
        #else
        false
        #endif
    }

    private func busiest(_ p: Placed) -> CGFloat { nodes.max { $0.rpsOut < $1.rpsOut }.flatMap { p.nodes[$0.id]?.y } ?? 0 }

    private var whole: CGFloat { max(0.3, min(1, room / max(1, placed?.size.width ?? 1))) }

    private func key(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 14, height: 3)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sheet(_ p: Placed) -> some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || Self.posing)) { time in
                Canvas { g, _ in draw(p, &g, still ? nil : time.date.timeIntervalSinceReferenceDate) }
            }
            .accessibilityHidden(true)
            ForEach(edges) { e in
                if let at = p.labels[e.id] {
                    door([e.from, e.to], .edge(e.from, e.to, span)) {
                        Text(e.text(label)).font(.system(size: 11, weight: e.health == .down ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(e.health == .down ? Color.down : .primary)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color(0xFFFFFF, 0x1B1D26).opacity(0.88), in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle().inset(by: -7))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .position(at)
                    .accessibilityLabel(t("traffic.line", ["a": name(e.from), "b": name(e.to), "v": e.text(label)]))
                }
            }
            ForEach(nodes) { n in
                if let at = p.nodes[n.id] {
                    door([n.id], .node(n.id, span)) { box(n) }.buttonStyle(.plain).position(at)
                }
            }
        }
    }

    private func name(_ id: String) -> String { nodes.first { $0.id == id }?.title ?? id }

    private func box(_ n: FlowNode) -> some View {
        let solid = ["workload", "site", "group"].contains(n.kind)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Dot(color: n.judged?.color ?? .secondary.opacity(0.5))
                Text(n.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
            }
            Text([n.members.map { t("traffic.fold.members", ["n": String($0), "v": ""]).replacing(#/[ ·]+$/#, with: "") } ?? n.ns, n.under].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(width: Placed.node.width, height: Placed.node.height, alignment: .leading)
        .background(Color(0xFFFFFF, 0x1B1D26), in: shape)
        // 组是叠着的一摞
        .background { if n.members != nil { shape.fill(Color(0xDCE6F7, 0x2C3650)).offset(x: 4, y: 4) } }
        .overlay { shape.strokeBorder(Color.primary.opacity(0.16), style: .init(lineWidth: 1, dash: solid ? [] : [4, 3])) }
        .contentShape(shape)
    }

    private func draw(_ p: Placed, _ g: inout GraphicsContext, _ time: Double?) {
        let most = max(1e-9, edges.map(\.rps).max() ?? 0), heavy = max(1e-9, edges.map(\.bytes).max() ?? 0)
        for e in edges {
            guard let points = p.edges[e.id], let end = points.last, points.count > 1 else { continue }
            let much = e.plain ? (e.bytes / heavy).squareRoot() * 0.6 : (e.rps / most).squareRoot()
            let path = Placed.path(points)
            g.stroke(path, with: .color(e.color.opacity(0.5)), style: .init(lineWidth: 1.5 + much * 2.5, lineCap: .round))
            let way: CGFloat = end.x > points[points.count - 2].x ? 1 : -1
            var tip = Path()
            tip.addLines([end, .init(x: end.x - 8 * way, y: end.y - 4), .init(x: end.x - 8 * way, y: end.y + 4)])
            g.fill(tip, with: .color(e.color))
            guard let time else { continue }
            // 越慢的线，点走得越慢：0 毫秒 2 秒走完，1 秒以上 6 秒；出错的那部分是红点
            let lasts = 2 + 4 * min(1, log10(1 + (e.p95 ?? 60)) / 3)
            let dots = 1 + Int((much * 3).rounded())
            let red = e.failing > 0 ? max(1, Int((e.failing * Double(dots)).rounded())) : 0
            let legs = points.count - 1
            for i in 0..<dots {
                let k = (time / lasts + Double(i) / Double(dots)).truncatingRemainder(dividingBy: 1) * Double(legs)
                let leg = min(legs - 1, Int(k))
                let at = Placed.along(points[leg], points[leg + 1], k - Double(leg))
                g.fill(Path(ellipseIn: .init(x: at.x - 3, y: at.y - 3, width: 6, height: 6)), with: .color(i < red ? .down : e.color))
            }
        }
    }
}
