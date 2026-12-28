// 流量图的筛选与归并，与网页那一份（src/filter.ts）一致。条件之间是“并且”，一个条件里选几样是“或者”。

import SwiftUI

/// 流量页此刻怎么看。放在 Argus 里，别的页面才能带着条件跳过来。
@Observable
final class FlowLook {
    enum View: String, CaseIterable { case flow, orbit, globe }
    enum Fold: String, CaseIterable { case none, ns, server }

    var view = View.flow
    var picked: [FlowPick: Set<String>] = [:]
    /// 空 = 自己拿主意：点多了才收成组。
    var fold: Fold?
    var opened: Set<String> = []
    /// 星系图里选中的那颗。
    var at: String?
    var depth = 1
    /// 地球上选中的国家。
    var land: String?
    /// 来处的列表里点开了的国家。
    var open: Set<String> = []

    var filtered: Bool { picked.values.contains { !$0.isEmpty } }
}

enum FlowPick: String, CaseIterable, Identifiable {
    case server, ns, svc, source, proto, state
    var id: String { rawValue }

    /// 前三个条件说的是点。站点与端口的 ns 写的是机器，不是命名空间。
    func of(_ n: FlowNode) -> [String] {
        switch self {
        case .server: n.on
        case .ns: n.ns.isEmpty || n.server != nil ? [] : [n.ns]
        case .svc: [n.id]
        default: []
        }
    }
    /// 后三个说的是线。
    func of(_ e: FlowEdge) -> [String] {
        switch self {
        case .source: [e.from == "visitors" || e.from.hasPrefix("web:") ? "nginx" : "mesh"]
        case .proto: e.protocols
        case .state: [e.failing >= 0.01 ? "failing" : "fine"]
        default: []
        }
    }
    static let nodes: [FlowPick] = [.server, .ns, .svc]
    static let lines: [FlowPick] = [.source, .proto, .state]
}

enum Sift {
    static func matches(_ n: FlowNode, _ p: [FlowPick: Set<String>]) -> Bool {
        FlowPick.nodes.allSatisfy { any(p[$0], $0.of(n)) }
    }
    /// 一条线只要有一头合格就留下，看得见它与外面的往来。
    static func edges(_ nodes: [FlowNode], _ edges: [FlowEdge], _ p: [FlowPick: Set<String>]) -> [FlowEdge] {
        let inside = Set(nodes.filter { matches($0, p) }.map(\.id))
        return edges.filter { e in (inside.contains(e.from) || inside.contains(e.to)) && FlowPick.lines.allSatisfy { any(p[$0], $0.of(e)) } }
    }
    private static func any(_ want: Set<String>?, _ have: [String]) -> Bool {
        guard let want, !want.isEmpty else { return true }
        return have.contains(where: want.contains)
    }

    /// 这张图上真的有的几样。
    static func choices(_ k: FlowPick, _ flow: Flow) -> [String] {
        if k == .svc {
            // 没有线的是地球那一份：上面的点都是接待过人的
            let busy = Set(flow.edges.isEmpty ? flow.nodes.map(\.id) : flow.edges.flatMap { [$0.from, $0.to] })
            return flow.nodes.filter { busy.contains($0.id) && $0.kind != "visitors" && $0.kind != "unknown" }.sorted { $0.name < $1.name }.map(\.id)
        }
        return Set(flow.nodes.flatMap(k.of) + flow.edges.flatMap(k.of)).sorted()
    }

    // MARK: 归并

    static let group = "group:"

    /// 把同一组的点收成一个，点开的组照原样画。组里只有一个点就不收：收了反而少说了话。
    static func fold(_ nodes: [FlowNode], _ edges: [FlowEdge], _ by: FlowLook.Fold, _ opened: Set<String>) -> (nodes: [FlowNode], edges: [FlowEdge]) {
        guard by != .none else { return (nodes, edges) }
        func label(_ n: FlowNode) -> String { by == .ns ? n.ns : n.on.joined(separator: " + ") }
        var home: [String: String] = [:]
        var out = nodes.filter { label($0).isEmpty }
        for (name, all) in Dictionary(grouping: nodes.filter { !label($0).isEmpty }, by: label).sorted(by: { $0.key < $1.key }) {
            if opened.contains(name) || all.count == 1 {
                out += all.map { n in
                    var n = n
                    n.ns = name
                    return n
                }
                continue
            }
            var g = all[0]
            for n in all { home[n.id] = group + name }
            (g.id, g.kind, g.name, g.original, g.ns, g.on, g.server, g.replicas, g.meshed) = (group + name, "group", name, name, "", [], nil, nil, nil)
            g.members = all.count
            g.health = all.contains { $0.health == .down } ? .down : all.contains { $0.health == .partial } ? .partial : .up
            (g.rpsIn, g.failedIn, g.rpsOut, g.bytesIn, g.bytesOut) = (0, 0, 0, 0, 0)
            out.append(g)
        }
        var lines: [String: FlowEdge] = [:]
        for e in edges {
            var moved = e
            (moved.from, moved.to) = (home[e.from] ?? e.from, home[e.to] ?? e.to)
            // 组内自己的往来，点开才看得见
            if moved.from == moved.to, home[e.from] != nil { continue }
            lines[moved.id] = lines[moved.id].map { join($0, moved) } ?? moved
            for i in out.indices where out[i].kind == "group" {
                if out[i].id == moved.from { (out[i].rpsOut, out[i].bytesOut) = (out[i].rpsOut + e.rps, out[i].bytesOut + e.bytes) }
                if out[i].id == moved.to { (out[i].rpsIn, out[i].failedIn, out[i].bytesIn) = (out[i].rpsIn + e.rps, out[i].failedIn + e.failed, out[i].bytesIn + e.bytes) }
            }
        }
        return (out, lines.values.sorted { $0.id < $1.id })
    }

    /// 百分位数不能相加，取慢的那条：归并后的线说的是“最慢到多慢”。
    private static func join(_ a: FlowEdge, _ b: FlowEdge) -> FlowEdge {
        func worst(_ x: Double?, _ y: Double?) -> Double? { [x, y].compactMap { $0 }.max() }
        var out = a
        out.protocols = Set(a.protocols + b.protocols).sorted()
        (out.rps, out.refused, out.failed, out.bytes) = (a.rps + b.rps, a.refused + b.refused, a.failed + b.failed, a.bytes + b.bytes)
        out.codes.merge(b.codes, uniquingKeysWith: +)
        (out.p50, out.p95, out.p99) = (worst(a.p50, b.p50), worst(a.p95, b.p95), worst(a.p99, b.p99))
        out.secure = a.secure == b.secure ? a.secure : nil
        return out
    }

    /// 从一个点出发 `depth` 步之内够得着的，两个方向都算。
    static func reach(_ edges: [FlowEdge], _ from: String, _ depth: Int) -> Set<String> {
        var seen: Set<String> = [from]
        for _ in 0..<depth {
            for e in edges.filter({ seen.contains($0.from) != seen.contains($0.to) }) { seen.formUnion([e.from, e.to]) }
        }
        return seen
    }
}
