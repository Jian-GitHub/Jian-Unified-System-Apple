// 管理的列表，与服务、告警规则、通知渠道的表单。表单的外壳在 Manage.swift。

import SwiftUI

// MARK: - 列表

enum Managed: String, CaseIterable, Hashable {
    case servers, services, rules, channels
    var title: String { t(self == .servers || self == .services ? "nav.\(rawValue)" : "settings.\(rawValue)") }
    var icon: String {
        switch self {
        case .servers: "server.rack"
        case .services: "checkmark.circle"
        case .rules: "exclamationmark.triangle"
        case .channels: "paperplane"
        }
    }
}

struct Rule: Codable, Identifiable {
    var id = 0
    var metric = "cpu"
    var above = 90.0
    var forS = 300
    /// 空 = 全部。
    var servers: [Int] = []
    var enabled = true

    static let metrics = ["offline", "cpu", "memory", "disk", "load", "net_in", "net_out", "connections", "temperature"]
    var title: String { metric == "offline" ? t("rule.metric.offline") : "\(t("rule.metric.\(metric)")) > \(Say.plain(above))\(t("rule.unit.\(metric)"))" }
    var held: String { forS == 0 ? t("rule.at_once") : t("rule.for", ["span": Say.span(Double(forS), long: true)]) }
}

struct Channel: Codable, Identifiable {
    var id = 0
    var name = ""
    var kind = "mail"
    var url = "", body = ""
    var enabled = true
}

/// 四种东西各一页：点一行就改，右上角添加。
struct ManageView: View {
    private struct Alerts: Decodable { var rules: [Rule]; var channels: [Channel] }
    private enum Form: Identifiable {
        case addServer, service(Service?), rule(Rule?), channel(Channel?), server(ServerTask)
        var id: String {
            switch self {
            case .addServer: "add"
            case .service(let s): "service\(s?.id ?? 0)"
            case .rule(let r): "rule\(r?.id ?? 0)"
            case .channel(let c): "channel\(c?.id ?? 0)"
            case .server(let x): x.id
            }
        }
    }
    @Environment(Argus.self) private var argus
    var what: Managed
    @State private var alerts: Alerts?
    @State private var form: Form?
    @State private var failure: String?

    var body: some View {
        Group {
            if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down).card() }
            switch what {
            case .servers:
                list(argus.servers, "app.empty_servers") { s in
                    row(s.name, [s.plan, s.host.map { t("settings.agent", ["v": $0.agent]) } ?? t("server.never_seen")], dot: s.color) { form = .server(.edit(s)) }
                        .contextMenu { ServerMenu(server: s) { form = .server($0) } }
                }
            case .services:
                list(argus.services, "settings.services_empty") { s in
                    row(s.name, [t("service.kind.\(s.kind)"), s.target], dot: s.color, badge: s.paused ? "service.state.paused" : s.notify ? nil : "settings.muted") { form = .service(s) }
                }
            case .rules:
                if let alerts {
                    list(alerts.rules, "settings.rules_empty") { r in
                        row(r.title, [r.held, r.servers.isEmpty ? t("rule.scope.all") : r.servers.map(argus.serverName).joined(separator: ", ")], badge: r.enabled ? nil : "settings.disabled") { form = .rule(r) }
                    }
                } else if failure == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
            case .channels:
                if let alerts {
                    list(alerts.channels, "settings.channels_empty") { c in
                        row(c.name, [c.kind == "mail" ? t("channel.mail_sub") : URL(string: c.url)?.host() ?? ""], badge: c.enabled ? nil : "settings.disabled") { open(c) }
                    }
                } else if failure == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
            }
        }
        .page()
        .navigationTitle(what.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(t("settings.add"), systemImage: "plus") {
                form = switch what {
                case .servers: .addServer
                case .services: .service(nil)
                case .rules: .rule(nil)
                case .channels: .channel(nil)
                }
            }
            .keyboardShortcut("n")
            .accessibilityIdentifier("add")
        }
        .sheet(item: $form, onDismiss: { Task { await load() } }) { f in
            switch f {
            case .addServer: AddServer()
            case .server(let x): x.form
            case .service(let s): ServiceForm(service: s)
            case .rule(let r): RuleForm(rule: r)
            case .channel(let c): ChannelForm(channel: c)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard what == .rules || what == .channels else { return }
        do {
            (alerts, failure) = (try await argus.api?.get("alerts"), nil)
        } catch {
            if !Task.isCancelled { failure = explain(error) }
        }
    }

    /// 渠道的完整网址里有别家的令牌，平时只给个大概；要改它，先过面容再取一次完整的。
    private func open(_ c: Channel) {
        Task {
            do {
                let full: Alerts? = try await argus.api?.get("alerts", edit: argus.unlock())
                form = .channel(full?.channels.first { $0.id == c.id } ?? c)
            } catch {
                failure = told(error)
            }
        }
    }

    @ViewBuilder
    private func list<Item: Identifiable>(_ items: [Item], _ empty: String, @ViewBuilder _ row: @escaping (Item) -> some View) -> some View {
        if items.isEmpty { Text(t(empty)).font(.subheadline).foregroundStyle(.secondary).card(14) } else { Rows(items: items, row: row) }
    }

    private func row(_ title: String, _ sub: [String], dot: Color? = nil, badge: String? = nil, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                if let dot { Dot(color: dot) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium))
                    Text(sub.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let badge { Text(t(badge)).font(.caption).foregroundStyle(.secondary) }
                Chevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 编辑、更换密钥、删除：详情页右上角与列表的长按菜单是同一份。
struct ServerMenu: View {
    var server: Server
    var pick: (ServerTask) -> Void

    var body: some View {
        Button(t("form.edit"), systemImage: "pencil") { pick(.edit(server)) }
        Button(t("server.rekey"), systemImage: "key") { pick(.rekey(server)) }
        Divider()
        Button(t("server.remove"), systemImage: "trash", role: .destructive) { pick(.remove(server)) }
    }
}

/// 勾几台服务器。
private struct ServerChecks: View {
    @Environment(Argus.self) private var argus
    @Binding var picked: [Int]

    var body: some View {
        ForEach(argus.servers) { s in
            Toggle(isOn: .init { picked.contains(s.id) } set: { on in
                if on { picked.append(s.id) } else { picked.removeAll { $0 == s.id } }
            }) { Text([Say.flag(s.region), s.name].filter { !$0.isEmpty }.joined(separator: " ")) }
        }
    }
}

// MARK: - 服务

struct ServiceForm: View {
    private struct Draft: Encodable {
        var name = "", kind = "http", target = "", expect = ""
        var everyS = 60, timeoutS = 10, tolerance = 3, sort = 0
        var panel = true, notify = true, paused = false
        var servers: [Int] = []
    }
    @Environment(Argus.self) private var argus
    @Environment(\.dismiss) private var dismiss
    private var service: Service?
    @State private var draft: Draft
    @State private var alias: String

    init(service s: Service?) {
        service = s
        _alias = State(initialValue: s.map { $0.name == $0.original ? "" : $0.name } ?? "")
        _draft = State(initialValue: s.map {
            Draft(name: $0.original, kind: $0.kind, target: $0.target, expect: $0.expect, everyS: $0.everyS, timeoutS: $0.timeoutS, tolerance: $0.tolerance, sort: $0.sort,
                  panel: $0.panel, notify: $0.notify, paused: $0.paused, servers: $0.servers)
        } ?? Draft())
    }

    /// 查指标的只有接着指标库的面板才有，也只能由面板自己去查。
    private var kinds: [String] { ["http", "tcp", "ping"] + (argus.person?.metrics == true || draft.kind == "metric" ? ["metric"] : []) }

    var body: some View {
        Sheet(title: t(service == nil ? "settings.add_service" : "service.edit"), ready: !draft.name.isEmpty && !draft.target.isEmpty) {
            try check()
            var d = draft
            d.target = d.target.trimmingCharacters(in: .whitespacesAndNewlines)
            if d.kind == "metric" { (d.panel, d.servers) = (true, []) }
            if d.kind != "http" { d.expect = "" }
            if let service {
                try await argus.write("PUT", "services/\(service.id)", d)
                try await argus.write("PUT", "alias", ["thing": "service:\(service.id)", "alias": alias])
            } else {
                try await argus.write("POST", "services", d)
            }
        } content: {
            Section {
                Labeled(t("form.name"), $draft.name)
                Picker(t("service.f.kind"), selection: $draft.kind) { ForEach(kinds, id: \.self) { Text(t("service.kind.\($0)")).tag($0) } }
            }
            if let service {
                Section { Labeled(t("alias.label"), $alias, service.original) } footer: { Text(t("alias.field_hint")) }
            }
            Section(t("service.f.target.\(draft.kind)")) {
                TextField(t("service.f.target.\(draft.kind)"), text: $draft.target, axis: .vertical).lineLimit(1...4)
                    .keyboardType(draft.kind == "metric" ? .default : .URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if draft.kind == "http" { TextField(t("service.f.expect"), text: $draft.expect).textInputAutocapitalization(.never).autocorrectionDisabled() }
            }
            if draft.kind != "metric" {
                Section(t("service.seen_from")) {
                    Toggle(t("service.panel"), isOn: $draft.panel)
                    ServerChecks(picked: $draft.servers)
                }
            }
            Section {
                Whole(t("service.f.every"), $draft.everyS)
                Whole(t("service.f.timeout"), $draft.timeoutS)
                Whole(t("service.f.tolerance"), $draft.tolerance)
                Whole(t("form.sort"), $draft.sort)
            }
            Section {
                Toggle(t("service.f.notify"), isOn: $draft.notify)
                Toggle(t("service.f.paused"), isOn: $draft.paused)
            }
            if let service {
                Delete(sure: t("service.confirm_remove")) {
                    try await argus.write("DELETE", "services/\(service.id)")
                    argus.paths[.services] = []
                    dismiss()
                }
            }
        }
    }

    private func check() throws {
        func within(_ v: Int, _ r: ClosedRange<Int>, _ name: String) throws {
            guard r.contains(v) else { throw Refusal(text: "\(t(name))：\(t("form.between", ["a": String(r.lowerBound), "b": String(r.upperBound)]))") }
        }
        let target = draft.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let fine = switch draft.kind {
        case "http": target.contains(#/^https?:\/\/[^\s\/]+/#)
        case "tcp": target.contains(#/^[^\s\/]+:\d{1,5}$/#)
        case "ping": target.contains(#/^[^\s\/]+$/#)
        default: true
        }
        guard fine else { throw Refusal(text: t("service.err.\(draft.kind)")) }
        guard draft.kind == "metric" || draft.panel || !draft.servers.isEmpty else { throw Refusal(text: t("service.err.from")) }
        try within(draft.everyS, 10...86_400, "service.f.every")
        try within(draft.timeoutS, 1...60, "service.f.timeout")
        try within(draft.tolerance, 1...100, "service.f.tolerance")
    }
}

// MARK: - 告警规则

struct RuleForm: View {
    @Environment(Argus.self) private var argus
    @Environment(\.dismiss) private var dismiss
    private var old: Rule?
    @State private var rule: Rule
    @State private var some: Bool

    init(rule r: Rule?) {
        old = r
        _rule = State(initialValue: r ?? Rule())
        _some = State(initialValue: r?.servers.isEmpty == false)
    }

    private var percent: Bool { ["cpu", "memory", "disk"].contains(rule.metric) }
    private var holds: [Int] { Set([0, 30, 60, 120, 300, 600, 1800, 3600, rule.forS]).sorted() }

    var body: some View {
        Sheet(title: t(old == nil ? "settings.add_rule" : "rule.edit")) {
            var r = rule
            if r.metric == "offline" { r.above = 0 }
            if !some { r.servers = [] }
            guard r.metric == "offline" || r.above >= 0 && (!percent || (1...100).contains(r.above)) else {
                throw Refusal(text: percent ? t("form.between", ["a": "1", "b": "100"]) : t("form.number"))
            }
            // 空名单的意思是“全部”，所以选了“指定”就得真的选
            guard !some || !r.servers.isEmpty else { throw Refusal(text: t("rule.err.servers")) }
            try await argus.write(old == nil ? "POST" : "PUT", old.map { "rules/\($0.id)" } ?? "rules", r)
        } content: {
            Section {
                Picker(t("rule.f.metric"), selection: $rule.metric) { ForEach(Rule.metrics, id: \.self) { Text(t("rule.metric.\($0)")).tag($0) } }
                if rule.metric != "offline" {
                    let unit = t("rule.unit.\(rule.metric)").trimmingCharacters(in: .whitespaces)
                    LabeledContent(t("rule.f.above", ["u": unit.isEmpty ? t("rule.no_unit") : unit])) {
                        TextField("", value: $rule.above, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                Picker(t("rule.f.for"), selection: $rule.forS) {
                    ForEach(holds, id: \.self) { Text($0 == 0 ? t("rule.at_once") : Say.span(Double($0), long: true)).tag($0) }
                }
            } footer: { if rule.metric == "load" { Text(t("rule.load_hint")) } }
            Section {
                Picker(t("rule.f.scope"), selection: $some) {
                    Text(t("rule.scope.all")).tag(false)
                    Text(t("rule.scope.some")).tag(true)
                }
                if some { ServerChecks(picked: $rule.servers) }
            }
            Section { Toggle(t("form.enabled"), isOn: $rule.enabled) }
            if let old {
                Delete(sure: old.title) {
                    try await argus.write("DELETE", "rules/\(old.id)")
                    dismiss()
                }
            }
        }
    }
}

// MARK: - 通知渠道

struct ChannelForm: View {
    /// 常见的几家给好模板，填网址就行。
    private static let templates: [(kind: String, name: String, url: String, body: String)] = [
        ("telegram", "Telegram", "https://api.telegram.org/bot<TOKEN>/sendMessage", #"{"chat_id":"<CHAT_ID>","text":"{title}\n{detail}\n{time}"}"#),
        ("bark", "Bark", "https://api.day.app/<KEY>", #"{"title":"{title}","body":"{detail}\n{time}","group":"Argus"}"#),
        ("discord", "Discord", "https://discord.com/api/webhooks/<ID>/<TOKEN>", #"{"content":"**{title}**\n{detail}\n{time}"}"#),
        ("custom", "", "", #"{"title":"{title}","detail":"{detail}","time":"{time}"}"#),
    ]
    @Environment(Argus.self) private var argus
    @Environment(\.dismiss) private var dismiss
    private var old: Channel?
    @State private var channel: Channel
    /// mail，或某个模板的名字；已有的 Webhook 一律当作自定义。
    @State private var kind: String
    @State private var testing = false
    @State private var outcome: (text: String, bad: Bool)?

    init(channel c: Channel?) {
        old = c
        _channel = State(initialValue: c ?? Channel(name: t("channel.kind.mail")))
        _kind = State(initialValue: c.map { $0.kind == "mail" ? "mail" : "custom" } ?? "mail")
    }

    private func label(_ k: String) -> String { Self.templates.first { $0.kind == k && !$0.name.isEmpty }?.name ?? t("channel.kind.\(k)") }

    var body: some View {
        Sheet(title: t(old == nil ? "settings.add_channel" : "channel.edit"), ready: !channel.name.isEmpty) {
            try await save()
        } content: {
            Section {
                if old == nil { Picker(t("channel.f.kind"), selection: $kind) { ForEach(["mail"] + Self.templates.map(\.kind), id: \.self) { Text(label($0)).tag($0) } } }
                Labeled(t("form.name"), $channel.name)
            } footer: { if kind == "mail" { Text(t("channel.mail_hint")) } }
            if kind != "mail" {
                Section(t("channel.f.url")) {
                    TextField("https://", text: $channel.url, axis: .vertical).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    TextField(t("channel.f.body"), text: $channel.body, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced)).lineLimit(3...10).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text(t("channel.f.body")) } footer: { Text(t("channel.f.body_hint", ["list": "{title} {detail} {time}"])) }
            }
            Section { Toggle(t("form.enabled"), isOn: $channel.enabled) }
            if let old {
                Section {
                    Button(t("channel.test"), action: test).frame(maxWidth: .infinity).disabled(testing)
                } footer: { if let outcome { Text(outcome.text).foregroundStyle(outcome.bad ? Color.down : .secondary) } }
                Delete(sure: old.name) {
                    try await argus.write("DELETE", "channels/\(old.id)")
                    dismiss()
                }
            }
        }
        .onChange(of: kind) { was, now in
            // 名字还是上一种的默认名就跟着换；自己起的不动
            if channel.name.isEmpty || channel.name == label(was) { channel.name = label(now) }
            channel.kind = now == "mail" ? "mail" : "webhook"
            let x = Self.templates.first { $0.kind == now }
            (channel.url, channel.body) = (x?.url ?? "", x?.body ?? "")
        }
    }

    private func save() async throws {
        if kind != "mail" {
            let blank = #/<[A-Z_]+>/#
            guard channel.url.contains(#/^https?:\/\/[^\s\/]+/#), !channel.url.contains(blank) else { throw Refusal(text: t("channel.err.url")) }
            guard !channel.body.contains(blank) else { throw Refusal(text: t("channel.err.fill")) }
            // 键盘会自作主张把引号换成弯的
            channel.body = channel.body.replacing("“", with: "\"").replacing("”", with: "\"")
            let sample = channel.body.replacing(#/\{(title|detail|time)\}/#, with: "x")
            guard sample.isEmpty || (try? JSONSerialization.jsonObject(with: Data(sample.utf8))) != nil else { throw Refusal(text: t("channel.err.body")) }
        }
        try await argus.write(old == nil ? "POST" : "PUT", old.map { "channels/\($0.id)" } ?? "channels", channel)
    }

    /// 测的是屏幕上这一份，所以先存再发。
    private func test() {
        struct Outcome: Decodable { var ok: Bool; var error: String? }
        guard let old else { return }
        (testing, outcome) = (true, nil)
        Task {
            defer { testing = false }
            do {
                try await save()
                let o: Outcome = try await argus.write("POST", "channels/\(old.id)/test")
                outcome = o.ok ? (t(kind == "mail" ? "channel.test_mail" : "channel.test_ok"), false) : (t("channel.test_failed", ["e": o.error ?? ""]), true)
            } catch {
                outcome = told(error).map { ($0, true) }
            }
        }
    }
}
