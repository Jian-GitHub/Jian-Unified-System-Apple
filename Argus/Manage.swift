// 管理：服务器（两种添加方式、编辑、换钥匙、删除）与别名；各种表单共用的外壳也在这里。
// 服务、规则、渠道的表单在 Forms.swift。

import SwiftUI

// MARK: - 表单的外壳

/// 已经写好了人话的失败。
struct Refusal: Error { var text: String }

/// 弹出来的一张表单：左上取消、右上保存；没成就把原因写在最下面，不关。
struct Sheet<Content: View>: View {
    var title: String
    var save = t("common.save")
    var ready = true
    /// 做完就关。
    var work: () async throws -> Void
    @ViewBuilder var content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                content
                if let failure { Section { Text(failure).foregroundStyle(Color.down) } }
            }
            .disabled(busy)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel")) { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button(save, action: go).disabled(!ready) }
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func go() {
        (busy, failure) = (true, nil)
        Task {
            defer { busy = false }
            do {
                try await work()
                dismiss()
            } catch {
                failure = told(error)
            }
        }
    }
}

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

/// 表单最下面那一行红的：问一遍才删。
struct Delete: View {
    var sure: String
    var work: () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    @State private var failure: String?

    var body: some View {
        Section {
            Button(t("form.delete"), role: .destructive) { asking = true }.frame(maxWidth: .infinity)
                .confirmationDialog(sure, isPresented: $asking, titleVisibility: .visible) {
                    Button(t("form.delete_sure"), role: .destructive) {
                        Task { do { try await work(); dismiss() } catch { failure = told(error) } }
                    }
                }
        } footer: {
            if let failure { Text(failure).foregroundStyle(Color.down) }
        }
    }
}

/// 一条要拿到别的机器上去跑的命令。
struct Command: View {
    var text: String
    /// 里面有钥匙的，复制出去一会儿就从剪贴板里消失。
    var secret = false
    @State private var copied = false

    var body: some View {
        Text(text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        HStack {
            Button(t(copied ? "form.copied" : "form.copy"), systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: secret ? [.expirationDate: Date.now + 600] : [:])
                copied = true
            }
            Spacer()
            ShareLink(item: text)
        }
        .buttonStyle(.borderless)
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
            Section { TextField(t("alias.label"), text: $alias) } footer: { Text(t("alias.hint", ["name": original])) }
        }
        .presentationDetents([.medium])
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
    @State private var expires: Date?

    init(server s: Server) {
        server = s
        _draft = State(initialValue: .init(s))
        _alias = State(initialValue: s.name == s.original ? "" : s.name)
        _expires = State(initialValue: s.expiresOn.flatMap(Say.date))
    }

    var body: some View {
        Sheet(title: t("server.edit"), ready: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty) {
            var d = draft
            d.region = d.region.trimmingCharacters(in: .whitespaces).uppercased()
            guard d.region.isEmpty || d.region.count == 2 else { throw Refusal(text: t("server.err.region")) }
            d.expiresOn = expires.map(Say.iso)
            try await argus.write("PUT", "servers/\(server.id)", d)
            try await argus.write("PUT", "alias", ["thing": "server:\(server.id)", "alias": alias])
        } content: {
            Section { Labeled(t("form.name"), $draft.name) }
            Section { Labeled(t("alias.label"), $alias, server.original) } footer: { Text(t("alias.field_hint")) }
            Section {
                Labeled(t("app.region"), $draft.region, "JP").textInputAutocapitalization(.characters).autocorrectionDisabled()
                Labeled(t("app.plan"), $draft.plan, "4C 24G 200G")
                Whole(t("form.sort"), $draft.sort)
            } footer: { Text(t("app.region_hint")) }
            Section {
                Toggle(t("server.fact.expires"), isOn: .init { expires != nil } set: { expires = $0 ? .now : nil })
                if let day = expires {
                    DatePicker(t("server.fact.expires"), selection: .init { day } set: { expires = $0 }, displayedComponents: .date).datePickerStyle(.graphical)
                }
            }
        }
    }
}

/// 左边是名字、右边填值的一行。
struct Labeled: View {
    var name: String
    @Binding var text: String
    var hint: String
    init(_ name: String, _ text: Binding<String>, _ hint: String = "") { (self.name, _text, self.hint) = (name, text, hint) }

    var body: some View {
        LabeledContent(name) { TextField(name, text: $text, prompt: Text(hint)).multilineTextAlignment(.trailing).labelsHidden() }
    }
}

struct Whole: View {
    var name: String
    @Binding var value: Int
    init(_ name: String, _ value: Binding<Int>) { (self.name, _value) = (name, value) }

    var body: some View {
        LabeledContent(name) { TextField(name, value: $value, format: .number.grouping(.never)).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).labelsHidden() }
    }
}

struct RemoveServer: View {
    @Environment(Argus.self) private var argus
    var server: Server

    var body: some View {
        Sheet(title: t("server.remove"), save: t("form.delete")) {
            try await argus.write("DELETE", "servers/\(server.id)")
            argus.paths[.servers] = []
        } content: {
            Section {
                Text(t("server.remove_title", ["name": server.name])).font(.headline)
                Text(t("server.confirm.remove"))
            }
            Section { Command(text: "curl -fsSL \(argus.person?.installUrl ?? "") | sudo sh -s -- --uninstall") } footer: { Text(t("server.uninstall")) }
        }
        .tint(.down)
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
        Section {
            Command(text: "curl -fsSL \(argus.person?.installUrl ?? "") | sudo ARGUS_KEY=\(issued.key)\(nginx ? " ARGUS_NGINX=yes" : "") sh", secret: true)
        } header: { Text(t("server.install_title")) } footer: { Text(t("server.install_once")) }
        Section { Toggle(t("server.install_nginx"), isOn: $nginx) } footer: { Text(t("server.install_nginx_hint")) }
        Section {
            HStack(spacing: 10) {
                if connected { Dot(color: .up) } else { ProgressView() }
                Text(t(connected ? "server.connected" : "server.waiting"))
            }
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
            if let issued { Install(issued: issued) } else { Section { Text(t("server.confirm.rekey")) } }
        }
    }
}

/// 分几步走的表单：右上角的按钮只往前走一步；`next` 空了就是走完了。
struct Steps<Content: View>: View {
    var title: String
    var next: String?
    var ready = true
    var step: () async throws -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                content
                if let failure { Section { Text(failure).foregroundStyle(Color.down).textSelection(.enabled) } }
                if let next {
                    Section {
                        Button {
                            (busy, failure) = (true, nil)
                            Task {
                                defer { busy = false }
                                do { try await step() } catch { failure = told(error) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView() }
                                Text(next)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(!ready)
                    }
                }
            }
            .disabled(busy)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if next == nil {
                    ToolbarItem(placement: .confirmationAction) { Button(t("common.done")) { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel")) { dismiss() }.disabled(busy) }
                }
            }
        }
        .interactiveDismissDisabled(busy)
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
                Section { Label(finished, systemImage: "checkmark.circle.fill").foregroundStyle(Color.up) }
            } else if let issued {
                Install(issued: issued)
            } else {
                Picker(t("add.way"), selection: $way) {
                    Text(t("add.command")).tag(Way.command)
                    Text(verbatim: "SSH").tag(Way.ssh)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear).listRowInsets(.init())
                if way == .command {
                    Section { Labeled(t("form.name"), $name) } footer: { Text(t("app.command_hint")) }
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
        Section {
            Labeled(t("add.f.host"), $ask.host, "203.0.113.7").keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Whole(t("add.f.port"), $ask.port)
            Labeled(t("add.f.user"), $ask.user).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        Section {
            Picker(t("add.f.by"), selection: $byKey) {
                Text(t("add.f.password")).tag(false)
                Text(t("add.f.key")).tag(true)
            }
            if byKey {
                TextField(t("add.f.key"), text: $ask.key, prompt: Text(verbatim: "-----BEGIN OPENSSH PRIVATE KEY-----"), axis: .vertical)
                    .font(.system(.footnote, design: .monospaced)).lineLimit(3...6).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(t("add.f.passphrase"), text: $ask.passphrase)
            } else {
                SecureField(t("add.f.password"), text: $ask.password)
            }
            if ask.user != "root" { SecureField(t("add.f.sudo"), text: $ask.sudo) }
        } footer: { Text(t("add.once")) }
        Section { Labeled(t("app.name_optional"), $ask.name) } footer: { Text(t("add.f.name_hint")) }
        Section { Toggle(t("server.install_nginx"), isOn: $ask.nginx) } footer: { Text(t("server.install_nginx_hint")) }
    }

    @ViewBuilder
    private var trust: some View {
        Section {
            Text(ask.fingerprint).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        } header: { Text(t("add.fingerprint", ["host": ask.host])).textCase(nil) } footer: { Text(t("add.fingerprint_hint")) }
        Section { Command(text: "ssh-keyscan localhost | ssh-keygen -lf -") }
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
