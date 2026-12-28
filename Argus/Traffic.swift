// 流量：谁在找谁。上面是图（流向、星系，或请求来处的地球），下面是同一份数据的列表，再下面是这段时间没有流量的工作负载；每一样都点得进去。
// 图上一个点、一条线的详情在 FlowView。

import SwiftUI

enum FlowSpan: String, CaseIterable {
    case m5 = "5m", h1 = "1h", h6 = "6h", d1 = "1d", d7 = "7d", d30 = "30d"
    /// 图没有留三十天那么久，只有地球有。
    static let flow = allCases.filter { $0 != .d30 }
}

struct SpanPicker: View {
    @Binding var span: FlowSpan
    var all = FlowSpan.flow
    var body: some View {
        Picker(t("range.label"), selection: $span) {
            ForEach(all, id: \.self) { Text(t("traffic.span.\($0.rawValue)")).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

// MARK: - 点与线怎么说

extension FlowNode {
    /// Istio 自己的几个特别名字换成人话。
    var title: String {
        if name != original { return name }
        if kind == "unknown" { return t("traffic.unknown") }
        if kind == "visitors" { return t("traffic.visitors") }
        return switch name {
        case "PassthroughCluster": t("traffic.passthrough")
        case "BlackHoleCluster": t("traffic.blackhole")
        default: name
        }
    }
    /// 有好坏可说的点：工作负载与 nginx 的站点。
    var judged: Service.Health? { ["workload", "site", "group"].contains(kind) ? health : nil }
    /// 出错多了就只说出错，多少次写在线上。
    var under: String {
        if rpsIn > 0 { return failedIn / rpsIn >= 0.01 ? t("traffic.err", ["v": Say.errors(failedIn / rpsIn)]) : Say.rate(rpsIn) }
        if bytesIn > 0 { return Say.speed(bytesIn) }
        return rpsOut > 0 ? t("traffic.sends", ["v": Say.rate(rpsOut)]) : Say.speed(bytesOut)
    }
}

extension FlowEdge {
    /// 纯 TCP 没有请求可数。
    var plain: Bool { rps == 0 }
    /// 与后端同一条线：一成是坏了，百分之一是有异样。
    var health: Service.Health { failing >= 0.1 ? .down : failing >= 0.01 ? .partial : .up }
    var color: Color { plain ? .series[0] : health.color }
    var amount: String { plain ? Say.speed(bytes) : Say.rate(rps) }

    enum Label: String, CaseIterable { case rate, latency, errors, bytes }
    func text(_ label: Label) -> String {
        switch label {
        case .latency where !plain: p95.map(Say.ms) ?? "—"
        case .errors where !plain: Say.errors(failing)
        case .bytes: Say.speed(bytes)
        default: amount
        }
    }
}

// MARK: - 流量页

struct TrafficView: View {
    @Environment(Argus.self) private var argus
    @State private var span = FlowSpan.h1
    @State private var label = FlowEdge.Label.rate
    @State private var flow: Flow?
    @State private var origins: Origins?
    @State private var failure: String?

    private var look: FlowLook { argus.look }

    var body: some View {
        Group {
            if let flow, !flow.configured {
                Blank(title: t("traffic.off_title"), text: t("traffic.off_body"), icon: "point.3.connected.trianglepath.dotted")
            } else {
                Room.bars {
                    Picker(t("server.view"), selection: Bindable(look).view) {
                        ForEach(FlowLook.View.allCases, id: \.self) { Text(t("traffic.view.\($0.rawValue)")).tag($0) }
                    }
                    .pickerStyle(.segmented)
        .labelsHidden()
                    SpanPicker(span: $span, all: look.view == .globe ? FlowSpan.allCases : FlowSpan.flow)
                }
                if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down).card() }
                if look.view == .globe, let origins, let flow {
                    // 来处只说得出是谁接待的，所以只剩关于点的三个条件
                    filters(Flow(at: flow.at, configured: true, cluster: flow.cluster, kubernetes: flow.kubernetes, nodes: origins.nodes, edges: []))
                    OriginView(origins: origins, span: span)
                } else if look.view != .globe, let flow {
                    filters(flow)
                    content(flow, Sift.edges(flow.nodes, flow.edges, look.picked))
                } else if failure == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 300) }
            }
        }
        .page()
        .toolbar {
            Menu {
                Picker(t("traffic.label"), selection: $label) {
                    ForEach(FlowEdge.Label.allCases, id: \.self) { Text(t("traffic.show.\($0.rawValue)")).tag($0) }
                }
                Picker(t("traffic.fold.label"), selection: Bindable(look).fold) {
                    Text(t("app.fold_auto")).tag(FlowLook.Fold?.none)
                    ForEach(FlowLook.Fold.allCases, id: \.self) { Text(t("traffic.fold.\($0.rawValue)")).tag(FlowLook.Fold?.some($0)) }
                }
                .onChange(of: look.fold) { look.opened = [] }
            } label: {
                Label(t("traffic.fold.label"), systemImage: "ellipsis")
            }
        }
        .onChange(of: look.view) { if look.view != .globe, span == .d30 { span = .h1 } }
        .task(id: "\(span.rawValue)\(look.view == .globe)") {
            while !Task.isCancelled {
                do {
                    flow = try await argus.api?.get("traffic", ["range": (span == .d30 ? .d7 : span).rawValue])
                    if look.view == .globe { origins = try await argus.api?.get("traffic/origins", ["range": span.rawValue]) }
                    failure = nil
                } catch {
                    if !Task.isCancelled { failure = explain(error) }
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// 一排条件，每个里面可以勾几样；放不下就横着滑。
    private func filters(_ flow: Flow) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if look.filtered {
                    Button { look.picked = [:] } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)).padding(9).background(Room.glass, in: Circle()) }
                        .buttonStyle(.plain).accessibilityLabel(t("traffic.clear"))
                }
                ForEach(look.view == .globe ? FlowPick.nodes : FlowPick.allCases) { k in
                    let on = look.picked[k] ?? []
                    // 勾着、此刻却没有流量的，也列出来，否则去不掉
                    let all = Sift.choices(k, flow) + on.subtracting(Sift.choices(k, flow)).sorted()
                    if all.count > 1 || !on.isEmpty { chip(k, all, on, flow) }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func chip(_ k: FlowPick, _ all: [String], _ on: Set<String>, _ flow: Flow) -> some View {
        Menu {
            ForEach(all, id: \.self) { v in
                Toggle(said(k, v, flow), isOn: .init { on.contains(v) } set: { yes in
                    if yes { look.picked[k, default: []].insert(v) } else { look.picked[k]?.remove(v) }
                })
            }
        } label: {
            HStack(spacing: 5) {
                Text(on.count == 1 ? said(k, on.first ?? "", flow) : t("traffic.pick.\(k.rawValue)"))
                if on.count > 1 { Text(on.count, format: .number).fontWeight(.semibold) }
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline)
            .foregroundStyle(on.isEmpty ? Color.primary : .accentColor)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background(Room.glass, in: Capsule())
            .overlay { Capsule().strokeBorder(on.isEmpty ? Color.primary.opacity(0.1) : .accentColor.opacity(0.6), lineWidth: 1) }
        }
        .bareMenu()
        .menuActionDismissBehavior(.disabled)
    }

    private func said(_ k: FlowPick, _ v: String, _ flow: Flow) -> String {
        switch k {
        case .source, .state: t("traffic.\(k.rawValue).\(v)")
        case .proto: v.uppercased()
        case .svc: flow.nodes.first { $0.id == v }?.title ?? v
        default: v
        }
    }

    @ViewBuilder
    private func content(_ flow: Flow, _ edges: [FlowEdge]) -> some View {
        if edges.isEmpty {
            Text(t(look.filtered ? "traffic.none_match" : "traffic.none")).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120).card()
        } else {
            // 来客不画：每个站点上已经写着来了多少，画出来只是把整张图挤小；列表里仍有
            let drawn = edges.filter { $0.from != "visitors" }
            let ends = Set(drawn.flatMap { [$0.from, $0.to] })
            let shown = flow.nodes.filter { ends.contains($0.id) }
            if look.view == .orbit {
                Galaxy(nodes: shown, edges: drawn, span: span)
            } else {
                // 几个点还看得清，再多就先收成组；人自己选过就听人的
                let by = look.fold ?? (shown.count > 8 ? .ns : FlowLook.Fold.none)
                let folded = Sift.fold(shown, drawn, by, look.opened)
                FlowGraph(nodes: folded.nodes, edges: folded.edges, label: label, span: span)
            }
            Block(title: t("traffic.lines")) {
                Text(t("traffic.sum", ["n": String(edges.count), "v": Say.rate(edges.reduce(0) { $0 + $1.rps })])).font(.caption).foregroundStyle(.secondary)
            } content: {
                EdgeRows(edges: edges.sorted { ($0.failed, $0.rps, $0.bytes) > ($1.failed, $1.rps, $1.bytes) }, nodes: flow.nodes, span: span)
                    .id("\(span.rawValue)\(look.picked)")
            }
        }
        let busy = Set(flow.edges.flatMap { [$0.from, $0.to] })
        let quiet = flow.nodes.filter { !busy.contains($0.id) && Sift.matches($0, look.picked) }.sorted { ($0.health == .up ? 1 : 0, $0.id) < ($1.health == .up ? 1 : 0, $1.id) }
        if !quiet.isEmpty {
            Block(t("traffic.quiet")) {
                Rows(items: quiet) { n in
                    NavigationLink(value: Page.node(n.id, span)) {
                        HStack(spacing: 10) {
                            Dot(color: n.health.color)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(n.title).font(.subheadline.weight(.medium))
                                Text(([n.ns] + (n.ready.map { [$0] } ?? [])).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Chevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if flow.cluster, !flow.kubernetes { Text(t("traffic.no_k8s")).font(.caption).foregroundStyle(.secondary) }
    }
}

extension FlowNode {
    var ready: String? { replicas.map { t("traffic.ready", ["a": String($0[0]), "b": String($0[1])]) } }
}

/// 连线的列表：图的文字版，手机上比图好读。
struct EdgeRows: View {
    var edges: [FlowEdge]
    var nodes: [FlowNode]
    var span: FlowSpan
    /// 只写对面那一端（工作负载的详情里，这一端就是它自己）。
    var side: KeyPath<FlowEdge, String>?

    var body: some View {
        Rows(items: edges) { e in
            NavigationLink(value: Page.edge(e.from, e.to, span)) {
                HStack(spacing: 10) {
                    Dot(color: e.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(side.map { name(e[keyPath: $0]) } ?? "\(name(e.from)) → \(name(e.to))").font(.subheadline.weight(.medium))
                        Text(sub(e)).font(.caption).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(e.amount).font(.subheadline.weight(.semibold))
                        if e.failed > 0 { Text(t("traffic.err", ["v": Say.errors(e.failing)])).font(.caption).foregroundStyle(Color.down) }
                    }
                    .monospacedDigit()
                    Chevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func node(_ id: String) -> FlowNode? { nodes.first { $0.id == id } }
    private func name(_ id: String) -> String { node(id)?.title ?? id }
    private func sub(_ e: FlowEdge) -> String {
        [
            side.flatMap { node(e[keyPath: $0])?.ns } ?? "",
            e.protocols.joined(separator: " + ").uppercased(),
            e.p95.map { "p95 " + Say.ms($0) } ?? "",
            e.refused > 0 && e.rps > 0 ? "4xx " + Say.errors(e.refused / e.rps) : "",
        ].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - 一个点、一条线

struct FlowView: View {
    enum Of { case node(String), edge(String, String) }
    @Environment(Argus.self) private var argus
    var of: Of
    @State var span: FlowSpan
    @State private var node: NodeDetail?
    @State private var edge: EdgeDetail?
    @State private var failure: String?
    @State private var naming = false
    @State private var turn = 0

    private var curve: FlowCurve? { node?.curve ?? edge?.curve }
    private var title: String {
        if let edge { return "\(edge.from.title) → \(edge.to.title)" }
        if let node { return node.node.title }
        if case .node(let id) = of { return String(id.split(separator: "/").last ?? "") }
        return t("traffic.lines")
    }
    private var health: Service.Health? { edge.map { $0.edge.flatMap { $0.plain ? nil : $0.health } } ?? node?.node.judged }

    var body: some View {
        Group {
            SpanPicker(span: $span)
            if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down).card() }
            if let curve {
                Facts(facts: facts)
                if let id = node?.node.server {
                    NavigationLink(value: Page.server(id)) {
                        HStack {
                            Text(argus.serverName(id)).font(.subheadline.weight(.medium))
                            Spacer()
                            Chevron()
                        }
                        .card(14)
                    }
                    .buttonStyle(.plain)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], spacing: 12) { charts(curve) }
                codes
                if let node { around(node) }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .page()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let health {
                HStack(spacing: 6) {
                    Dot(color: health.color)
                    Text(t("traffic.health.\(health.rawValue)")).font(.subheadline)
                }
                .padding(.horizontal, 4)
            }
            if let n = node?.node {
                Menu {
                    Button(t("alias.title"), systemImage: "pencil") { naming = true }
                    Button(t("traffic.orbit.open"), systemImage: "circle.hexagongrid") { argus.show(n.id, as: .orbit) }
                    Button(t("traffic.only"), systemImage: "line.3.horizontal.decrease") { argus.show(n.id, as: .flow) }
                } label: {
                    Label(t("form.edit"), systemImage: "ellipsis")
                }
            }
        }
        .sheet(isPresented: $naming) {
            if let n = node?.node { AliasForm(thing: n.id, original: n.original, alias: n.name == n.original ? "" : n.name) { turn += 1 } }
        }
        .task(id: "\(span.rawValue)\(turn)") {
            while !Task.isCancelled {
                do {
                    switch of {
                    case .node(let id): node = try await argus.api?.get("traffic/node", ["id": id, "range": span.rawValue])
                    case .edge(let a, let b): edge = try await argus.api?.get("traffic/edge", ["from": a, "to": b, "range": span.rawValue])
                    }
                    failure = nil
                } catch {
                    if !Task.isCancelled { failure = explain(error) }
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var facts: [(String, String)] {
        var out: [(String, String)] = []
        func add(_ k: String, _ v: String?) { if let v, !v.isEmpty { out.append((t("traffic.fact.\(k)"), v)) } }
        if let e = edge?.edge {
            if !e.plain {
                add("rate", Say.rate(e.rps))
                add("errors", Say.errors(e.failing))
            }
            if e.p50 != nil { add("latency", [e.p50, e.p95, e.p99].map { $0.map(Say.ms) ?? "—" }.joined(separator: " / ")) }
            add("bytes", Say.speed(e.bytes))
            add("protocol", ([e.protocols.joined(separator: " + ").uppercased()] + (e.secure.map { [t($0 ? "traffic.mtls" : "traffic.plain")] } ?? [])).joined(separator: " · "))
        }
        if let d = node {
            let n = d.node
            if n.server == nil { add("namespace", n.ns) }
            if n.kind != "workload" { add("kind", t("traffic.kind.\(n.kind)")) }
            add("replicas", n.ready)
            if n.rpsIn > 0 {
                add("rate", Say.rate(n.rpsIn))
                add("errors", Say.errors(n.failedIn / n.rpsIn))
            }
            if n.rpsOut > 0 { add("sends", Say.rate(n.rpsOut)) }
            add("sidecar", n.meshed.map { t($0 ? "traffic.yes" : "traffic.no") })
            add("image", Set(d.pods.flatMap(\.images)).map {
                $0.replacing(#/^docker\.io\/(library\/)?/#, with: "").replacing(#/@sha256:(\w{12}).*/#) { "@\($0.output.1)" }
            }.sorted().joined(separator: ", "))
        }
        return out
    }

    @ViewBuilder
    private func charts(_ c: FlowCurve) -> some View {
        let p = c.points
        let last = p.last
        let most = p.map { $0.ok + $0.refused + $0.failed }.max() ?? 0
        if let last, most > 0 {
            // 一张图里用同一个单位，刻度与读数才对得上
            let say = { (v: Double) in Say.rate(v, like: most) }
            chart(t(node?.inward == false ? "traffic.chart.sent" : "traffic.chart.rate"), say(last.ok + last.refused + last.failed),
                  [line(t("traffic.code.ok"), 0) { $0.ok }]
                      + (p.contains { $0.refused > 0 } ? [line("4xx", 3) { $0.refused }] : [])
                      + (p.contains { $0.failed > 0 } ? [line(t("traffic.code.failed"), 7) { $0.failed }] : []), say)
            if let p95 = p.last(where: { $0.p95 != nil })?.p95 {
                chart(t("traffic.chart.latency"), "p95 " + Say.ms(p95), [line("p50", 0) { $0.p50 }, line("p95", 1) { $0.p95 }, line("p99", 6) { $0.p99 }], Say.ms)
            }
        }
        if let last { chart(t("traffic.chart.bytes"), Say.speed(last.bytes), [line(t("traffic.chart.bytes"), 0) { $0.bytes }], Say.speed) }
        if let u = node?.usage {
            if !u.cpu.isEmpty { chart("CPU", Self.cores(total(u.cpu, c)), pods(u.cpu), Self.cores, sub: t("traffic.cores")) }
            if !u.mem.isEmpty { chart(t("metric.memory"), Say.bytes(total(u.mem, c)), pods(u.mem), Say.bytes) }
        }
    }

    private func line(_ name: String, _ color: Int, _ of: (FlowCurve.Point) -> Double?) -> Line {
        Line(name: name, color: .series[color], points: (curve?.points ?? []).map { ($0.at, of($0)) })
    }
    private func chart(_ title: String, _ now: String, _ lines: [Line], _ say: @escaping (Double) -> String, sub: String = "") -> Curve {
        let c = curve!
        return Curve(title: title, now: now, sub: sub, lines: lines, from: c.from, to: c.to, step: c.step, say: say)
    }
    /// 发过几次版就有几个旧 Pod；只画最近还活着的八个。
    private func pods(_ rows: [NodeDetail.PodLine]) -> [Line] {
        rows.sorted { ($0.points.last?[0] ?? 0) > ($1.points.last?[0] ?? 0) }.prefix(8).enumerated().map { i, r in
            Line(name: r.pod, color: .series[i], points: r.points.map { ($0[0], $0[1]) })
        }
    }
    private func total(_ rows: [NodeDetail.PodLine], _ c: FlowCurve) -> Double {
        rows.compactMap(\.points.last).filter { $0[0] >= c.to - c.step }.reduce(0) { $0 + $1[1] }
    }
    static func cores(_ v: Double) -> String {
        v < 1 ? String(format: v < 0.01 && v > 0 ? "%.1fm" : "%.0fm", v * 1000) : String(format: "%.2f", v)
    }

    // MARK: 状态码、谁找它、它找谁、Pod

    @ViewBuilder
    private var codes: some View {
        let id = node?.node.id
        let inbound = (node?.edges ?? []).filter { $0.to == id }
        let list = edge.map { $0.edge.map { [$0] } ?? [] } ?? (inbound.isEmpty ? node?.edges ?? [] : inbound)
        let all = list.reduce(into: [String: Double]()) { $0.merge($1.codes, uniquingKeysWith: +) }.sorted { $0.value > $1.value }
        let sum = all.reduce(0) { $0 + $1.value }
        if sum > 0 {
            Block(t("traffic.codes")) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(all, id: \.key) { code, v in
                        let color: Color = code.hasPrefix("4") ? .warn : code.hasPrefix("5") || code == "0" ? .down : .up
                        VStack(spacing: 4) {
                            HStack {
                                Text(code == "0" ? t("traffic.no_answer") : code).fontWeight(.medium)
                                Spacer()
                                Text(Say.rate(v)).foregroundStyle(.secondary)
                                Text(Say.errors(v / sum)).frame(minWidth: 52, alignment: .trailing)
                            }
                            .font(.subheadline).monospacedDigit()
                            GeometryReader { g in Capsule().fill(color).frame(width: max(3, g.size.width * v / sum)) }.frame(height: 4)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .card(14)
            }
        }
    }

    @ViewBuilder
    private func around(_ d: NodeDetail) -> some View {
        let nodes = d.peers + [d.node]
        let inbound = d.edges.filter { $0.to == d.node.id }
        let outbound = d.edges.filter { $0.from == d.node.id }
        if !inbound.isEmpty { Block(t("traffic.inbound")) { EdgeRows(edges: inbound, nodes: nodes, span: span, side: \.from) } }
        if !outbound.isEmpty { Block(t("traffic.outbound")) { EdgeRows(edges: outbound, nodes: nodes, span: span, side: \.to) } }
        if !d.pods.isEmpty {
            Block("Pods") {
                Rows(items: d.pods) { p in
                    HStack(spacing: 10) {
                        Dot(color: p.ready ? .up : .down)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.subheadline.weight(.medium))
                            Text([p.trouble, t("traffic.age", ["span": Say.span(argus.now - p.since)]), p.restarts > 0 ? t("traffic.restarts", count: p.restarts) : "", p.node]
                                .filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(t(p.ready ? "traffic.pod.ready" : "traffic.pod.not_ready")).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
