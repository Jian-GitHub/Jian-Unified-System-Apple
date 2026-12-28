// 服务器：四张总数卡、两张一行的服务器卡，与一台服务器的详情（事实、曲线、它探测的服务）。

import SwiftUI

struct ServersView: View {
    enum Only: String, CaseIterable { case all, online, offline }
    enum Order: String, CaseIterable { case `default`, name, cpu, mem, disk, up, down }

    @Environment(Argus.self) private var argus
    @State private var only = Only.all
    @AppStorage("servers.order") private var order = Order.default
    @State private var adding = false
    @State private var task: ServerTask?

    private var shown: [Server] {
        let list = argus.servers.filter { only == .all || $0.online == (only == .online) }
        return switch order {
        case .default: list
        case .name: list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        default: list.sorted { figure($0) > figure($1) }
        }
    }
    private func figure(_ s: Server) -> Double {
        guard let x = s.state else { return -1 }
        return switch order {
        case .mem: s.memory
        case .disk: s.storage
        case .up: x.netOutSpeed
        case .down: x.netInSpeed
        default: x.cpu
        }
    }

    var body: some View {
        Group {
            if argus.snap == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            } else if argus.servers.isEmpty {
                Blank(title: t("overview.empty_title"), text: t("app.empty_servers"), icon: "server.rack")
            } else {
                tiles
                if shown.isEmpty {
                    Text(t(only == .offline ? "overview.none_offline" : "overview.none"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Room.card), spacing: 10)], spacing: 10) {
                    ForEach(shown) { s in
                        NavigationLink(value: Page.server(s.id)) { ServerCard(server: s) }.pressable()
                            .contextMenu { ServerMenu(server: s) { task = $0 } }
                    }
                }
            }
        }
        .page()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    // 摊开放在菜单里；收着的那种，Mac 会在工具栏下面漏出一小块底色
                    Picker(t("overview.sort"), selection: $order) {
                        ForEach(Order.allCases, id: \.self) { Text(t("overview.sorts.\($0.rawValue)")).tag($0) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    Label(t("overview.sort"), systemImage: "arrow.up.arrow.down")
                }
                .menuIndicator(.hidden)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(t("settings.add_server"), systemImage: "plus") { adding = true }.keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { AddServer() }
        .sheet(item: $task) { $0.form }
    }

    private var tiles: some View {
        let all = argus.servers
        let online = all.count { $0.online }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: Room.wide ? 4 : 2), spacing: 10) {
            Tile(title: t("overview.total"), color: .main, n: all.count, chosen: false) { only = .all }
            Tile(title: t("overview.online"), color: .up, n: online, chosen: only == .online) { only = only == .online ? .all : .online }
            Tile(title: t("overview.offline"), color: online < all.count ? .down : .secondary, n: all.count - online, chosen: only == .offline) {
                only = only == .offline ? .all : .offline
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(t("overview.network")).font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("↑ " + Say.speed(all.reduce(0) { $0 + ($1.state?.netOutSpeed ?? 0) }))
                    Text("↓ " + Say.speed(all.reduce(0) { $0 + ($1.state?.netInSpeed ?? 0) }))
                }
                .font(.caption2.weight(.semibold)).monospacedDigit()
                .frame(height: 28)
            }
            .card()
            .accessibilityElement(children: .combine)
        }
    }
}

extension Server {
    var memory: Double { Say.share(state?.mem ?? 0, host?.memTotal ?? 0) }
    var storage: Double { Say.share(state?.disk ?? 0, host?.diskTotal ?? 0) }
    var color: Color { online ? .up : lastSeen > 0 ? .down : .secondary }

    /// 续费只在快到了的时候说。
    var renewal: (text: String, late: Bool)? {
        guard let d = expiresOn.flatMap(Say.date) else { return nil }
        let n = Say.daysUntil(d)
        return n > 30 ? nil : n < 0 ? (t("server.expired"), true) : (t("server.renew_in", count: n), false)
    }
}

struct ServerCard: View {
    @Environment(Argus.self) private var argus
    var server: Server

    var body: some View {
        VStack(alignment: .leading, spacing: Room.wide ? 9 : 7) {
            if Room.wide {
                HStack(spacing: 7) {
                    name
                    Spacer(minLength: 8)
                    about
                }
            } else {
                HStack(spacing: 6) { name }
                HStack(spacing: 5) { about; Spacer(minLength: 0) }.frame(height: 16)
            }
            // 不在线的也按有读数的那样排，只是看不见：同一组卡片一样大
            VStack(alignment: .leading, spacing: 7) { figures(server.state) }.opacity(server.state == nil ? 0 : 1).overlay(alignment: .topLeading) {
                if server.state == nil {
                    Text(server.lastSeen > 0 ? t("server.last_seen", ["ago": Say.span(argus.now - server.lastSeen, long: true)]) : t("server.never_seen"))
                        .font(.caption).foregroundStyle(Color.quiet)
                }
            }
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityHint(t(server.online ? "server.online" : "server.offline"))
    }

    @ViewBuilder
    private var name: some View {
        Dot(color: server.color)
        if Room.wide, !server.region.isEmpty { Flag(code: server.region) }
        Text(server.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
    }

    @ViewBuilder
    private var about: some View {
        if !Room.wide, !server.region.isEmpty { Flag(code: server.region, width: 15).font(.caption) }
        if let r = server.renewal {
            Text(r.text).font(.caption2.weight(.medium)).foregroundStyle(r.late ? Color.alarmText : .ink).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background((r.late ? Color.down : .warn).opacity(0.18), in: .rect(cornerRadius: 5))
        } else if let boot = server.host?.boot, server.state != nil {
            Text(t("server.up_for", ["span": Say.span(argus.now - boot)])).font(.caption2).foregroundStyle(Color.quiet).lineLimit(1)
        }
    }

    @ViewBuilder
    private func figures(_ x: Reading?) -> some View {
        let h = server.host
        HStack(alignment: .top, spacing: Room.wide ? 12 : 8) {
            meter("cpu", x?.cpu ?? 0, h.map(Say.cores))
            meter("mem", server.memory, h.map { Say.size($0.memTotal) })
            meter("disk", server.storage, h.map { Say.size($0.diskTotal) })
            if Room.wide {
                net("up", x?.netOutSpeed, x?.netOut)
                net("down", x?.netInSpeed, x?.netIn)
            }
        }
        if !Room.wide {
            HStack(spacing: 6) {
                Text("↑ " + Say.speed(x?.netOutSpeed ?? 0)).frame(maxWidth: .infinity, alignment: .leading)
                Text("↓ " + Say.speed(x?.netInSpeed ?? 0)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    /// 几核几线程、几 G：Mac 上写在标题旁边，手机上一列太窄，写在进度条下面。
    private func meter(_ name: String, _ v: Double, _ size: String?) -> some View {
        let has = Text(size ?? " ").font(.caption2.weight(Room.wide ? .medium : .regular)).foregroundStyle(Color.quiet).monospacedDigit()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(t("metric.short.\(name)")).font(.caption2).foregroundStyle(Color.quiet)
                if Room.wide { has }
            }
            Text(Say.percent(v, 0)).font(.caption.weight(.semibold)).monospacedDigit()
            Capsule().fill(Color.quiet.opacity(0.22)).frame(height: 3).overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(v > 90 ? Color.down : v > 70 ? .warn : .up).frame(width: max(2, g.size.width * v / 100))
                }
            }
            .padding(.top, Room.wide ? 4 : 0)
            if !Room.wide { has.minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineLimit(1)
    }

    private func net(_ name: String, _ speed: Double?, _ total: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t("metric.short.\(name)")).font(.caption2).foregroundStyle(Color.quiet)
            Text(Say.speed(speed ?? 0)).font(.caption.weight(.semibold))
            Text(Say.bytes(total ?? 0)).font(.caption2).foregroundStyle(Color.quiet)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: 70, alignment: .leading)
    }
}

/// 曲线看多久。
enum Reach: String, CaseIterable {
    case live, day = "1d", week = "7d", month = "30d"
    var seconds: Double {
        switch self {
        case .live: 600
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        }
    }
}

struct ReachPicker: View {
    @Binding var reach: Reach
    var from: [Reach]

    var body: some View {
        Segmented(name: "range.label", value: $reach, all: from.map { ($0, t("range.\($0.rawValue)")) })
    }
}

struct ServerView: View {
    @Environment(Argus.self) private var argus
    var id: Int

    @State private var reach = Reach.live
    @State private var history: History?
    @State private var failure: String?
    /// 实时曲线断过几次；每断一次，重新取一遍补上。
    @State private var missed = 0
    @State private var filling = false
    @State private var task: ServerTask?

    private var server: Server? { argus.servers.first { $0.id == id } }

    var body: some View {
        Group {
            if let s = server {
                Facts(facts: facts(s))
                ReachPicker(reach: $reach, from: Reach.allCases)
                if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down).card() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], spacing: 12) { curves(s) }
                LatencyBlock(query: ["server": String(id)], title: t("network.by_service"), reach: reach == .live ? .day : reach) { line in
                    argus.services.first { $0.id == line.service }?.name ?? "#\(line.service)"
                }
            } else if argus.snap != nil {
                Blank(title: t("server.missing"), text: t("common.not_found"), icon: "questionmark.circle")
            }
        }
        .page()
        .navigationTitle(server?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let s = server {
                HStack(spacing: 6) {
                    Dot(color: s.color)
                    Text(t(s.online ? "server.online" : "server.offline")).font(.subheadline)
                }
                .padding(.horizontal, 4)
                Menu { ServerMenu(server: s) { task = $0 } } label: { Label(t("form.edit"), systemImage: "ellipsis") }
            }
        }
        .sheet(item: $task) { $0.form }
        // 离线的机器没有“实时”可看，先给它最近一天
        .onAppear { if server?.online == false { reach = .day } }
        .task(id: [reach.rawValue, String(missed)]) { await load() }
        .onChange(of: server?.lastSeen) { follow() }
    }

    private func load() async {
        // 历史每 5 分钟才多一个点；实时的之后跟着每一帧往后接
        repeat {
            do {
                let h: History? = try await argus.api?.get("servers/\(id)/history", ["range": reach.rawValue])
                (history, failure) = (h, nil)
            } catch {
                if Task.isCancelled { return }
                failure = explain(error)
            }
            filling = false
            try? await Task.sleep(for: .seconds(300))
        } while !Task.isCancelled
    }

    private func follow() {
        guard reach == .live, let s = server, let r = s.state, let h = history, !filling else { return }
        let next = h.followed(by: .init(
            at: s.lastSeen, cpu: r.cpu, mem: r.mem, swap: r.swap, disk: r.disk, load: r.load.first ?? 0, netIn: r.netInSpeed, netOut: r.netOutSpeed,
            tcp: Double(r.tcp), udp: Double(r.udp), procs: Double(r.procs)))
        if let next {
            history = next
        } else {
            // 补上之前，旧的曲线先留着，不闪空
            filling = true
            missed += 1
        }
    }

    @ViewBuilder
    private func curves(_ s: Server) -> some View {
        let r = s.state
        let h = s.host
        let whole = { (v: Double) in Say.plain(v.rounded()) }
        curve(t("metric.cpu"), r.map { Say.percent($0.cpu) }, r.map { t("server.load", ["v": $0.load.map { String(format: "%.2f", $0) }.joined(separator: " ")]) },
              [(t("metric.cpu"), \.cpu)], 100) { Say.percent($0, 0) }
        curve(t((h?.swapTotal ?? 0) > 0 ? "metric.memory_swap" : "metric.memory"), r.map { _ in Say.percent(s.memory) }, pair(r?.mem, h?.memTotal),
              [(t("metric.memory"), \.mem)] + ((h?.swapTotal ?? 0) > 0 ? [(t("metric.swap"), \.swap)] : []), h.map { max($0.memTotal, $0.swapTotal) }, Say.bytes)
        curve(t("metric.disk"), r.map { _ in Say.percent(s.storage) }, pair(r?.disk, h?.diskTotal), [(t("metric.disk"), \.disk)], h?.diskTotal, Say.bytes)
        curve(t("metric.network"), r.map { "↑ " + Say.speed($0.netOutSpeed) }, r.map { "↓ " + Say.speed($0.netInSpeed) },
              [(t("metric.upload"), \.netOut), (t("metric.download"), \.netIn)], nil, Say.speed)
        curve(t("metric.processes"), r.map { String($0.procs) }, nil, [(t("metric.processes"), \.procs)], nil, whole)
        curve(t("metric.connections"), r.map { "TCP \($0.tcp)" }, r.map { "UDP \($0.udp)" }, [("TCP", \.tcp), ("UDP", \.udp)], nil, whole)
    }

    private func pair(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        return "\(Say.bytes(a)) / \(Say.bytes(b))"
    }

    private func curve(
        _ title: String, _ now: String?, _ sub: String?, _ of: [(String, KeyPath<History.Point, Double>)], _ top: Double?, _ say: @escaping (Double) -> String
    ) -> Curve {
        let points = history?.points ?? []
        let to = max(argus.snap?.now ?? 0, points.last?.at ?? 0)
        let lines = of.enumerated().map { i, x in Line(name: x.0, color: .series[i], points: points.map { ($0.at, $0[keyPath: x.1]) }) }
        return Curve(title: title, now: now ?? "—", sub: sub ?? "", lines: lines, from: to - reach.seconds, to: to, step: history?.step ?? 3, top: top.flatMap { $0 > 0 ? $0 : nil }, say: say)
    }

    private func facts(_ s: Server) -> [(String, String)] {
        let h = s.host
        var out: [(String, String)] = []
        func add(_ k: String, _ v: String?) { if let v, !v.isEmpty { out.append((t("server.fact.\(k)"), v)) } }
        if s.name != s.original { add("original", s.original) }
        if s.online, let b = h?.boot { add("up_for", Say.span(argus.now - b, long: true)) }
        if !s.online, s.lastSeen > 0 { add("seen", Say.moment(s.lastSeen)) }
        add("os", h?.os)
        add("cpu", h.map { [$0.cpu, t("server.cores", count: $0.cores)].filter { !$0.isEmpty }.joined(separator: " · ") })
        add("memory", h.map { Say.bytes($0.memTotal) })
        add("disk", h.map { Say.bytes($0.diskTotal) })
        add("temp", s.state?.temp.map { Say.plain($0) + " °C" })
        add("total_up", s.state.map { Say.bytes($0.netOut) })
        add("total_down", s.state.map { Say.bytes($0.netIn) })
        add("region", s.region.isEmpty ? nil : Say.region(s.region))
        add("plan", s.plan)
        add("expires", s.expiresOn.flatMap(Say.date).map { Say.full($0) + (Say.daysUntil($0) < 0 ? " · " + t("server.expired") : "") })
        add("kernel", h?.kernel)
        add("arch", h?.arch)
        return out
    }
}
