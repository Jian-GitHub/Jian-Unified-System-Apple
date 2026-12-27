// 应用的骨架：登录态、实时画面、五个标签页与页面之间的去处。

import AuthenticationServices
import SwiftUI

/// 点得进去的页面。
enum Page: Hashable {
    case server(Int), service(Int), incident(Int)
    case node(String, FlowSpan), edge(String, String, FlowSpan)
}

enum Area: Hashable { case servers, services, traffic, incidents, settings }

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
    var paths: [Area: [Page]] = [:]

    private var heardAt = Date.now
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
    }

    private func listen() async {
        while !Task.isCancelled, let api {
            do {
                take(try await api.get("snapshot"))
                if person == nil { person = try await api.get("session") }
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
        Keychain.key = nil
        (api, person, snap, stale, paths, section) = (nil, nil, nil, false, [:], .servers)
        self.expired = expired
    }

    // MARK: 去处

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
            Welcome()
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
        }
    }

    private func tab(_ s: Area, _ title: String, _ icon: String, @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack(path: argus.path(s)) {
            content()
                .navigationTitle(t(title))
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .server(let id): ServerView(id: id)
                    case .service(let id): ServiceView(id: id)
                    case .incident(let id): IncidentView(id: id)
                    case .node(let id, let span): FlowView(of: .node(id), span: span)
                    case .edge(let a, let b, let span): FlowView(of: .edge(a, b), span: span)
                    }
                }
        }
        .tabItem { Label(t(title), systemImage: icon) }
        .tag(s)
    }
}

/// 还没登录。
struct Welcome: View {
    @Environment(Argus.self) private var argus
    @Environment(\.webAuthenticationSession) private var web
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Eye().frame(width: 96, height: 64)
            Text(verbatim: "Argus").font(.largeTitle.bold())
            Text(t(argus.expired ? "app.expired" : "app.welcome")).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            Button {
                Task { await go() }
            } label: {
                Text(t("app.sign_in")).frame(maxWidth: 360).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Backdrop())
    }

    private func go() async {
        (busy, failure) = (true, nil)
        defer { busy = false }
        do {
            argus.enter(try await SignIn.go(web))
        } catch ASWebAuthenticationSessionError.canceledLogin {
            // 自己关掉的，不必说
        } catch {
            failure = explain(error)
        }
    }
}
