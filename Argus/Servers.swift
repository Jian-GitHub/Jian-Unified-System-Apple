// 服务器：四张总数卡、两张一行的服务器卡，与一台服务器的详情（事实、曲线、它探测的服务）。

import SwiftUI
import UniformTypeIdentifiers

/// 只在本进程传递卡片编号，且只认同一个服务器页面发起的拖动。
nonisolated private struct ServerDrag: Codable, Transferable {
    let page: UUID
    let id: Int

    private static let type = UTType(tag: "application/vnd.jianunifiedsystem.argus.server-position+json",
                                     tagClass: .mimeType, conformingTo: .data) ?? .json

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type).visibility(.ownProcess)
    }
}

struct ServersView: View {
    enum Only: String, CaseIterable { case all, online, offline }
    enum Order: String, CaseIterable { case `default`, custom, name, cpu, mem, disk, up, down }

    @Environment(Argus.self) private var argus
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var only = Only.all
    @AppStorage("servers.order") private var order = Order.default
    @AppStorage("servers.custom") private var custom = ""
    @State private var page = UUID()
    @State private var target: Int?
    @State private var adding = false
    @State private var task: ServerTask?

    /// 先排整页，再筛选。隐藏的服务器仍占着原来的位置。
    struct Cards {
        let shown: [Server]
        private let ids: [Int]
        private let slots: [Int]

        init(_ frame: [Server], order: Order, only: Only, custom: String) {
            func figure(_ s: Server) -> Double {
                guard let x = s.state else { return -1 }
                return switch order {
                case .mem: s.memory
                case .disk: s.storage
                case .up: x.netOutSpeed
                case .down: x.netInSpeed
                default: x.cpu
                }
            }
            // 即使异常帧重复发来同一台机器，也只给它一个位置。
            var left: [Int: Server] = [:]
            var servers: [Server] = []
            for s in frame where left[s.id] == nil {
                left[s.id] = s
                servers.append(s)
            }
            let sorted: [Server]
            switch order {
            case .default: sorted = servers
            case .custom:
                // 每张卡片只取一次，已删除的跳过，新来的按后端顺序接在最后。
                let kept = custom.split(separator: ",").compactMap { Int($0) }.compactMap { left.removeValue(forKey: $0) }
                sorted = kept + servers.filter { left[$0.id] != nil }
            case .name: sorted = servers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            default: sorted = servers.sorted { figure($0) > figure($1) }
            }
            ids = sorted.map(\.id)
            slots = sorted.indices.filter { only == .all || sorted[$0].online == (only == .online) }
            shown = slots.map { sorted[$0] }
        }

        var saved: String { ids.map(String.init).joined(separator: ",") }

        /// 菜单打开之后排名可能已变，点击时再找这张卡的邻居。
        func moving(_ id: Int, by step: Int) -> String? {
            guard step == -1 || step == 1, let i = shown.firstIndex(where: { $0.id == id }),
                  shown.indices.contains(i + step) else { return nil }
            return moving(id, onto: shown[i + step].id)
        }

        func moving(_ id: Int, onto target: Int) -> String? {
            var visible = shown.map(\.id)
            guard id != target, let from = visible.firstIndex(of: id), let to = visible.firstIndex(of: target) else { return nil }
            visible.insert(visible.remove(at: from), at: to)
            var result = ids
            for (slot, item) in zip(slots, visible) { result[slot] = item }
            return result.map(String.init).joined(separator: ",")
        }
    }

    private var cards: Cards { Cards(argus.servers, order: order, only: only, custom: custom) }

    var body: some View {
        let list = cards
        Group {
            if argus.snap == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            } else if argus.servers.isEmpty {
                Blank(title: t("overview.empty_title"), text: t("app.empty_servers"), icon: "server.rack")
            } else {
                tiles
                if list.shown.isEmpty {
                    Text(t(only == .offline ? "overview.none_offline" : "overview.none"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Room.card), spacing: 10)], spacing: 10) {
                    ForEach(Array(list.shown.enumerated()), id: \.element.id) { i, s in
                        card(s, at: i, count: list.shown.count)
                    }
                }
            }
        }
        .page()
        .onChange(of: order == .custom ? list.saved : "", initial: true) { _, ids in
            if !ids.isEmpty, ids != custom { custom = ids }
        }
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

    private func card(_ s: Server, at i: Int, count: Int) -> some View {
        NavigationLink(value: Page.server(s.id)) { ServerCard(server: s, movable: count > 1) }.pressable()
            .contextMenu {
                if count > 1 {
                    moves(s.id, at: i, count: count)
                    Divider()
                }
                ServerMenu(server: s) { task = $0 }
            }
            .accessibilityActions { moves(s.id, at: i, count: count) }
            .overlay {
                if target == s.id {
                    RoundedRectangle(cornerRadius: Room.round, style: .continuous)
                        .strokeBorder(Color.azure, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .draggable(ServerDrag(page: page, id: s.id)) {
                Image(systemName: "server.rack").font(.title).foregroundStyle(Color.azure).padding().card()
            }
            .dropDestination(for: ServerDrag.self) { items, _ in
                target = nil
                guard items.count == 1, let item = items.first, item.page == page else { return false }
                return apply(cards.moving(item.id, onto: s.id))
            } isTargeted: { over in
                if over { target = s.id } else if target == s.id { target = nil }
            }
    }

    @ViewBuilder private func moves(_ id: Int, at i: Int, count: Int) -> some View {
        if i > 0 {
            Button(t("overview.move_up"), systemImage: "arrow.up") { apply(cards.moving(id, by: -1)) }
        }
        if i + 1 < count {
            Button(t("overview.move_down"), systemImage: "arrow.down") { apply(cards.moving(id, by: 1)) }
        }
    }

    @discardableResult private func apply(_ ids: String?) -> Bool {
        guard let ids else { return false }
        withAnimation(still ? nil : .snappy(duration: 0.22)) {
            custom = ids
            order = .custom
        }
        return true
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
    @Environment(\.accessibilityReduceMotion) private var still
    var server: Server
    var movable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Room.wide ? 9 : 7) {
            if Room.wide {
                HStack(spacing: 7) {
                    name
                    Spacer(minLength: 8)
                    about
                    grip
                }
            } else {
                HStack(spacing: 6) { name; Spacer(minLength: 0); grip }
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
    private var grip: some View {
        if movable {
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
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
                if server.state != nil {
                    GeometryReader { g in
                        let level = min(100, max(0, v))
                        Capsule().fill(level > 90 ? Color.down : level > 70 ? .warn : .up)
                            .frame(width: min(g.size.width, max(2, g.size.width * level / 100)))
                            .animation(still ? nil : .easeOut(duration: 0.24), value: level)
                    }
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
