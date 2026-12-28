// 应用的骨架：登录态、实时画面、页面之间的去处；iPhone 的五个标签页也在这里，Mac 的窗口与菜单栏在 Mac/ArgusMac.swift。

import SwiftUI

/// 点得进去的页面。
enum Page: Hashable {
    case server(Int), service(Int), incident(Int)
    case node(String, FlowSpan), edge(String, String, FlowSpan)
    case manage(Managed), account
}

/// 一级页面。告警规则、通知渠道与账户在 iPhone 上收在“设置”里，在 Mac 的侧边栏里各占一行。
enum Area: Hashable { case servers, services, traffic, incidents, settings, manage(Managed), account }

/// 全应用共用的一份：谁登录着、此刻的画面、正看着哪一页。
@Observable
final class Argus {
    private(set) var api: Api?
    private(set) var person: Person?
    private(set) var snap: Snapshot?
    /// 连接断着：画面是断开前的。
    private(set) var stale = false
    /// 钥匙被移除或过期，登录页要说一声。
    private(set) var expired = false

    var section = Area.servers
    let look = FlowLook()
    var paths: [Area: [Page]] = [:]

    /// 改动的钥匙，过一次面容之后在内存里留几分钟。
    private var unlocked: (key: String, until: Date)?
    private var heardAt = Date.now
    /// 账户的会话，确认过一次密码换来的，一小时有效。只在内存里，退出登录就清掉。
    var apollo: Apollo?
    private var listening: Task<Void, Never>?

    init() {
        #if DEBUG
        if let k = ProcessInfo.processInfo.environment["ARGUS_KEY"] {
            api = Api(key: k)
            return
        }
        #endif
        api = Keychain.key.map(Api.init)
    }

    var servers: [Server] { snap?.servers ?? [] }
    var services: [Service] { snap?.services ?? [] }
    /// 服务器此刻的 Unix 秒：不信手机的钟准。
    var now: Double { snap.map { $0.now + Date.now.timeIntervalSince(heardAt) } ?? Date.now.timeIntervalSince1970 }
    func serverName(_ id: Int) -> String { id == 0 ? t("service.panel") : servers.first { $0.id == id }?.name ?? "#\(id)" }

    // MARK: 实时画面

    func wake() {
        guard api != nil, listening == nil else { return }
        listening = Task { await listen() }
    }

    func sleep() {
        listening?.cancel()
        listening = nil
        unlocked = nil
    }

    private func listen() async {
        while !Task.isCancelled, let api {
            do {
                take(try await api.get("snapshot"))
                if person?.installUrl == nil { person = try await api.get("session") }
                for try await line in try await api.live() where line.hasPrefix("data:") {
                    take(try Api.decoder.decode(Snapshot.self, from: Data(line.dropFirst(5).utf8)))
                }
            } catch ApiError.signedOut {
                forget(expired: true)
                return
            } catch {
                if Task.isCancelled { return }
                stale = true
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func take(_ s: Snapshot) {
        (snap, heardAt, stale) = (s, .now, false)
    }

    // MARK: 登录与退出

    func enter(_ g: SignIn.Granted) {
        Keychain.key = g.token
        Keychain.keep(edit: g.edit)
        (api, person, expired) = (Api(key: g.token), g.person, false)
        wake()
    }

    func leave() async throws {
        do {
            try await api?.send("DELETE", "phone")
        } catch ApiError.signedOut {
            // 已经不认了，也算退出
        }
        forget(expired: false)
    }

    private func forget(expired: Bool) {
        sleep()
        apollo = nil
        Profile.kept = nil
        Keychain.key = nil
        Keychain.keep(edit: nil)
        (api, person, snap, stale, paths, section, unlocked) = (nil, nil, nil, false, [:], .servers, nil)
        self.expired = expired
    }

    // MARK: 改动

    /// 改东西走这里：先过面容拿到第二把钥匙，几分钟内接着改不再问。
    func write<T: Decodable>(_ method: String, _ path: String, _ body: some Encodable = [String: String]()) async throws -> T {
        guard let api else { throw ApiError.signedOut }
        let edit = try await unlock()
        do {
            return try await api.send(method, path, body, edit: edit)
        } catch ApiError.refused(403) {
            unlocked = nil
            throw ApiError.locked
        }
    }

    func write(_ method: String, _ path: String, _ body: some Encodable = [String: String]()) async throws {
        let _: Api.Nothing = try await write(method, path, body)
    }

    /// 看渠道的完整网址也要这把钥匙：里面有别家的令牌。
    func unlock() async throws -> String {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ARGUS_KEY"] != nil { return "demo-edit" }
        #endif
        if let u = unlocked, u.until > .now { return u.key }
        let key = try await Keychain.edit(why: t("app.unlock"))
        unlocked = (key, .now + 300)
        return key
    }

    func rename(_ name: Person.Name) { person?.name = name }

    // MARK: 去处

    /// 从一个工作负载的详情跳到流量页，只看它。
    func show(_ id: String, as view: FlowLook.View) {
        look.view = view
        if view == .orbit { look.at = id } else { (look.picked, look.fold) = ([.svc: [id]], FlowLook.Fold.none) }
        (section, paths[.traffic]) = (.traffic, [])
    }

    /// 点开通知：argus://servers/3、argus://services/5、argus://traffic、argus://incidents、argus://settings。
    func open(_ url: URL) {
        guard url.scheme == "argus" else { return }
        let id = Int(url.lastPathComponent)
        switch url.host() {
        case "servers": (section, paths[.servers]) = (.servers, id.map { [.server($0)] } ?? [])
        case "services": (section, paths[.services]) = (.services, id.map { [.service($0)] } ?? [])
        case "incidents": (section, paths[.incidents]) = (.incidents, id.map { [.incident($0)] } ?? [])
        case "traffic": (section, paths[.traffic]) = (.traffic, [])
        case "settings": section = .settings
        default: break
        }
    }

    func path(_ s: Area) -> Binding<[Page]> {
        Binding { self.paths[s] ?? [] } set: { self.paths[s] = $0 }
    }
}

#if os(iOS)
@main
struct ArgusApp: App {
    @State private var argus = Argus()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(argus)
                .onOpenURL { argus.open($0) }
                .onChange(of: phase, initial: true) { _, now in
                    // 看不见的时候不占着连接；回来立刻接上
                    if now == .active { argus.wake() }
                    if now == .background { argus.sleep() }
                }
        }
    }
}

struct Root: View {
    @Environment(Argus.self) private var argus

    var body: some View {
        if argus.api == nil {
            Welcome().tint(Color.azure)
        } else {
            @Bindable var argus = argus
            TabView(selection: $argus.section) {
                tab(.servers, "nav.servers", "server.rack") { ServersView() }
                tab(.services, "nav.services", "checkmark.circle") { ServicesView() }
                tab(.traffic, "nav.traffic", "point.3.connected.trianglepath.dotted") { TrafficView() }
                tab(.incidents, "nav.incidents", "bell") { IncidentsView() }
                    .badge(argus.snap?.openIncidents ?? 0)
                tab(.settings, "nav.settings", "gearshape") { SettingsView() }
            }
            .tint(Color.azure)
        }
    }

    private func tab(_ s: Area, _ title: String, _ icon: String, @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack(path: argus.path(s)) {
            content()
                .navigationTitle(t(title))
                .pages()
        }
        .tabItem { Label(t(title), systemImage: icon) }
        .tag(s)
    }
}
#endif

extension View {
    /// 从一级页面点进去的那些。
    func pages() -> some View {
        navigationDestination(for: Page.self) { page in
            switch page {
            case .server(let id): ServerView(id: id)
            case .service(let id): ServiceView(id: id)
            case .incident(let id): IncidentView(id: id)
            case .node(let id, let span): FlowView(of: .node(id), span: span)
            case .edge(let a, let b, let span): FlowView(of: .edge(a, b), span: span)
            case .manage(let what): ManageView(what: what)
            case .account: AccountView()
            }
        }
    }
}
