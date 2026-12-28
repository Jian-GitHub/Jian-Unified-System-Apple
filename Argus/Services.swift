// 服务：总数卡、带 30 天日条的服务卡，与一项服务的详情（可用率、怎么探测、各探测点此刻看到什么、延迟曲线）。

import SwiftUI

struct ServicesView: View {
    enum Only { case all, up, trouble }
    @Environment(Argus.self) private var argus
    @State private var only = Only.all
    /// 从哪里探测：服务器的编号，0 是面板自己；空的是不挑。
    @State private var from: Set<Int> = []
    @State private var days: Uptime = [:]
    @State private var adding = false
    @State private var editing: Service?

    private var near: [Service] { from.isEmpty ? argus.services : argus.services.filter { !from.isDisjoint(with: $0.eyesFrom) } }
    private var spots: [(id: Int, name: String)] {
        let used = Set(argus.services.flatMap(\.eyesFrom)).union(from)
        return ([(0, t("service.panel"))] + argus.servers.map { ($0.id, $0.name) }).filter { used.contains($0.0) }
    }
    private var shown: [Service] {
        near.filter { only == .all || $0.troubled == (only == .trouble) }.sorted { $0.troubled && !$1.troubled }
    }

    var body: some View {
        Group {
            if argus.snap == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            } else if argus.services.isEmpty {
                Blank(title: t("service.empty_title"), text: t("settings.services_empty"), icon: "checkmark.circle")
            } else {
                let bad = near.count { $0.troubled }
                HStack(spacing: 10) {
                    Tile(title: t("service.count.all"), color: .main, n: near.count, chosen: false) { only = .all }
                    Tile(title: t("service.count.up"), color: .up, n: near.count - bad, chosen: only == .up) { only = only == .up ? .all : .up }
                    Tile(title: t("service.count.trouble"), color: bad > 0 ? .down : .secondary, n: bad, chosen: only == .trouble) {
                        only = only == .trouble ? .all : .trouble
                    }
                }
                if shown.isEmpty {
                    Text(t(only == .trouble ? "service.none_trouble" : "service.none"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Room.service), spacing: 10)], spacing: 10) {
                    ForEach(shown) { s in
                        NavigationLink(value: Page.service(s.id)) { ServiceCard(service: s, days: days[String(s.id)] ?? []) }.pressable()
                            .contextMenu { Button(t("form.edit"), systemImage: "pencil") { editing = s } }
                    }
                }
            }
        }
        .page()
        .toolbar {
            if spots.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Section(t("service.from")) {
                            ForEach(spots, id: \.id) { x in
                                Toggle(x.name, isOn: .init { from.contains(x.id) } set: { on in
                                    if on { from.insert(x.id) } else { from.remove(x.id) }
                                })
                            }
                        }
                        if !from.isEmpty { Button(t("traffic.clear")) { from = [] } }
                    } label: {
                        Label(t("service.from"), systemImage: from.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .menuIndicator(.hidden)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(t("settings.add_service"), systemImage: "plus") { adding = true }.keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { ServiceForm(service: nil) }
        .sheet(item: $editing) { ServiceForm(service: $0) }
        .task { await poll(300) { days = try await argus.uptime() } }
    }
}

/// 每隔一会儿取一次；取不到就等下一次，画面留着上一份。
func poll(_ seconds: Double, _ work: () async throws -> Void) async {
    while !Task.isCancelled {
        try? await work()
        try? await Task.sleep(for: .seconds(seconds))
    }
}

extension Argus {
    func uptime() async throws -> Uptime {
        try await api?.get("services/uptime", ["offset": String(TimeZone.current.secondsFromGMT() / 60)]) ?? [:]
    }
}

extension Service {
    var eyesFrom: [Int] { (panel ? [0] : []) + servers }
    var troubled: Bool { !paused && (health == .down || health == .partial) }
}

/// 最近 `n` 天的总可用率。
func rate(_ days: [[Double]], _ n: Double) -> String? {
    let (ok, bad) = days.filter { $0[0] < n }.reduce((0.0, 0.0)) { ($0.0 + $1[1], $0.1 + $1[2]) }
    return ok + bad > 0 ? Say.uptime(ok, bad) : nil
}

struct ServiceCard: View {
    var service: Service
    var days: [[Double]]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Dot(color: service.color)
                Text(service.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                if Room.wide {
                    Spacer(minLength: 6)
                    HStack(spacing: 7) { figures }.font(.caption).monospacedDigit().lineLimit(1).fixedSize()
                }
            }
            if Room.wide {
                HStack(spacing: 8) {
                    Text(t("service.d30"))
                    DayBars(days: days).frame(height: 8)
                    Text(t("service.today"))
                }
                .font(.caption2).foregroundStyle(Color.quiet).lineLimit(1)
            } else {
                HStack { figures }.font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                DayBars(days: days).frame(height: 9)
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var figures: some View {
        if service.troubled || service.paused || service.health == .waiting {
            Text(service.word).foregroundStyle(service.color)
        } else {
            // 没有延迟可写时也占着这一行，卡片才一样高
            Text(service.kind == "metric" ? " " : service.latencyMs.map(Say.ms) ?? " ").foregroundStyle(Color.quiet)
        }
        if !Room.wide { Spacer(minLength: 4) }
        if let r = rate(days, 30) { Text(r).fontWeight(.semibold) }
    }
}

/// 最近 30 天，一天一格。没有探测的日子是空格，不是 100%。
struct DayBars: View {
    var days: [[Double]]
    var picked: Int?

    var body: some View {
        let by = Dictionary(days.map { (Int($0[0]), $0) }) { a, _ in a }
        HStack(spacing: 1.5) {
            ForEach(0..<30, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5).fill(color(by[29 - i])).opacity(picked == nil || picked == i ? 1 : 0.45)
            }
        }
        .accessibilityHidden(true)
    }

    private func color(_ d: [Double]?) -> Color {
        guard let d else { return .secondary.opacity(0.2) }
        let r = d[1] / max(1, d[1] + d[2])
        return r >= 0.99 ? .up : r >= 0.95 ? .warn : .down
    }
}

struct ServiceView: View {
    @Environment(Argus.self) private var argus
    var id: Int
    @State private var days: [[Double]] = []
    @State private var reach = Reach.day
    @State private var picked: Int?
    @State private var editing = false

    private var service: Service? { argus.services.first { $0.id == id } }

    var body: some View {
        Group {
            if let s = service {
                history(s)
                Facts(facts: facts(s))
                Block(t("service.seen_from")) {
                    if s.eyes.isEmpty {
                        Text(t(s.paused ? "service.paused_body" : "service.waiting_body")).font(.subheadline).foregroundStyle(.secondary).card(14)
                    } else {
                        Rows(items: s.eyes) { e in eye(e, s) }
                    }
                }
                if s.kind != "metric" {
                    ReachPicker(reach: $reach, from: [.day, .week, .month])
                    LatencyBlock(query: ["service": String(id)], title: t("service.latency"), reach: reach) { argus.serverName($0.prober) }
                }
            } else if argus.snap != nil {
                Blank(title: t("service.missing"), text: t("common.not_found"), icon: "questionmark.circle")
            }
        }
        .page()
        .navigationTitle(service?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let s = service {
                HStack(spacing: 6) {
                    Dot(color: s.color)
                    Text(s.word).font(.subheadline)
                }
                .padding(.horizontal, 4)
                Button(t("form.edit")) { editing = true }
            }
        }
        .sheet(isPresented: $editing) { ServiceForm(service: service) }
        .task { await poll(300) { days = try await argus.uptime()[String(id)] ?? [] } }
    }

    private func history(_ s: Service) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ForEach([(1.0, "today"), (7, "d7"), (30, "d30")], id: \.1) { n, k in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rate(days, n) ?? "—").font(.title3.weight(.semibold)).monospacedDigit()
                        Text(t("service.rate.\(k)")).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            GeometryReader { g in
                DayBars(days: days, picked: picked)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { picked = min(29, max(0, Int($0.location.x / g.size.width * 30))) }.onEnded { _ in picked = nil })
                    .onContinuousHover { if case .active(let at) = $0 { picked = min(29, max(0, Int(at.x / g.size.width * 30))) } else { picked = nil } }
            }
            .frame(height: 22)
            HStack {
                Text(t("service.days_ago_30"))
                Spacer()
                Text(t("service.today"))
            }
            .opacity(picked == nil ? 1 : 0)
            .overlay(alignment: .leading) { if let picked { Text(told(29 - picked, s)).foregroundStyle(Color.ink).minimumScaleFactor(0.8) } }
            .lineLimit(1)
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .card(14)
    }

    private func told(_ ago: Int, _ s: Service) -> String {
        let day = Say.day(argus.now - Double(ago) * 86_400)
        guard let d = days.first(where: { Int($0[0]) == ago }) else { return "\(day) · \(t("service.no_data"))" }
        var out = [day, Say.uptime(d[1], d[2])]
        if d[2] > 0 { out.append(t("service.failed_n", count: Int(d[2]))) }
        if s.kind != "metric", d[1] > 0 { out.append(Say.ms(d[3])) }
        return out.joined(separator: " · ")
    }

    private func eye(_ e: Service.Eye, _ s: Service) -> some View {
        let ago = t("service.ago", ["span": Say.span(argus.now - e.at, long: true)])
        return HStack(spacing: 10) {
            Dot(color: e.up ? .up : .down)
            VStack(alignment: .leading, spacing: 2) {
                Text(argus.serverName(e.from)).font(.subheadline.weight(.medium))
                Text(e.up ? ago : "\(e.detail.isEmpty ? t("service.failed") : e.detail) · \(ago)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if s.kind != "metric", e.up {
                Text(Say.ms(e.latencyMs)).font(.subheadline).monospacedDigit()
            } else {
                Text(t(e.up ? "service.state.up" : "service.failed")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func facts(_ s: Service) -> [(String, String)] {
        var out = [
            (t("service.fact.kind"), t("service.kind.\(s.kind)")),
            (t("service.fact.every"), Say.span(Double(s.everyS), long: true)),
            (t("service.fact.target"), s.target),
        ]
        if s.name != s.original { out.insert((t("service.fact.original"), s.original), at: 0) }
        if !s.expect.isEmpty { out.append((t("service.fact.expect"), s.expect)) }
        if let c = s.certDays { out.append((t("service.fact.cert"), c < 0 ? t("service.cert_expired") : t("service.days_left", count: c))) }
        return out
    }
}

/// 延迟曲线：一项服务从各处看，或一台服务器看各项服务。一台不探测别人的服务器没有这一块。
struct LatencyBlock: View {
    @Environment(Argus.self) private var argus
    var query: [String: String]
    var title: String
    var reach: Reach
    var name: (Latency.Line) -> String
    @State private var data: Latency?

    var body: some View {
        // 不用 Group：还空着的 Group 不会去跑下面的 task
        VStack {
            if let data, !data.series.isEmpty || query["service"] != nil {
                let to = argus.snap?.now ?? 0
                Curve(
                    title: title,
                    lines: data.series.enumerated().map { i, l in Line(name: name(l), color: .series[i % 8], points: l.points.map { ($0[0] ?? 0, $0[1]) }) },
                    from: to - reach.seconds, to: to, step: data.step, say: Say.ms)
            }
        }
        .task(id: reach) { await poll(300) { data = try await argus.api?.get("services/latency", query.merging(["range": reach.rawValue]) { a, _ in a }) } }
    }
}
