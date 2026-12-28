// 管理：服务器（两种添加方式、编辑、换钥匙、删除）与别名。
// 服务、规则、渠道的表单在 Forms.swift；弹窗的外壳与输入框在 Look.swift。

import SwiftUI

/// 已经写好了人话的失败。
struct Refusal: Error { var text: String }

/// 自己取消的不必说；其余写成一句话。
func told(_ e: Error) -> String? {
    switch e {
    case ApiError.canceled: nil
    case ApiError.locked: t("app.locked")
    case ApiError.refused(400), ApiError.refused(422): t("common.invalid")
    case let r as Refusal: r.text
    default: explain(e)
    }
}

/// 一条要拿到别的机器上去跑的命令。
struct Command: View {
    var text: String
    /// 里面有钥匙的，复制出去一会儿就从剪贴板里消失。
    var secret = false
    var copy = "form.copy"
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.system(size: Room.type - 1.5, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.quiet.opacity(0.12), in: .rect(cornerRadius: 12))
            HStack(spacing: 14) {
                Button(t(copied ? "form.copied" : copy), systemImage: copied ? "checkmark" : "doc.on.doc") {
                    Device.copy(text, secret: secret)
                    copied = true
                }
                ShareLink(item: text).labelStyle(.iconOnly)
            }
            .buttonStyle(.plain).foregroundStyle(Color.azure).font(.system(size: Room.type - 1)).frame(minHeight: Room.tap)
        }
        .onChange(of: text) { copied = false }
    }
}

struct AliasForm: View {
    @Environment(Argus.self) private var argus
    var thing: String
    var original: String
    @State var alias: String
    var done: () -> Void

    var body: some View {
        Sheet(title: t("alias.title")) {
            try await argus.write("PUT", "alias", ["thing": thing, "alias": alias])
            done()
        } content: {
            Field(t("alias.label"), $alias, hint: t("alias.hint", ["name": original]))
        }
    }
}

// MARK: - 服务器

struct ServerDraft: Encodable {
    var name = "", region = "", plan = ""
    var expiresOn: String?
    var sort = 0

    init(name: String) { self.name = name }
    init(_ s: Server) { (name, region, plan, expiresOn, sort) = (s.original, s.region, s.plan, s.expiresOn, s.sort) }

    // 没有到期日要写成 null，不能不写
    enum Key: String, CodingKey { case name, region, plan, expiresOn, sort }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(name, forKey: .name)
        try c.encode(region, forKey: .region)
        try c.encode(plan, forKey: .plan)
        try c.encode(expiresOn, forKey: .expiresOn)
        try c.encode(sort, forKey: .sort)
    }
}

/// 一台服务器能做的事：放在详情页右上角的菜单里，也在管理列表里。
enum ServerTask: Identifiable {
    case edit(Server), rekey(Server), remove(Server)
    var id: String {
        switch self {
        case .edit(let s): "edit\(s.id)"
        case .rekey(let s): "rekey\(s.id)"
        case .remove(let s): "remove\(s.id)"
        }
    }
    @ViewBuilder var form: some View {
        switch self {
        case .edit(let s): ServerForm(server: s)
        case .rekey(let s): RekeyForm(server: s)
        case .remove(let s): RemoveServer(server: s)
        }
    }
}

struct ServerForm: View {
    @Environment(Argus.self) private var argus
    private var server: Server
    @State private var draft: ServerDraft
    @State private var alias: String
    @State private var expires: Ymd

    init(server s: Server) {
        server = s
        _draft = State(initialValue: .init(s))
        _alias = State(initialValue: s.name == s.original ? "" : s.name)
        _expires = State(initialValue: .init(s.expiresOn.flatMap(Say.date)))
    }

    var body: some View {
        Sheet(title: t("server.edit"), ready: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && (expires.blank || expires.date != nil)) {
            var d = draft
            d.region = d.region.trimmingCharacters(in: .whitespaces).uppercased()
            guard d.region.isEmpty || d.region.count == 2 else { throw Refusal(text: t("server.err.region")) }
            d.expiresOn = expires.date.map(Say.iso)
            try await argus.write("PUT", "servers/\(server.id)", d)
            try await argus.write("PUT", "alias", ["thing": "server:\(server.id)", "alias": alias])
        } content: {
            Pair {
                Field(t("form.name"), $draft.name)
                Field(t("alias.label"), $alias, hint: t("alias.field_hint"))
            }
            Pair(always: true) {
                Field(t("app.region"), $draft.region).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Whole(t("form.sort"), $draft.sort)
            }
            Hint(t("app.region_hint")).padding(.leading, Room.inset)
            Field(t("app.plan"), $draft.plan)
            Heading(t("server.fact.expires"))
            DayPick(day: $expires, years: years)
        }
    }

    private var years: [Int] {
        let now = Calendar(identifier: .gregorian).component(.year, from: .now)
        return Array(min(now, expires.y ?? now)...max(now + 10, expires.y ?? now))
    }
}

struct RemoveServer: View {
    @Environment(Argus.self) private var argus
    var server: Server

    var body: some View {
        Sheet(title: t("server.remove_title", ["name": server.name]), save: t("form.delete_sure"), red: true) {
            try await argus.write("DELETE", "servers/\(server.id)")
            argus.paths[.servers] = []
        } content: {
            Text(t("server.confirm.remove"))
            Hint(t("server.uninstall")).padding(.top, 6)
            Command(text: "curl -fsSL \(argus.person?.installUrl ?? "") | sudo sh -s -- --uninstall")
        }
    }
}

/// 有了新钥匙，给出要在那台机器上跑的命令，并等它连上来。
private struct Install: View {
    struct Issued: Decodable { var id: Int; var key: String }
    @Environment(Argus.self) private var argus
    var issued: Issued
    @State private var nginx = false
    @State private var since: Double = .infinity

    private var connected: Bool { (argus.servers.first { $0.id == issued.id }?.lastSeen ?? 0) > since }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("server.install_title"))
            Command(text: "curl -fsSL \(argus.person?.installUrl ?? "") | sudo ARGUS_KEY=\(issued.key)\(nginx ? " ARGUS_NGINX=yes" : "") sh", secret: true)
            Hint(t("server.install_once"))
            Toggle(t("server.install_nginx"), isOn: $nginx)
            Hint(t("server.install_nginx_hint"))
            HStack(spacing: 10) {
                if connected { Dot(color: .up) } else { ProgressView().controlSize(.small) }
                Text(t(connected ? "server.connected" : "server.waiting")).fontWeight(.medium)
            }
            .frame(minHeight: 24)
        }
        .onAppear { since = argus.now }
    }
}

struct RekeyForm: View {
    @Environment(Argus.self) private var argus
    var server: Server
    @State private var issued: Install.Issued?

    var body: some View {
        Steps(title: t("server.rekey"), next: issued == nil ? t("server.rekey_sure") : nil) {
            issued = try await argus.write("POST", "servers/\(server.id)/key")
        } content: {
            if let issued { Install(issued: issued) } else { Text(t("server.confirm.rekey")) }
        }
    }
}

// MARK: - 添加服务器

struct AddServer: View {
    enum Way: String, CaseIterable { case command, ssh }
    private struct Ask: Encodable {
        var host = "", user = "root", name = "", password = "", key = "", passphrase = "", sudo = "", fingerprint = ""
        var port = 22
        var nginx = false
    }
    @Environment(Argus.self) private var argus
    @State private var way = Way.command
    @State private var name = ""
    @State private var issued: Install.Issued?
    @State private var ask = Ask()
    @State private var byKey = false
    @State private var finished: String?

    private var next: String? {
        if issued != nil || finished != nil { return nil }
        return way == .command ? t("app.make_command") : t(ask.fingerprint.isEmpty ? "add.connect" : "add.trust")
    }
    private var ready: Bool {
        way == .command ? !name.trimmingCharacters(in: .whitespaces).isEmpty : !ask.host.isEmpty && !ask.user.isEmpty && !(byKey ? ask.key : ask.password).isEmpty
    }

    var body: some View {
        Steps(title: t("settings.add_server"), next: next, ready: ready) {
            if way == .command {
                issued = try await argus.write("POST", "servers", ServerDraft(name: name.trimmingCharacters(in: .whitespaces)))
            } else if ask.fingerprint.isEmpty {
                try await look()
            } else {
                try await install()
            }
        } content: {
            if let finished {
                Label(finished, systemImage: "checkmark.circle.fill").foregroundStyle(Color.up)
            } else if let issued {
                Install(issued: issued)
            } else {
                Segmented(name: "add.way", value: $way, all: [(.command, t("add.command")), (.ssh, "SSH")]).padding(.bottom, 4)
                if way == .command {
                    Field(t("form.name"), $name, hint: t("app.command_hint"))
                } else if ask.fingerprint.isEmpty {
                    ssh
                } else {
                    trust
                }
            }
        }
        .onChange(of: way) { ask.fingerprint = "" }
    }

    @ViewBuilder
    private var ssh: some View {
        HStack(alignment: .top, spacing: 12) {
            Field(t("add.f.host"), $ask.host).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Whole(t("add.f.port"), $ask.port).frame(width: 96)
        }
        Pair(always: true) {
            Field(t("add.f.user"), $ask.user).textInputAutocapitalization(.never).autocorrectionDisabled()
            Choice(t("add.f.by"), $byKey, [(false, t("add.f.password")), (true, t("add.f.key"))])
        }
        if byKey {
            Field(t("add.f.key"), $ask.key, lines: 4...6).textInputAutocapitalization(.never)
            Field(t("add.f.passphrase"), $ask.passphrase, secret: true)
        } else {
            Field(t("add.f.password"), $ask.password, secret: true)
        }
        if ask.user != "root" { Field(t("add.f.sudo"), $ask.sudo, secret: true) }
        Field(t("app.name_optional"), $ask.name, hint: t("add.f.name_hint"))
        Toggle(t("server.install_nginx"), isOn: $ask.nginx)
        Hint(t("add.once"))
    }

    @ViewBuilder
    private var trust: some View {
        Text(t("add.fingerprint", ["host": ask.host]))
        Text(ask.fingerprint).font(.system(size: Room.type - 1.5, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.quiet.opacity(0.12), in: .rect(cornerRadius: 12))
        Hint(t("add.fingerprint_hint"))
        Command(text: "ssh-keyscan localhost | ssh-keygen -lf -")
    }

    private struct Answer: Decodable {
        var fingerprint, failed, output, name: String?
        var id: Int?
        func check() throws {
            guard let failed else { return }
            throw Refusal(text: t("add.err.\(failed)") + (failed == "script" ? "\n" + (output ?? "") : ""))
        }
    }

    private func look() async throws {
        struct Look: Encodable { var host: String; var port: Int }
        ask.host = ask.host.trimmingCharacters(in: .whitespaces)
        let a: Answer = try await argus.write("POST", "ssh/look", Look(host: ask.host, port: ask.port))
        try a.check()
        ask.fingerprint = a.fingerprint ?? ""
    }

    private func install() async throws {
        var sent = ask
        // 只交出选中的那一种
        if byKey { sent.password = "" } else { (sent.key, sent.passphrase) = ("", "") }
        let a: Answer = try await argus.write("POST", "ssh/install", sent)
        do { try a.check() } catch {
            // 指纹变了要重新核对一次；其余的回去改改再来
            ask.fingerprint = ""
            throw error
        }
        finished = t(a.id == nil ? "add.upgraded" : "add.installed", ["name": a.name ?? ask.host])
        ask = Ask()
    }
}
