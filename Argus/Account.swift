// 登录，与添加服务器用的令牌。令牌由 Apollo 发，这里直接和它说话。
// 令牌页打开就看得到列表；生成或删除时才在弹窗里确认一次密码，之后一小时内不再问。姓名、生日、密码这些不归这个应用管。

import AuthenticationServices
import SwiftUI

// MARK: - 登录

struct Welcome: View {
    private enum Box { case email, password }
    private enum Way { case password, passkey, web }
    @Environment(Argus.self) private var argus
    @Environment(\.webAuthenticationSession) private var web
    @Environment(\.authorizationController) private var sheet
    @AppStorage("account.email") private var email = ""
    @State private var password = ""
    /// 正走着哪条路；在网页里登录时，仍可以随时改填密码。
    @State private var way: Way?
    @State private var work: Task<Void, Never>?
    @State private var failure: String?
    /// 刚用密码登录的，账户页一小时内不必再问。
    @State private var opened: Apollo?
    @FocusState private var focus: Box?

    private var ready: Bool { email.contains("@") && !password.isEmpty && way != .password }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 12) {
                        Eye().frame(width: 84, height: 56)
                        Text(verbatim: "Argus").font(.largeTitle.bold())
                        Text(t(argus.expired ? "app.expired" : "app.welcome")).foregroundStyle(Color.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(spacing: 12) {
                        Field(t("app.email"), $email)
                            .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
                        Field(t("app.password"), $password, secret: true)
                            .textContentType(.password)
                            .focused($focus, equals: .password).submitLabel(.go).onSubmit(enter)
                    }
                    VStack(spacing: 14) {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(Color.alarmText).multilineTextAlignment(.center) }
                        Button(action: enter) { Working(text: t("app.sign_in"), busy: way == .password) }.buttonStyle(Boxed(main: true, wide: true)).disabled(!ready)
                        Text(t("app.apollo")).font(.caption).foregroundStyle(Color.quiet)
                    }
                    if Passkey.ready {
                        Button(t("app.passkey")) { act(.passkey) { try await SignIn.go(Passkey.open(sheet)) } }.buttonStyle(.borderless).font(.subheadline).disabled(way != nil)
                    }
                    if way == .web {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(t("app.in_browser")).foregroundStyle(Color.quiet)
                            Button(t("common.cancel"), action: stop).buttonStyle(.borderless)
                        }
                        .font(.subheadline)
                    } else {
                        VStack(spacing: 4) {
                            Button(t("app.other_ways")) { act(.web) { try await SignIn.go(web) } }.buttonStyle(.borderless).font(.subheadline)
                            Text(t("app.opens_browser")).font(.caption).foregroundStyle(Color.quiet)
                        }
                        .disabled(way != nil)
                    }
                }
                .padding(24)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, minHeight: g.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Backdrop())
    }

    private func enter() {
        guard ready else { return }
        focus = nil
        let email = email.trimmingCharacters(in: .whitespaces)
        act(.password) {
            let apollo = try await Apollo.open(email: email, password: password)
            let g = try await SignIn.go(apollo)
            opened = apollo
            return g
        }
    }

    private func stop() {
        work?.cancel()
        (work, way) = (nil, nil)
    }

    private func act(_ by: Way, _ go: @escaping () async throws -> SignIn.Granted) {
        stop()
        (way, failure) = (by, nil)
        work = Task {
            let result: Result<SignIn.Granted, Error>
            do { result = .success(try await go()) } catch { result = .failure(error) }
            // 取消了或换了一条路：晚到的结果不算数
            guard !Task.isCancelled else { return }
            way = nil
            switch result {
            case .success(let g):
                argus.enter(g)
                argus.apollo = opened
                // 趁会话还新鲜，先把令牌的列表备好
                if let opened { Task { _ = try? await Token.load(opened) } }
            case .failure(ASWebAuthenticationSessionError.canceledLogin), .failure(ApiError.canceled): break  // 自己关掉的，不必说
            case .failure(let e): failure = refusal(e)
            }
        }
    }
}

/// 核对密码时没成的原因。
private func refusal(_ e: Error) -> String {
    switch e {
    case ApiError.signedOut: t("app.wrong_password")
    case ApiError.refused(429): t("app.too_many")
    case let r as Refusal: r.text
    default: explain(e)
    }
}

// MARK: - Apollo

/// 账户的会话：确认过一次密码换来的，一小时有效，只在内存里。
struct Apollo {
    var token: String

    static func open(email: String, password: String) async throws -> Apollo {
        struct Opened: Decodable { var token: String }
        let got: Opened = try await Api.run(Api.with(Api.request("account/app/login", at: Api.account), "POST", ["email": email, "password": password]))
        return .init(token: got.token)
    }

    func ask<T: Decodable>(_ path: String, _ body: some Encodable = [String: String]()) async throws -> T {
        try await Api.run(Api.with(Api.request("account/\(path)", key: token, at: Api.account), "POST", body))
    }
    func ask(_ path: String, _ body: some Encodable = [String: String]()) async throws {
        let _: Api.Nothing = try await ask(path, body)
    }
}

// MARK: - 令牌

/// 能在安装时换到机器密钥的那种，Apollo 按作用域分好；令牌本身只在生成时出现一次。
struct Token: Codable, Identifiable {
    struct Day: Codable {
        var year, month, day: Int
        var date: Date? { Calendar(identifier: .gregorian).date(from: .init(year: year, month: month, day: day)) }
    }
    static let argus = 2   // apollo_core::values::Scope::ARGUS
    var id, name, value: String
    var date, expires: Day
    var scope: [Int]
    var shared: Bool { scope != [Self.argus] }

    /// 上次看到的名字与日期，存在这台设备上，打开就有；退出登录就删掉。
    static var kept: [Token]? {
        get { UserDefaults.standard.data(forKey: "tokens").flatMap { try? JSONDecoder().decode([Token].self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "tokens") }
    }

    static func load(_ apollo: Apollo) async throws -> [Token] {
        struct Page: Decodable { var tokens: [Token] }
        var all: [Token] = []
        for n in 1...100 {
            let page: Page = try await apollo.ask("security/GetTenSubsystemTokens", ["page": n, "scope": argus])
            all += page.tokens
            if page.tokens.count < 10 { break }
        }
        kept = all
        return all
    }
}

struct TokensView: View {
    private enum Form: Identifiable {
        case look, add, drop(Token)
        var id: String {
            switch self {
            case .look: "look"
            case .add: "add"
            case .drop(let x): "drop\(x.id)"
            }
        }
    }
    @Environment(Argus.self) private var argus
    @State private var tokens = Token.kept
    @State private var form: Form?

    var body: some View {
        Group {
            Text(t("token.why")).font(.subheadline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            if let live = tokens?.filter({ ($0.expires.date ?? .distantFuture).addingTimeInterval(86_400) > .now }) {
                if live.isEmpty {
                    Text(t("account.no_tokens")).font(.subheadline).foregroundStyle(Color.quiet).card(14)
                } else {
                    Rows(items: live) { x in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.name).font(.subheadline.weight(.medium))
                                Text(([x.date.date.map { t("account.made_on", ["d": Say.full($0)]) }, x.expires.date.map { t("token.until", ["d": Say.full($0)]) }, x.shared ? t("token.shared") : nil] as [String?])
                                    .compactMap(\.self).joined(separator: " · ")).font(.caption).foregroundStyle(Color.quiet)
                            }
                            Spacer()
                            Button(t("form.delete"), systemImage: "trash") { form = .drop(x) }
                                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.quiet).frame(width: Room.tap, height: Room.tap).contentShape(Rectangle())
                                .accessibilityIdentifier("drop")
                        }
                    }
                }
            } else {
                Button { form = .look } label: {
                    HStack {
                        Text(t("token.look")).font(.subheadline.weight(.medium))
                        Spacer()
                        Chevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("look").card(14)
            }
        }
        .page()
        .navigationTitle(Managed.tokens.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(t("settings.add"), systemImage: "plus") { form = .add }.keyboardShortcut("n").accessibilityIdentifier("add")
        }
        .sheet(item: $form) { what in
            switch what {
            case .look: Proven(title: Managed.tokens.title, save: t("account.open"), asking: true) { _ in try await refresh() } content: {}
            case .add: NewToken { Task { try? await refresh() } }
            case .drop(let x):
                Proven(title: t("account.token_drop", ["name": x.name]), save: t("form.delete_sure"), red: true) { apollo in
                    try await apollo.ask("security/RemoveSubsystemToken", ["id": x.id])
                    tokens?.removeAll { $0.id == x.id }
                    Token.kept = tokens
                    Task { try? await refresh() }
                } content: { Text(t(x.shared ? "token.drop_shared" : "token.drop_body")) }
            }
        }
        .task { try? await refresh() }
    }

    /// 有会话才去取新的；没有就留着上次看到的。
    private func refresh() async throws {
        guard let apollo = argus.apollo else { return }
        tokens = try await Token.load(apollo)
    }
}

private struct NewToken: View {
    private struct Ask: Encodable { var name: String; var scope = [Token.argus] }
    private struct Made: Decodable { var token: Token }
    var done: () -> Void
    @State private var name = ""
    @State private var made: Token?

    var body: some View {
        Proven(title: t(made == nil ? "token.new" : "token.made"), save: t("token.make"), ready: !name.trimmingCharacters(in: .whitespaces).isEmpty, finished: made != nil) { apollo in
            let got: Made = try await apollo.ask("security/GenerateSubsystemToken", Ask(name: name.trimmingCharacters(in: .whitespaces)))
            made = got.token
            done()
        } content: {
            if let made {
                Command(text: made.value, secret: true, copy: "token.copy")
                Hint(t("token.once"))
            } else {
                Field(t("form.name"), $name, hint: t("token.name_hint"))
            }
        }
    }
}

struct SignOut: View {
    @Environment(Argus.self) private var argus
    var body: some View {
        Sheet(title: t("settings.sign_out"), save: t("settings.sign_out"), red: true) { try await argus.leave() } content: { Text(t("app.sign_out_sure")) }
    }
}

/// 要动令牌的弹窗。会话还在就直接做；不在，按下保存时才在原处请人填密码，确认过接着把刚才那件事做完，填好的都不丢。
private struct Proven<Content: View>: View {
    @Environment(Argus.self) private var argus
    @AppStorage("account.email") private var email = ""
    var title: String
    var icon: String?
    var save = t("common.save")
    var red = false
    var ready = true
    /// 一开始就问，用在除了看一眼没有别的可填的地方。
    @State var asking = false
    /// 见 Sheet。
    var finished: Bool?
    var work: (Apollo) async throws -> Void
    @ViewBuilder var content: Content
    @State private var password = ""
    @State private var known = true
    @FocusState private var typing: Bool

    var body: some View {
        Sheet(title: title, icon: icon, save: save, red: red, ready: ready && (!asking || !password.isEmpty && email.contains("@")), finished: finished) {
            if asking {
                do { argus.apollo = try await Apollo.open(email: email.trimmingCharacters(in: .whitespaces), password: password) } catch {
                    // 按钮忙完、框重新能用了，光标才放得回去
                    Task { try? await Task.sleep(for: .milliseconds(100)); typing = true }
                    if case ApiError.signedOut = error { throw Refusal(text: t("token.wrong")) }
                    throw Refusal(text: refusal(error))
                }
            }
            guard let apollo = argus.apollo else { return try ask() }
            do {
                try await work(apollo)
            } catch ApiError.signedOut {
                // 会话过了一小时
                argus.apollo = nil
                try ask()
            }
            (asking, password) = (false, "")
        } content: {
            content.disabled(asking)
            if asking, finished != true {
                Text(t("account.gate")).padding(.top, 6)
                // 通常就是登录用的那个；没有存过，才要填
                if !known { Field(t("app.email"), $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
                Field(t("app.password"), $password, hint: known ? email : "", secret: true).textContentType(.password).focused($typing)
                    .onAppear { typing = known }
            }
        }
        .onAppear {
            known = email.contains("@")
            if argus.apollo != nil { asking = false }
        }
    }

    /// 弹窗留着不关，也不当成失败。
    private func ask() throws {
        (asking, password) = (true, "")
        throw ApiError.canceled
    }
}
