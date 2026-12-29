import CryptoKit
import Foundation
import LocalAuthentication
import SwiftUI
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
    #expect(try !reply("session", as: Person.self).installUrl!.isEmpty)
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
    #expect(Say.flag("JP") == "🇯🇵" && Say.flag("jp").isEmpty && Say.flag("TW").isEmpty)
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

@Test func draftsSpeakTheBackendsNames() throws {
    let rule = try String(decoding: Api.encoder.encode(Rule()), as: UTF8.self)
    #expect(rule.contains("\"for_s\":300"))
    // 没有到期日要写成 null，后端才知道是清掉
    #expect(try String(decoding: Api.encoder.encode(ServerDraft(name: "a")), as: UTF8.self).contains("\"expires_on\":null"))
}

private func testServer(_ id: Int, cpu: Double? = nil) -> Server {
    let reading = cpu.map {
        Reading(cpu: $0, mem: 0, swap: 0, disk: 0, load: [], netIn: 0, netOut: 0, netInSpeed: 0, netOutSpeed: 0,
                tcp: 0, udp: 0, procs: 0)
    }
    return Server(id: id, name: "Server \(id)", original: "Node \(id)", sort: 0, region: "", plan: "", online: cpu != nil,
                  lastSeen: 0, state: reading)
}

@Test func customCardsStartFromTheVisibleSortAndFollowIDs() throws {
    let servers = [testServer(6, cpu: 10), testServer(2), testServer(4, cpu: 70), testServer(8, cpu: 90)]
    let cpu = ServersView.Cards(servers, order: .cpu, only: .all, custom: "2,4,6,8")
    #expect(cpu.saved == "8,4,6,2")
    let saved = try #require(cpu.moving(8, onto: 6))
    #expect(saved == "4,6,8,2")
    #expect(ServersView.Cards(servers, order: .default, only: .all, custom: saved).saved == "6,2,4,8")
    #expect(ServersView.Cards(servers, order: .name, only: .all, custom: saved).saved == "2,4,6,8")
    // 下一帧默认顺序与 CPU 排名都变了，4 改名，8 离开，1 新增。
    var changed = [testServer(1, cpu: 99), testServer(2, cpu: 80), testServer(6, cpu: 50), testServer(4, cpu: 1)]
    changed[3].name = "New alias"
    let restored = ServersView.Cards(changed, order: .custom, only: .all, custom: saved)
    #expect(restored.saved == "4,6,2,1")
    #expect(restored.shown.first?.name == "New alias")
    #expect(restored.shown.first?.state?.cpu == 1)
}

@Test func filteredCardsKeepTheHiddenSlots() {
    let servers = [testServer(1, cpu: 1), testServer(2), testServer(3, cpu: 3), testServer(4), testServer(5, cpu: 5)]
    let online = ServersView.Cards(servers, order: .default, only: .online, custom: "")
    #expect(online.moving(5, onto: 1) == "5,2,1,4,3")
    #expect(online.moving(1, onto: 5) == "3,2,5,4,1")
    #expect(online.moving(2, onto: 5) == nil)
    #expect(online.moving(1, onto: 4) == nil)
    #expect(online.moving(1, onto: 1) == nil)
    #expect(online.moving(99, onto: 3) == nil)
    let offline = ServersView.Cards(servers, order: .custom, only: .offline, custom: "3,2,5,4,1")
    #expect(offline.moving(4, onto: 2) == "3,4,5,2,1")
    #expect(offline.moving(4, by: -1) == "3,4,5,2,1")
    #expect(offline.moving(1, by: 1) == nil)
}

@Test func cardMenuMovesOnePlaceInTheLatestRanking() {
    let before = [testServer(1, cpu: 80), testServer(2, cpu: 50), testServer(3, cpu: 20)]
    let menu = ServersView.Cards(before, order: .cpu, only: .all, custom: "")
    let id = menu.shown[1].id
    #expect(menu.moving(id, by: -1) == "2,1,3")
    let after = [testServer(1, cpu: 20), testServer(2, cpu: 50), testServer(3, cpu: 80)]
    let latest = ServersView.Cards(after, order: .cpu, only: .all, custom: "")
    #expect(latest.moving(id, by: -1) == "2,3,1")
    #expect(latest.moving(id, by: 1) == "3,1,2")
    #expect(latest.moving(3, by: -1) == nil)
    #expect(latest.moving(1, by: 1) == nil)
    #expect(latest.moving(99, by: 1) == nil)
}

@Test func cardFramesKeepOnlyOneCopyOfEachServer() {
    let frame = [testServer(1, cpu: 10), testServer(2), testServer(1, cpu: 90), testServer(2), testServer(3)]
    for order in ServersView.Order.allCases {
        let cards = ServersView.Cards(frame, order: order, only: .all, custom: "3,1,1")
        #expect(cards.shown.count == 3)
        #expect(Set(cards.shown.map(\.id)) == [1, 2, 3])
        #expect(cards.shown.first { $0.id == 1 }?.state?.cpu == 10)
    }
    #expect(ServersView.Cards(frame, order: .custom, only: .all, custom: "3,1,1").saved == "3,1,2")
}

@Test func invalidSavedCardIDsDoNotHideOrDuplicateServers() {
    let cards = ServersView.Cards([testServer(2), testServer(1), testServer(3)], order: .custom, only: .all,
                                  custom: "missing,,99,3,3,0,-1,101")
    #expect(cards.saved == "3,2,1")
    #expect(ServersView.Cards([], order: .custom, only: .all, custom: "3,2,1").shown.isEmpty)
}

@Test func foldingKeepsTheTraffic() throws {
    let flow: Flow = try reply("traffic")
    let (nodes, edges) = Sift.fold(flow.nodes, flow.edges, .ns, [])
    #expect(nodes.count < flow.nodes.count && nodes.contains { ($0.members ?? 0) > 1 })
    #expect(Set(edges.map(\.id)).count == edges.count)
    let ids = Set(nodes.map(\.id))
    #expect(edges.allSatisfy { ids.contains($0.from) && ids.contains($0.to) })
    // 全展开就是原图
    #expect(Sift.fold(flow.nodes, flow.edges, .ns, Set(flow.nodes.map(\.ns))).edges.count == flow.edges.count)
    let shop = Sift.edges(flow.nodes, flow.edges, [.ns: ["shop"]])
    #expect(!shop.isEmpty && shop.count < flow.edges.count)
}

@Test func starsStayInTheSky() throws {
    let flow: Flow = try reply("traffic")
    let size = CGSize(width: 70, height: 40), room = CGSize(width: 340, height: 480)
    let o = Orbits(flow.nodes.map { ($0.id, size) }, flow.edges.map { ($0.from, $0.to) }, in: room)
    #expect(o.spots.count == flow.nodes.count)
    #expect(o.spots.values.allSatisfy { CGRect(origin: .zero, size: room).contains($0) })
}

@Test func originsAddUp() throws {
    let o: Origins = try reply("origins")
    let rows = Origin.sum(o, [:])
    #expect(rows.reduce(0) { $0 + $1.n } == o.hits.reduce(0) { $0 + $1[2] })
    #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.n >= $1.n })
    #expect(rows.filter(\.known).allSatisfy { $0.land.count == 2 })
    // Cloudflare 上的域名：细到城市的并进那座城市，只知道国家的单列一行
    let domains = Origin.sum(o, [.server: ["Cloudflare"]])
    #expect(domains.map(\.n) == [120, 42] && domains.last?.city == "" && domains.last?.land == "NZ")
    #expect(o.cloudflare != nil && o.cloudflare?.problem == nil)
    // 只看一台机器，就只剩它接待的
    let some = Origin.sum(o, [.server: ["Singapore Relay"]])
    #expect(!some.isEmpty && some.count <= rows.count)
    // 国家一行，城市在它下面；每一国的城市加起来正好是它自己
    let lands = Origin.lands(rows)
    #expect(Set(lands.map(\.land.land)).count == lands.count)
    #expect(lands.allSatisfy { x in x.cities.reduce(0) { $0 + $1.n } == x.land.n })
    #expect(lands.reduce(0) { $0 + $1.land.n } == rows.filter(\.known).reduce(0) { $0 + $1.n })
}

@Test func theGlobeKnowsItsWay() {
    let dots = Land.parse("-2NZ1-1\nJP4\n")
    #expect(dots.count == 5 && dots.filter { $0.land == "JP" }.count == 4)
    #expect(Land.dots.count > 4000)
    // 奥克兰与洛杉矶的中间在太平洋上，跨过 180° 经线，不是在非洲
    let (a, b) = (Way(lat: -36.85, lon: 174.76), Way(lat: 34.05, lon: -118.24))
    let mid = Way.center([(a, 1), (b, 1)])
    #expect(mid.lon < -140 && mid.lon > -165)
    #expect(abs(a.angle(a.toward(b, 0.5)) - a.angle(b) / 2) < 1e-9)
    let s = Spin()
    (s.lat, s.lon) = (-36.85, 174.76)
    #expect(s.turn(a).z > 0.999, "朝着哪里，哪里就在正中")
}

/// 与网页 solar.test.ts 使用同一组 UTC 时刻，检查两至、两分和均时差。
@Test func theGlobeFollowsTheSun() throws {
    for (date, lat, lon) in [
        ("2026-02-11T12:00:00Z", -13.92, 3.55),
        ("2026-03-20T12:00:00Z", -0.04, 1.86),
        ("2026-06-21T12:00:00Z", 23.44, 0.46),
        ("2026-09-23T00:00:00Z", 0.01, 178.13),
        ("2026-11-03T12:00:00Z", -15.15, -4.11),
        ("2026-12-21T12:00:00Z", -23.43, -0.49),
    ] {
        let sun = Way.sun(at: try Date(date, strategy: .iso8601))
        #expect(abs(sun.x * sun.x + sun.y * sun.y + sun.z * sun.z - 1) < 1e-12)
        #expect(abs(asin(sun.y) * 180 / .pi - lat) < 0.05)
        #expect(abs(atan2(sun.x, sun.z) * 180 / .pi - lon) < 0.05)
    }

    let noon = try Date("2026-03-20T12:00:00Z", strategy: .iso8601)
    let spin = Spin()
    spin.lat = 0
    for (hours, longitude) in [(-6, 90.0), (0, 0.0), (6, -90.0), (12, -180.0)] {
        let sun = Way.sun(at: noon.addingTimeInterval(Double(hours) * 3600))
        spin.lon = longitude
        #expect(spin.turn(sun).z > 0.99)
        spin.lon += 180
        #expect(spin.turn(sun).z < -0.99)
    }
}

/// 正对太阳时，黄昏只在球缘。转过半圈，圆心应当落入夜面。
@Test func globeShadowMatchesSolarAltitude() {
    for z in [-1.0, -0.998, -0.6, 0, 0.6, 0.998, 1] {
        let a = sqrt(1 - z * z)
        for (t, length) in GlobeNight.steps {
            let path = GlobeNight.shadow(radius: 1000, a: a, b: z, t: t, length: length).cgPath
            for (x, y) in [(0.0, 0.0), (0.5, 0.6), (-0.5, 0.6), (0.8, -0.3), (-0.8, 0.3), (0.999, 0), (-0.999, 0)] {
                let light = a * x + z * sqrt(1 - x * x - y * y)
                guard abs(light - t) > 0.01 else { continue } // 跳过曲线近似误差范围
                let shaded = path.contains(CGPoint(x: 1000 * x, y: 1000 * y), using: .evenOdd)
                #expect(shaded == (light < t))
            }
        }
    }
}

@Test func globeFocusSurvivesClockChanges() {
    let spin = Spin()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    spin.step(now, drift: false, still: false)
    spin.goal = (40, 60)
    spin.step(now - 3600, drift: false, still: false)
    #expect(spin.lat == 18 && spin.lon == 0)
    spin.step(now - 3599, drift: false, still: false)
    #expect(spin.lat > 18 && spin.lat < 40 && spin.lon > 0 && spin.lon < 60)
    spin.step(now - 7200, drift: false, still: true)
    #expect(spin.lat == 40 && spin.lon == 60 && spin.goal == nil)
}

#if os(macOS)
/// 开始说一次，结束说一次；第一次打开不翻旧账，睡醒后只补说还没完的。
@Test func incidentsAreToldOnce() throws {
    let ledger: Ledger = try reply("incidents")
    let open = ledger.open.map(\.id)
    var told = Told()
    #expect(told.hear(ledger).isEmpty)
    #expect(told.hear(ledger).isEmpty)
    told = Told(open: [])
    #expect(Set(told.hear(ledger).map { if case .opened(let id) = $0 { id } else { -1 } }) == Set(open))
    let over = try #require(ledger.past.first)
    told = Told(open: Set(open + [over.id]))
    #expect(told.hear(ledger) == [.closed(over.id)])
}

/// 虚拟机里没有安全隔区，就只在真的 Mac 上验。
@Test(.enabled(if: SecureEnclave.isAvailable)) func secretsOpenOnlyWithTheirName() throws {
    let box = try Keychain.seal("k-1", .privateKeyUsage, "key")
    #expect(!String(decoding: box, as: UTF8.self).contains("k-1"))
    #expect(try Keychain.unseal(box, LAContext(), "key") == "k-1")
    #expect(throws: (any Error).self) { try Keychain.unseal(box, LAContext(), "edit") }
}
#endif

/// 通行密钥：Apollo 的题读得懂，系统的回答写成它认的样子；入口默认藏着。
@MainActor @Test func passkeysSpeakWebAuthn() throws {
    #expect(!Passkey.ready)
    let ask = try Passkey.ask(#"{"publicKey":{"challenge":"-_8","rpId":"account.example.com","userVerification":"required"}}"#)
    #expect(ask.challenge == Data([0xfb, 0xff]) && ask.relyingPartyIdentifier == "account.example.com")
    let out = try Passkey.wrap(id: Data([0xfb, 0xff]), auth: Data([1]), client: Data([2]), signature: Data([3]), user: Data([4]))
    let json = try #require(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
    #expect(json["rawId"] as? String == "-_8" && json["type"] as? String == "public-key")
    #expect(json["response"] as? [String: String] == ["authenticatorData": "AQ", "clientDataJSON": "Ag", "signature": "Aw", "userHandle": "BA"])
}
