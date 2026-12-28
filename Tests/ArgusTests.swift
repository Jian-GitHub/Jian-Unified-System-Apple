import Foundation
import Testing
@testable import Argus

private final class Here {}

/// 假数据是真后端的回答录下来的：解得开，就说明两边的形状一致。
private func reply<T: Decodable>(_ name: String, as: T.Type = T.self) throws -> T {
    let url = try #require(Bundle(for: Here.self).url(forResource: name, withExtension: "json", subdirectory: "mock"))
    return try Api.decoder.decode(T.self, from: Data(contentsOf: url))
}

@Test func repliesDecode() throws {
    let snap: Snapshot = try reply("snapshot")
    #expect(!snap.servers.isEmpty && !snap.services.isEmpty)
    #expect(snap.servers.contains { $0.host != nil && $0.state != nil })
    for r in Reach.allCases { #expect(try !reply("history-\(r.rawValue)", as: History.self).points.isEmpty) }
    #expect(try !reply("uptime", as: Uptime.self).isEmpty)
    #expect(try !reply("latency", as: Latency.self).series.isEmpty)
    #expect(try !reply("incidents", as: Ledger.self).open.isEmpty)
    #expect(try reply("node", as: NodeDetail.self).usage != nil)
    #expect(try !reply("session", as: Person.self).full.isEmpty)
}

@Test func numbersReadLikeTheWebPanel() {
    #expect(Say.bytes(0) == "0 B")
    #expect(Say.bytes(24 * 1_073_741_824) == "24 GB")
    #expect(Say.bytes(1.5 * 1_073_741_824) == "1.50 GB")
    #expect(Say.speed(953_000) == "953 KB/s")
    #expect(Say.speed(999_900) == "1.00 MB/s")
    #expect(Say.uptime(99_999, 1) == "99.99%")
    #expect(Say.uptime(5, 0) == "100%")
    #expect(Say.errors(0.0001) == "<0.1%")
    #expect(Say.flag("JP") == "🇯🇵" && Say.flag("jp").isEmpty)
    #expect(Say.rate(100).contains("100") && Say.rate(0.2).contains("12"))
}

@Test func gapsAreNotDrawnAcross() {
    let line = Line(name: "a", color: .red, points: [(0, 1), (10, 1), (20, nil), (30, 1), (100, 1)])
    #expect(line.runs(10).map(\.count) == [2, 1, 1])
    #expect(Line.smooth([(0, 1), (1, 1), (2, 1)], 1).allSatisfy { abs($0.value - 1) < 1e-9 })
}

/// 应用放后台再回来：隔得久的一点不能直接接上，否则曲线中间断开、左边越界。
@Test func liveCurveRefillsAfterGap() throws {
    let h: History = try reply("history-live")
    let last = try #require(h.points.last)
    func later(_ s: Double) -> History.Point { var p = last; p.at += s; return p }
    #expect(h.followed(by: later(h.step))?.points.last?.at == last.at + h.step)
    #expect(try #require(h.followed(by: later(h.step))).points.count <= 200)
    #expect(h.followed(by: later(0))?.points.count == h.points.count)
    #expect(h.followed(by: later(120)) == nil)
}

@Test func graphKeepsNodesApart() throws {
    let flow: Flow = try reply("traffic")
    let p = Placed(flow.nodes.map { ($0.id, $0.ns) }, flow.edges.map { ($0.id, $0.from, $0.to) })
    let boxes = flow.nodes.compactMap { p.nodes[$0.id] }.map { CGRect(x: $0.x - 74, y: $0.y - 23, width: 148, height: 46) }
    #expect(boxes.count == flow.nodes.count)
    for (i, a) in boxes.enumerated() {
        #expect(CGRect(origin: .zero, size: p.size).contains(a))
        for b in boxes[(i + 1)...] { #expect(!a.intersects(b)) }
    }
    #expect(p.edges.count == flow.edges.count { $0.from != $0.to })
}

@Test func graphSurvivesLoops() {
    let p = Placed([("a", ""), ("b", ""), ("c", "")], [("1", "a", "b"), ("2", "b", "c"), ("3", "c", "a"), ("4", "a", "a")])
    #expect(p.nodes.count == 3 && p.edges.count == 3)
}

@Test func notificationsOpenTheirPage() throws {
    let argus = Argus()
    argus.open(try #require(URL(string: "argus://services/5")))
    #expect(argus.section == .services && argus.paths[.services] == [.service(5)])
    argus.open(try #require(URL(string: "argus://incidents")))
    #expect(argus.section == .incidents && argus.paths[.incidents] == [])
    argus.open(try #require(URL(string: "https://servers/1")))
    #expect(argus.section == .incidents)
}
