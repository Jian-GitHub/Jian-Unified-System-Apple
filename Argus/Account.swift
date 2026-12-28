// 登录，与自己的账户：姓名、生日、密码、受信任的令牌。账户在 Apollo 那里，这里直接和它说话。
// 账户页打开就看得到资料；要改时才在弹窗里确认一次密码，之后一小时内不再问。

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

    struct Info: Codable {
        var givenName, middleName, familyName: String
        var birthdayYear, birthdayMonth, birthdayDay: Int
        var name: Person.Name { .init(given: givenName, middle: middleName, family: familyName) }
        var birthday: Date? { Day(year: birthdayYear, month: birthdayMonth, day: birthdayDay).date }
    }
    struct Day: Codable {
        var year, month, day: Int
        var date: Date? { year > 0 ? Calendar(identifier: .gregorian).date(from: .init(year: year, month: month, day: day)) : nil }
    }
    struct Security: Codable {
        struct Contact: Codable { var value: String; var primary: Bool }
        var contacts: [Contact]
        var passwordUpdatedDate: Day
        var accountSecurityTokenNum: Int
    }
    struct Token: Codable, Identifiable { var id, name: String; var date: Day }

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

/// 上次看到的资料，存在这台设备上，打开账户页先给人看；退出登录就删掉。
struct Profile: Codable {
    var info: Apollo.Info
    var security: Apollo.Security
    var tokens: [Apollo.Token]

    static var kept: Profile? {
        get { UserDefaults.standard.data(forKey: "account.profile").flatMap { try? JSONDecoder().decode(Profile.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "account.profile") }
    }

    static func load(_ apollo: Apollo) async throws -> Profile {
        struct Page: Decodable { var tokens: [Apollo.Token] }
        let info: Apollo.Info = try await apollo.ask("GetUserInfo")
        let security: Apollo.Security = try await apollo.ask("GetUserSecurityInfo")
        var all: [Apollo.Token] = []
        // 一页十枚
        for n in 1...20 where all.count == (n - 1) * 10 && all.count < security.accountSecurityTokenNum {
            let page: Page = try await apollo.ask("security/GetTenSubsystemTokens", ["page": n])
            all += page.tokens
        }
        return .init(info: info, security: security, tokens: all)
    }
}

// MARK: - 账户页

struct AccountView: View {
    private enum Editing: Identifiable {
        case name, birthday, password, look, drop(Apollo.Token)
        var id: String {
            switch self {
            case .name: "name"
            case .birthday: "birthday"
            case .password: "password"
            case .look: "look"
            case .drop(let x): "drop\(x.id)"
            }
        }
    }
    @Environment(Argus.self) private var argus
    @AppStorage("account.email") private var email = ""
    @State private var profile = Profile.kept
    @State private var editing: Editing?
    @State private var leaving = false

    private var name: Person.Name { profile?.info.name ?? argus.person?.name ?? .init(given: "", middle: "", family: "") }
    private var full: String { Person(displayName: argus.person?.displayName ?? "", name: name).full }
    private var mail: String { profile?.security.contacts.first(where: \.primary)?.value ?? email }

    var body: some View {
        Group {
            HStack(spacing: 16) {
                Text(full.prefix(1)).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 60, height: 60).background(Color.main, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(full.isEmpty ? " " : full).font(.title2.weight(.semibold))
                    Text(mail.isEmpty ? " " : mail).font(.subheadline).foregroundStyle(Color.quiet).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            Pair {
                Block(t("account.personal")) {
                    VStack(spacing: 0) {
                        row(t("account.name"), full, "name") { editing = .name }
                        Divider().padding(.leading, 14)
                        row(t("account.birthday"), profile.map { $0.info.birthday.map(Say.full) ?? t("account.unset") } ?? "", "birthday") { editing = .birthday }
                    }
                    .card(0)
                }
                Block(t("account.safety")) {
                    VStack(spacing: 0) {
                        row(t("app.password"), profile?.security.passwordUpdatedDate.date.map { t("account.changed_on", ["d": Say.full($0)]) } ?? "", "password") { editing = .password }
                        Divider().padding(.leading, 14)
                        row(t("settings.sign_out"), "", "sign-out") { leaving = true }
                    }
                    .card(0)
                }
            }
            Block(t("account.tokens")) {
                if let tokens = profile?.tokens {
                    if tokens.isEmpty {
                        Text(t("account.no_tokens")).font(.subheadline).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading).card(14)
                    } else {
                        Rows(items: tokens) { x in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x.name).font(.subheadline.weight(.medium))
                                    Text(x.date.date.map { t("account.made_on", ["d": Say.full($0)]) } ?? " ").font(.caption).foregroundStyle(Color.quiet)
                                }
                                Spacer()
                                Button(t("form.delete"), systemImage: "trash") { editing = .drop(x) }
                                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.quiet).frame(width: Room.tap, height: Room.tap).contentShape(Rectangle())
                            }
                        }
                    }
                } else {
                    row(t("account.look"), "", "look") { editing = .look }.card(0)
                }
            }
        }
        .page(Room.wide ? 860 : Room.page)
        .navigationTitle(t("settings.account"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { what in
            switch what {
            case .name: NameForm(name: name) { changed() }
            case .birthday: BirthdayForm(day: profile?.info.birthday) { changed() }
            case .password: PasswordForm { changed() }
            case .look: Proven(title: t("account.tokens"), icon: "key", save: t("account.open"), asking: true) { _ in try await refresh() } content: {}
            case .drop(let x):
                Proven(title: t("account.token_drop", ["name": x.name]), save: t("form.delete_sure"), red: true) { apollo in
                    try await apollo.ask("security/RemoveSubsystemToken", ["id": x.id])
                    changed()
                } content: { Text(t("account.token_drop_body")) }
            }
        }
        .sheet(isPresented: $leaving) { SignOut() }
        .task { try? await refresh() }
    }

    private func row(_ name: String, _ value: String, _ id: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                Text(name).font(.subheadline.weight(.medium))
                Spacer(minLength: 12)
                Text(value).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8)
                Chevron()
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("account.\(id)")
    }

    private func changed() { Task { try? await refresh() } }

    /// 有会话才去取新的；没有就留着上次看到的。
    private func refresh() async throws {
        guard let apollo = argus.apollo else { return }
        do {
            let p = try await Profile.load(apollo)
            (profile, Profile.kept) = (p, p)
            argus.rename(p.info.name)
        } catch ApiError.signedOut {
            argus.apollo = nil
            throw ApiError.signedOut
        }
    }
}

struct SignOut: View {
    @Environment(Argus.self) private var argus
    var body: some View {
        Sheet(title: t("settings.sign_out"), save: t("settings.sign_out"), red: true) { try await argus.leave() } content: { Text(t("app.sign_out_sure")) }
    }
}

/// 要动账户的弹窗。会话还在就直接做；不在，按下保存时才在原处请人填密码，确认过接着把刚才那件事做完，填好的都不丢。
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
    var work: (Apollo) async throws -> Void
    @ViewBuilder var content: Content
    @State private var password = ""
    @State private var known = true

    var body: some View {
        Sheet(title: title, icon: icon, save: save, red: red, ready: ready && (!asking || !password.isEmpty && email.contains("@"))) {
            if asking {
                do { argus.apollo = try await Apollo.open(email: email.trimmingCharacters(in: .whitespaces), password: password) } catch { throw Refusal(text: refusal(error)) }
            }
            guard let apollo = argus.apollo else { return try ask() }
            do {
                try await work(apollo)
            } catch ApiError.signedOut {
                // 会话过了一小时
                argus.apollo = nil
                try ask()
            }
            password = ""
        } content: {
            content.disabled(asking)
            if asking {
                Text(t("account.gate")).padding(.top, 6)
                // 通常就是登录用的那个；没有存过，才要填
                if !known { Field(t("app.email"), $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
                Field(t("app.password"), $password, hint: known ? email : "", secret: true).textContentType(.password)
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

private struct NameForm: View {
    @State var name: Person.Name
    var done: () -> Void

    var body: some View {
        Proven(title: t("account.name"), icon: "person.text.rectangle", ready: !name.given.isEmpty && !name.family.isEmpty) { apollo in
            try await apollo.ask("UpdateName", ["given_name": name.given, "middle_name": name.middle, "family_name": name.family])
            done()
        } content: {
            // 中日韩先写姓
            if language != "en" { family }
            Field(t("account.given"), $name.given).textContentType(.givenName)
            Field(t("account.middle"), $name.middle).textContentType(.middleName)
            if language == "en" { family }
        }
    }
    private var family: some View { Field(t("account.family"), $name.family).textContentType(.familyName) }
}

private struct BirthdayForm: View {
    @State private var day: Ymd
    var done: () -> Void

    init(day: Date?, done: @escaping () -> Void) {
        self.done = done
        _day = State(initialValue: .init(day))
    }

    var body: some View {
        let this = Calendar(identifier: .gregorian).component(.year, from: .now)
        Proven(title: t("account.birthday"), icon: "calendar", ready: day.date.map { $0 <= .now } ?? false) { apollo in
            try await apollo.ask("UpdateBirthday", Apollo.Day(year: day.y ?? 0, month: day.m ?? 0, day: day.d ?? 0))
            done()
        } content: {
            DayPick(day: $day, years: Array((this - 120...this).reversed()))
        }
    }
}

private struct PasswordForm: View {
    private struct Change: Encodable { var currentPassword, newPassword, confirmNewPassword: String; var signOutEverywhere: Bool }
    @Environment(Argus.self) private var argus
    @AppStorage("account.email") private var email = ""
    var done: () -> Void
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var everywhere = true

    static func strong(_ s: String) -> Bool {
        (8...128).contains(s.count) && s.contains(where: \.isUppercase) && s.contains(where: \.isLowercase) && s.contains(where: \.isNumber)
            && s.contains { !$0.isLetter && !$0.isNumber }
    }

    var body: some View {
        Sheet(title: t("account.change_password"), icon: "key", ready: email.contains("@") && !old.isEmpty && Self.strong(new) && new == again && new != old) {
            struct Outcome: Decodable { var token: String? }
            let body = Change(currentPassword: old, newPassword: new, confirmNewPassword: again, signOutEverywhere: everywhere)
            do {
                // 本来就要填现在的密码，会话也用它换，不再多问一次
                let apollo = try await Apollo.open(email: email.trimmingCharacters(in: .whitespaces), password: old)
                let got: Outcome = try await apollo.ask("ChangePassword", body)
                // 别处都退出时，这里换一枚新的会话
                argus.apollo = got.token.map(Apollo.init) ?? apollo
                done()
            } catch ApiError.signedOut {
                throw Refusal(text: t("account.wrong_old"))
            }
        } content: {
            // 让密码 App 知道这是谁的密码
            Field(t("app.email"), $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Field(t("account.old_password"), $old, secret: true).textContentType(.password)
            Field(t("account.new_password"), $new, secret: true).textContentType(.newPassword)
            Field(t("account.again"), $again, secret: true).textContentType(.newPassword)
            Text(t(!again.isEmpty && new != again ? "account.mismatch" : !new.isEmpty && new == old ? "account.same" : "account.rule"))
                .font(.system(size: Room.small)).foregroundStyle(!again.isEmpty && (new != again || new == old) ? Color.alarmText : .quiet)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, Room.inset)
            Toggle(t("account.everywhere"), isOn: $everywhere)
            Hint(t("account.everywhere_hint"))
        }
    }
}
