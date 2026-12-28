// 登录，与自己的账户：姓名、生日、密码、受信任的令牌。账户在 Apollo 那里，这里直接和它说话。

import AuthenticationServices
import SwiftUI

// MARK: - 登录

struct Welcome: View {
    private enum Field { case email, password }
    private enum Way { case password, passkey, web }
    @Environment(Argus.self) private var argus
    @Environment(\.webAuthenticationSession) private var web
    @AppStorage("account.email") private var email = ""
    @State private var password = ""
    /// 正走着哪条路；在网页里登录时，仍可以随时改填密码。
    @State private var way: Way?
    @State private var work: Task<Void, Never>?
    @State private var failure: String?
    @State private var passkey = Passkey.mine
    @FocusState private var focus: Field?

    private var ready: Bool { email.contains("@") && !password.isEmpty && way != .password }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 12) {
                        Eye().frame(width: 84, height: 56)
                        Text(verbatim: "Argus").font(.largeTitle.bold())
                        Text(t(argus.expired ? "app.expired" : "app.welcome")).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    if let passkey {
                        VStack(spacing: 8) {
                            PasskeyButton(busy: way == .passkey) { act(.passkey) { try await SignIn.go(passkey.open()) } }.disabled(way == .passkey)
                            Text(verbatim: passkey.email).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(spacing: 0) {
                        TextField(t("app.email"), text: $email)
                            .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
                            .padding(14)
                        Divider().padding(.leading, 14)
                        SecureField(t("app.password"), text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .password).submitLabel(.go).onSubmit(enter)
                            .padding(14)
                    }
                    .textFieldStyle(.plain)
                    .card(0)
                    VStack(spacing: 14) {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down).multilineTextAlignment(.center) }
                        Button(action: enter) {
                            ZStack {
                                Text(t("app.sign_in")).opacity(way == .password ? 0 : 1)
                                if way == .password { ProgressView() }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .modifier(Second(plain: passkey != nil))
                        .disabled(!ready)
                        Text(t("app.apollo")).font(.caption).foregroundStyle(.secondary)
                    }
                    if way == .web {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(t("app.in_browser")).foregroundStyle(.secondary)
                            Button(t("common.cancel"), action: stop).buttonStyle(.borderless)
                        }
                        .font(.subheadline)
                    } else {
                        VStack(spacing: 4) {
                            Button(t("app.other_ways")) { act(.web) { try await SignIn.go(web) } }.buttonStyle(.borderless).font(.subheadline)
                            Text(t("app.opens_browser")).font(.caption).foregroundStyle(.secondary)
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
            let granted = try await SignIn.go(apollo)
            if Passkey.possible, passkey?.email != email { argus.offer = apollo }
            return granted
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
            case .success(let g): argus.enter(g)
            case .failure(ASWebAuthenticationSessionError.canceledLogin), .failure(ApiError.canceled): break  // 自己关掉的，不必说
            case .failure(let e): (failure, passkey) = (refusal(e), Passkey.mine)
            }
        }
    }
}

/// 有了指纹那个按钮，填密码的就退为次要。
private struct Second: ViewModifier {
    var plain: Bool
    func body(content: Content) -> some View {
        if plain { content.buttonStyle(.bordered) } else { content.buttonStyle(.borderedProminent) }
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

/// 账户页的会话：核对过一次密码换来的，一小时有效，只在内存里，离开账户页就没了。
struct Apollo {
    var token: String

    struct Info: Decodable {
        var givenName, middleName, familyName: String
        var birthdayYear, birthdayMonth, birthdayDay: Int
        var name: Person.Name { .init(given: givenName, middle: middleName, family: familyName) }
        var birthday: Date? { Day(year: birthdayYear, month: birthdayMonth, day: birthdayDay).date }
    }
    struct Day: Codable {
        var year, month, day: Int
        var date: Date? { year > 0 ? Calendar(identifier: .gregorian).date(from: .init(year: year, month: month, day: day)) : nil }
    }
    struct Security: Decodable {
        struct Contact: Decodable { var value: String; var primary: Bool }
        var contacts: [Contact]
        var passwordUpdatedDate: Day
        var accountSecurityTokenNum, passkeysNum: Int
    }
    struct Token: Decodable, Identifiable { var id, name: String; var date: Day }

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

// MARK: - 账户页

struct AccountView: View {
    private enum Editing: String, Identifiable { case name, birthday, password; var id: String { rawValue } }
    @Environment(Argus.self) private var argus
    @AppStorage("account.email") private var email = ""
    @State private var apollo: Apollo?
    @State private var info: Apollo.Info?
    @State private var security: Apollo.Security?
    @State private var tokens: [Apollo.Token] = []
    @State private var password = ""
    @State private var editing: Editing?
    @State private var dropping: Apollo.Token?
    @State private var passkeys: [Apollo.Token] = []
    @State private var losing: Apollo.Token?
    @State private var here = Passkey.mine
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Group {
            if let info, let security { rows(info, security) } else { gate }
            if let failure { Text(failure).font(.footnote).foregroundStyle(Color.down) }
        }
        .page()
        .navigationTitle(t("settings.account"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { what in
            if let apollo, let info {
                switch what {
                case .name: NameForm(apollo: apollo, name: info.name) { reload() }
                case .birthday: BirthdayForm(apollo: apollo, day: info.birthday) { reload() }
                case .password: PasswordForm(apollo: apollo, email: email) { self.apollo = .init(token: $0 ?? apollo.token); reload() }
                }
            }
        }
        .confirmationDialog(t("account.token_drop", ["name": dropping?.name ?? ""]), isPresented: .init { dropping != nil } set: { if !$0 { dropping = nil } }, titleVisibility: .visible, presenting: dropping) { x in
            Button(t("form.delete"), role: .destructive) {
                act {
                    try await apollo?.ask("security/RemoveSubsystemToken", ["id": x.id])
                    try await load()
                }
            }
        } message: { _ in Text(t("account.token_drop_body")) }
        .confirmationDialog(t("pass.drop", ["name": losing?.name ?? ""]), isPresented: .init { losing != nil } set: { if !$0 { losing = nil } }, titleVisibility: .visible, presenting: losing) { x in
            Button(t("form.delete"), role: .destructive) {
                act {
                    try await apollo?.ask("security/RemovePasskey", ["id": x.id])
                    if x.id == here?.id.url64 { Passkey.forget() }
                    try await load()
                }
            }
        } message: { _ in Text(t("pass.drop_body")) }
    }

    /// 改账户之前先核对密码：手机解锁着被人拿走，也改不了。
    private var gate: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("account.gate")).font(.subheadline)
            if let here {
                PasskeyButton(busy: busy && password.isEmpty) { act { apollo = try await here.open(); try await load() } }.disabled(busy)
                Divider()
            }
            TextField(t("app.email"), text: $email)
                .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Divider()
            SecureField(t("app.password"), text: $password).textContentType(.password).submitLabel(.go).onSubmit(open)
            Button(action: open) { Text(t("account.open")).frame(maxWidth: .infinity).padding(.vertical, 3) }
                .modifier(Second(plain: here != nil)).disabled(busy || password.isEmpty || !email.contains("@"))
        }
        .textFieldStyle(.plain)
        .card(14)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func rows(_ i: Apollo.Info, _ s: Apollo.Security) -> some View {
        VStack(spacing: 0) {
            row(t("account.name"), Person(displayName: "", name: i.name).full) { editing = .name }
            Divider().padding(.leading, 14)
            row(t("account.birthday"), i.birthday.map(Say.full) ?? t("account.unset")) { editing = .birthday }
            Divider().padding(.leading, 14)
            row(t("app.password"), s.passwordUpdatedDate.date.map { t("account.changed_on", ["d": Say.full($0)]) } ?? "") { editing = .password }
        }
        .card(0)
        if let mail = s.contacts.first(where: \.primary)?.value { Facts(facts: [(t("app.email"), mail)]) }
        Block(t("pass.title")) {
            if !passkeys.isEmpty {
                Rows(items: passkeys) { x in item(x, here: x.id == here?.id.url64) { losing = x } }
            }
            if Passkey.possible, !passkeys.contains(where: { $0.id == here?.id.url64 }), let apollo {
                Button(t("pass.add", ["how": Passkey.how])) {
                    act {
                        try await Passkey.add(to: apollo, email: s.contacts.first(where: \.primary)?.value ?? "")
                        try await load()
                    }
                }
                .font(.subheadline)
            }
        }
        .disabled(busy)
        Block(t("account.tokens")) {
            if tokens.isEmpty {
                Text(t("account.no_tokens")).font(.subheadline).foregroundStyle(.secondary).card(14)
            } else {
                Rows(items: tokens) { x in item(x) { dropping = x } }
            }
        }
        .disabled(busy)
    }

    private func item(_ x: Apollo.Token, here: Bool = false, _ drop: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(x.name).font(.subheadline.weight(.medium))
                let made = x.date.date.map { t("account.made_on", ["d": Say.full($0)]) }
                let notes = [here ? t("pass.here") : nil, made].compactMap(\.self)
                if !notes.isEmpty { Text(notes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button(t("form.delete"), role: .destructive, action: drop).font(.subheadline)
        }
    }

    private func row(_ name: String, _ value: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                Text(name).font(.subheadline.weight(.medium))
                Spacer(minLength: 12)
                Text(value).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                Chevron()
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 动作

    private func open() {
        act {
            apollo = try await Apollo.open(email: email.trimmingCharacters(in: .whitespaces), password: password)
            password = ""
            try await load()
        }
    }

    private func reload() { act { try await load() } }

    private func load() async throws {
        struct Page: Decodable { var tokens, passkeys: [Apollo.Token]? }
        guard let apollo else { return }
        let i: Apollo.Info = try await apollo.ask("GetUserInfo")
        let s: Apollo.Security = try await apollo.ask("GetUserSecurityInfo")
        // 一页十枚
        func every(_ path: String, _ count: Int) async throws -> [Apollo.Token] {
            var all: [Apollo.Token] = []
            for n in 1...20 where all.count == (n - 1) * 10 && all.count < count {
                let page: Page = try await apollo.ask("security/\(path)", ["page": n])
                all += page.tokens ?? page.passkeys ?? []
            }
            return all
        }
        let keys = try await every("GetTenPasskeys", s.passkeysNum), all = try await every("GetTenSubsystemTokens", s.accountSecurityTokenNum)
        (info, security, tokens, passkeys, here) = (i, s, all, keys, Passkey.mine)
        argus.rename(i.name)
    }

    private func act(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        (busy, failure) = (true, nil)
        Task {
            defer { busy = false }
            do {
                try await work()
            } catch {
                failure = refusal(error)
                // 会话过了一小时：回到核对密码那一步
                if case ApiError.signedOut = error, info != nil { (apollo, info, security, failure) = (nil, nil, nil, nil) }
            }
        }
    }
}

private struct NameForm: View {
    var apollo: Apollo
    @State var name: Person.Name
    var done: () -> Void

    var body: some View {
        Sheet(title: t("account.name"), ready: !name.given.isEmpty && !name.family.isEmpty) {
            try await apollo.ask("UpdateName", ["given_name": name.given, "middle_name": name.middle, "family_name": name.family])
            done()
        } content: {
            Section {
                // 中日韩先写姓
                if language != "en" { family }
                TextField(t("account.given"), text: $name.given).textContentType(.givenName)
                TextField(t("account.middle"), text: $name.middle).textContentType(.middleName)
                if language == "en" { family }
            }
        }
    }
    private var family: some View { TextField(t("account.family"), text: $name.family).textContentType(.familyName) }
}

private struct BirthdayForm: View {
    var apollo: Apollo
    @State private var day: Date
    var done: () -> Void

    init(apollo: Apollo, day: Date?, done: @escaping () -> Void) {
        (self.apollo, self.done) = (apollo, done)
        _day = State(initialValue: day ?? Apollo.Day(year: 2000, month: 1, day: 1).date ?? .now)
    }

    var body: some View {
        Sheet(title: t("account.birthday")) {
            let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
            try await apollo.ask("UpdateBirthday", Apollo.Day(year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0))
            done()
        } content: {
            DatePicker(t("account.birthday"), selection: $day, in: ...Date.now, displayedComponents: .date).wheelDate().labelsHidden().frame(maxWidth: .infinity)
        }
    }
}

private struct PasswordForm: View {
    private struct Change: Encodable { var currentPassword, newPassword, confirmNewPassword: String; var signOutEverywhere: Bool }
    var apollo: Apollo
    var email: String
    /// 别处都退出时，这里换一枚新的会话。
    var done: (String?) -> Void
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var everywhere = true

    static func strong(_ s: String) -> Bool {
        (8...128).contains(s.count) && s.contains(where: \.isUppercase) && s.contains(where: \.isLowercase) && s.contains(where: \.isNumber)
            && s.contains { !$0.isLetter && !$0.isNumber }
    }

    var body: some View {
        Sheet(title: t("account.change_password"), ready: !old.isEmpty && Self.strong(new) && new == again && new != old) {
            struct Outcome: Decodable { var token: String? }
            let body = Change(currentPassword: old, newPassword: new, confirmNewPassword: again, signOutEverywhere: everywhere)
            do {
                let got: Outcome = try await apollo.ask("ChangePassword", body)
                done(got.token)
            } catch ApiError.signedOut {
                throw Refusal(text: t("account.wrong_old"))
            }
        } content: {
            Section {
                // 让密码 App 知道这是谁的密码
                TextField(t("app.email"), text: .constant(email)).textContentType(.username).disabled(true).foregroundStyle(.secondary)
                SecureField(t("account.old_password"), text: $old).textContentType(.password)
            }
            Section {
                SecureField(t("account.new_password"), text: $new).textContentType(.newPassword)
                SecureField(t("account.again"), text: $again).textContentType(.newPassword)
            } footer: {
                Text(t(!again.isEmpty && new != again ? "account.mismatch" : !new.isEmpty && new == old ? "account.same" : "account.rule"))
                    .foregroundStyle(!again.isEmpty && (new != again || new == old) ? Color.down : .secondary)
            }
            Section { Toggle(t("account.everywhere"), isOn: $everywhere) } footer: { Text(t("account.everywhere_hint")) }
        }
    }
}
