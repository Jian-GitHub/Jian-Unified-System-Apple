// 事件：正在发生的在最前；一件事的详情有事发前后的曲线与告警的阈值。

import SwiftUI

extension Incident {
    var title: String { t(kind == "rule" ? "incident.rule.\(metric)" : "incident.\(kind)") }
    var why: String {
        switch kind {
        case "cert": return value.map { t("server.renew_in", count: Int($0)) } ?? ""
        case "service": return detail
        default:
            guard metric != "offline", let value else { return "" }
            let unit = t("rule.unit.\(metric)")
            return t("incident.over", ["v": Say.plain(value) + unit, "a": Say.plain(above ?? 0) + unit])
        }
    }
    func lasted(_ now: Double) -> String { t("incident.lasted", ["span": Say.span((closedAt ?? now) - openedAt, parts: 2)]) }
}

struct IncidentsView: View {
    @Environment(Argus.self) private var argus
    @State private var ledger: Ledger?
    @State private var failure: String?
    @State private var page = 1
    @AppStorage(Pager.key) private var size = 20

    var body: some View {
        Group {
            if let ledger {
                if ledger.open.isEmpty, ledger.past.isEmpty {
                    Blank(title: t("incident.none_title"), text: t("incident.none_body"), icon: "moon.zzz")
                }
                if !ledger.open.isEmpty { Block(t("incident.open")) { rows(ledger.open) } }
                if !ledger.past.isEmpty { Block(t("incident.past")) {
                    VStack(spacing: 8) {
                        rows(ledger.past, whole: true)
                        Pager(total: ledger.total, page: $page)
                    }
                } }
            } else if let failure {
                Blank(title: t("common.offline_title"), text: failure, icon: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .page()
        .refreshable { await load() }
        // 开合一件事，未结束的数目就会变
        .task(id: [argus.snap?.openIncidents ?? 0, page, size]) { await load() }
    }

    private func rows(_ list: [Incident], whole: Bool = false) -> some View {
        Rows(items: list, whole: whole) { x in
            NavigationLink(value: Page.incident(x.id)) {
                HStack(spacing: 10) {
                    Dot(color: x.closedAt == nil ? .down : .secondary.opacity(0.4))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(x.subject).font(.subheadline.weight(.medium))
                        Text([x.title, x.why].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Say.moment(x.openedAt))
                        Text(x.lasted(argus.now))
                    }
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Chevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func load() async {
        do {
            let got: Ledger? = try await argus.api?.get("incidents", ["page": String(page), "size": String(size)])
            (ledger, failure) = (got, nil)
            // 旧的被清掉、或每页的条数变了，这一页可能已经没有了
            if let got { page = min(page, max(1, (got.total + size - 1) / size)) }
        } catch {
            if !Task.isCancelled { failure = explain(error) }
        }
    }
}

struct IncidentView: View {
    @Environment(Argus.self) private var argus
    var id: Int
    @State private var incident: Incident?
    @State private var curve: (lines: [Line], step: Double)?
    @State private var failure: String?

    var body: some View {
        Group {
            if let x = incident {
                Facts(facts: facts(x))
                if let curve {
                    let (from, to) = frame(x)
                    Curve(title: x.kind == "rule" ? reads(x) : t("service.latency"), lines: curve.lines, from: from, to: to, step: curve.step,
                          mark: x.kind == "rule" ? mark(x) : nil, say: say(x))
                    Text(t(x.kind == "rule" && mark(x) != nil ? "incident.around_mark" : "incident.around")).font(.caption).foregroundStyle(.secondary)
                }
                if let page = subject(x) {
                    NavigationLink(value: page) {
                        HStack {
                            Text(t(x.kind == "rule" ? "incident.open_server" : "incident.open_service")).font(.subheadline.weight(.medium))
                            Spacer()
                            Chevron()
                        }
                        .card(14)
                    }
                    .buttonStyle(.plain)
                }
            } else if let failure {
                Blank(title: t("nav.incidents"), text: failure, icon: "questionmark.circle")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .page()
        .navigationTitle(incident.map { "\($0.subject) · \($0.title)" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func facts(_ x: Incident) -> [(String, String)] {
        var out = [(t("incident.fact.subject"), x.subject), (t("incident.fact.opened"), Say.moment(x.openedAt))]
        out.append((t("incident.fact.closed"), x.closedAt.map(Say.moment) ?? t("incident.ongoing")))
        out.append((t("incident.fact.lasted"), Say.span((x.closedAt ?? argus.now) - x.openedAt, parts: 2)))
        if !x.why.isEmpty { out.append((t("incident.fact.detail"), x.why)) }
        return out
    }

    /// 说的是哪台服务器、哪项服务；已经删掉的没有去处。
    private func subject(_ x: Incident) -> Page? {
        if x.kind == "rule" { return argus.servers.contains { $0.id == x.subjectId } ? .server(x.subjectId) : nil }
        return argus.services.contains { $0.id == x.subjectId } ? .service(x.subjectId) : nil
    }

    /// 前后各留事情本身那么长，至少半小时。
    private func frame(_ x: Incident) -> (Double, Double) {
        let end = x.closedAt ?? argus.now
        let pad = max(1800, min(86_400, end - x.openedAt))
        return (x.openedAt - pad, min(argus.now, end + pad))
    }

    /// 读数怎么画：哪一栏、阈值换成那一栏的单位、怎么写。离线与每核负载没有直接对应的阈值。
    private func reading(_ metric: String) -> KeyPath<History.Point, Double> {
        switch metric {
        case "memory": \.mem
        case "disk": \.disk
        case "load": \.load
        case "net_in": \.netIn
        case "net_out": \.netOut
        case "connections": \.tcp
        default: \.cpu
        }
    }
    /// 离线没有自己的读数，看 CPU 断在哪里。
    private func reads(_ x: Incident) -> String { t(x.metric == "offline" ? "metric.cpu" : "rule.metric.\(x.metric)") }
    private func mark(_ x: Incident) -> Double? {
        guard let above = x.above, let h = argus.servers.first(where: { $0.id == x.subjectId })?.host else { return nil }
        switch x.metric {
        case "cpu", "connections": return above
        case "memory": return h.memTotal * above / 100
        case "disk": return h.diskTotal * above / 100
        case "load": return above * Double(h.cores)
        case "net_in", "net_out": return above * 1_000_000
        default: return nil
        }
    }
    private func say(_ x: Incident) -> (Double) -> String {
        if x.kind != "rule" { return Say.ms }
        switch x.metric {
        case "memory", "disk": return Say.bytes
        case "net_in", "net_out": return Say.speed
        case "load", "connections": return Say.plain
        default: return { Say.percent($0, 0) }
        }
    }

    private func load() async {
        do {
            guard let api = argus.api else { return }
            let x: Incident = try await api.get("incidents/\(id)")
            incident = x
            let age = argus.now - frame(x).0
            guard subject(x) != nil, age < 30 * 86_400, x.metric != "temperature" else { return }
            let range = age < 86_400 ? "1d" : age < 7 * 86_400 ? "7d" : "30d"
            if x.kind == "rule" {
                let h: History = try await api.get("servers/\(x.subjectId)/history", ["range": range])
                curve = ([Line(name: reads(x), color: .series[0], points: h.points.map { ($0.at, $0[keyPath: reading(x.metric)]) })], h.step)
            } else {
                let l: Latency = try await api.get("services/latency", ["service": String(x.subjectId), "range": range])
                curve = (l.series.enumerated().map { i, s in
                    Line(name: argus.serverName(s.prober), color: .series[i % 8], points: s.points.map { ($0[0] ?? 0, $0[1]) })
                }, l.step)
            }
            clip()
        } catch {
            if incident == nil, !Task.isCancelled { failure = explain(error) }
        }
    }

    /// 只留事发前后那一段。
    private func clip() {
        guard let x = incident, var c = curve else { return }
        let (from, to) = frame(x)
        for i in c.lines.indices { c.lines[i].points.removeAll { $0.at < from || $0.at > to } }
        curve = c
    }
}
