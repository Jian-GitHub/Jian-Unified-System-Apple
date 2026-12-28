// Mac 上的 Argus：一个带侧边栏的窗口、菜单栏里的眼睛、设置窗口。页面本身与 iPhone 共用（Argus/）。
// 窗口关掉之后应用仍在，继续看着；所以连接不随窗口开合，只随登录与退出。

import ServiceManagement
import SwiftUI
import UserNotifications

@main
struct ArgusMac: App {
    @NSApplicationDelegateAdaptor private var life: Life
    private var argus: Argus { life.argus }

    var body: some Scene {
        Window("Argus", id: "main") {
            Main()
                .environment(argus)
                .onOpenURL { argus.open($0) }
                .frame(minWidth: 680, minHeight: 460)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandMenu(t("mac.go")) {
                ForEach(Array(Main.places.enumerated()), id: \.offset) { i, x in
                    Button(t(x.title)) { argus.section = x.area }.keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
                }
                Divider()
                Button(t("nav.back")) { argus.paths[argus.section]?.removeLast() }
                    .keyboardShortcut("[").disabled(argus.paths[argus.section, default: []].isEmpty)
            }
        }

        MenuBarExtra {
            Glance().environment(argus)
        } label: {
            Label { if let n = argus.snap?.openIncidents, n > 0 { Text(n, format: .number) } } icon: { Image(nsImage: Self.eye) }
                .labelStyle(.titleAndIcon)
                .accessibilityLabel("Argus")
        }
        .menuBarExtraStyle(.window)

        Settings { Preferences().environment(argus) }
    }

    /// 菜单栏的图标由系统按深浅上色，所以只画形状。
    private static let eye: NSImage = {
        let k = 20.0 / 32
        let image = NSImage(size: .init(width: 20, height: 15), flipped: true) { _ in
            let g = NSGraphicsContext.current!.cgContext
            g.translateBy(x: 0, y: 7.5 - 16 * k)
            g.scaleBy(x: k, y: k)
            g.setLineWidth(2.3)
            g.setLineCap(.round)
            g.addPath(Eye.path.cgPath)
            g.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// 应用自己的一生：启动、睡醒、点开通知。
final class Life: NSObject, NSApplicationDelegate {
    let argus = Argus()
    private lazy var watch = Watch(argus)
    private var awake: NSObjectProtocol?

    func applicationDidFinishLaunching(_ n: Notification) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ARGUS_LOOK"] == "Dark" { NSApp.appearance = NSAppearance(named: .darkAqua) }
        #endif
        // 窗口都关着时，系统也别让它打盹；电脑该睡还是睡
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching servers")
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        argus.wake()
        watch.start()
        // 随登录打开的，安静地待在菜单栏里
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() }
        }
    }

    /// 睡着时连接多半已经断了，不等它自己发现。
    @objc private func woke() {
        argus.sleep()
        argus.wake()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// MARK: - 窗口

struct Main: View {
    static let places: [(area: Area, title: String, icon: String)] = [
        (.servers, "nav.servers", "server.rack"), (.services, "nav.services", "checkmark.circle"),
        (.traffic, "nav.traffic", "point.3.connected.trianglepath.dotted"), (.incidents, "nav.incidents", "bell"),
    ]
    @Environment(Argus.self) private var argus

    var body: some View {
        if argus.api == nil {
            Welcome().toolbar(removing: .title).tint(Color.azure)
        } else {
            NavigationSplitView {
                List(selection: .init { Optional(argus.section) } set: { if let to = $0 { argus.section = to } }) {
                    ForEach(Self.places, id: \.area) { x in
                        Label(t(x.title), systemImage: x.icon).tag(x.area)
                            .badge(x.area == .incidents ? argus.snap?.openIncidents ?? 0 : 0)
                    }
                    Section(t("app.manage")) {
                        ForEach([Managed.rules, .channels], id: \.self) { Label($0.title, systemImage: $0.icon).tag(Area.manage($0)) }
                        Label(t("settings.account"), systemImage: "person.crop.circle").tag(Area.account)
                    }
                }
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 280)
            } detail: {
                NavigationStack(path: argus.path(argus.section)) {
                    page.pages()
                }
                // 换一个一级页面就是换一叠，不把上一叠的样子带过来
                .id(argus.section)
            }
            .tint(Color.azure)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch argus.section {
        case .servers, .settings: ServersView().navigationTitle(t("nav.servers"))
        case .services: ServicesView().navigationTitle(t("nav.services"))
        case .traffic: TrafficView().navigationTitle(t("nav.traffic"))
        case .incidents: IncidentsView().navigationTitle(t("nav.incidents"))
        case .manage(let what): ManageView(what: what)
        case .account: AccountView()
        }
    }
}

// MARK: - 菜单栏

/// 点开菜单栏的眼睛：此刻好不好，哪台忙，点哪行去哪页。
struct Glance: View {
    private static let most = 8
    @Environment(Argus.self) private var argus
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    /// 出事的排前面，其余照面板上的顺序。
    private var servers: [Server] { argus.servers.filter { !$0.online } + argus.servers.filter(\.online) }
    private var troubled: [Service] { argus.services.filter(\.troubled) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if argus.api == nil {
                Text(t("app.welcome")).foregroundStyle(.secondary).padding(14)
            } else {
                header.padding(.horizontal, 14).padding(.vertical, 12)
                Divider()
                VStack(spacing: 0) {
                    ForEach(troubled.prefix(Self.most)) { s in
                        row("services/\(s.id)", s.color, s.name) { Text(s.word).foregroundStyle(s.color) }
                    }
                    ForEach(servers.prefix(Self.most)) { s in
                        row("servers/\(s.id)", s.color, s.name) { figures(s) }
                    }
                }
                .padding(6)
            }
            Divider()
            HStack {
                Button(t(argus.api == nil ? "app.sign_in" : "mac.open")) { show() }
                Spacer()
                Button(t("nav.settings"), systemImage: "gearshape") { openSettings(); NSApp.activate(); dismiss() }.labelStyle(.iconOnly)
                Button(t("mac.quit"), systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 340)
    }

    private var header: some View {
        let n = argus.snap?.openIncidents ?? 0
        return HStack(spacing: 8) {
            Dot(color: argus.snap == nil || argus.stale ? .secondary : n > 0 ? .down : .up)
            Text(argus.stale ? t("mac.stale") : argus.snap == nil ? t("mac.connecting") : n > 0 ? t("nav.open", ["n": String(n)]) : t("incident.none_title")).font(.headline)
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text("↑ " + Say.speed(argus.servers.reduce(0) { $0 + ($1.state?.netOutSpeed ?? 0) }))
                Text("↓ " + Say.speed(argus.servers.reduce(0) { $0 + ($1.state?.netInSpeed ?? 0) }))
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func figures(_ s: Server) -> some View {
        Group {
            if let x = s.state {
                HStack(spacing: 10) {
                    Text("CPU " + Say.percent(x.cpu, 0)).frame(width: 58, alignment: .trailing)
                    Text("\(t("metric.short.mem")) \(Say.percent(s.memory, 0))").frame(width: 66, alignment: .trailing)
                }
            } else {
                Text(t("server.offline"))
            }
        }
        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }

    private func row(_ to: String, _ color: Color, _ name: String, @ViewBuilder _ side: () -> some View) -> some View {
        Button { show(to) } label: {
            HStack(spacing: 8) {
                Dot(color: color)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                side()
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .buttonStyle(MenuRow())
    }

    private func show(_ to: String? = nil) {
        if let to { argus.open(URL(string: "argus://\(to)")!) }
        openWindow(id: "main")
        NSApp.activate()
        dismiss()
    }
}

private struct MenuRow: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .background(.primary.opacity(c.isPressed ? 0.14 : over ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}

// MARK: - 设置窗口

struct Preferences: View {
    @Environment(Argus.self) private var argus
    @AppStorage(Watch.key) private var notify = true
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var denied = false
    @State private var message: String?
    @State private var leaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(t("mac.at_login"), isOn: .init { atLogin } set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        message = nil
                    } catch { message = error.localizedDescription }
                    atLogin = SMAppService.mainApp.status == .enabled
                })
                HStack {
                    Toggle(t("mac.notify"), isOn: $notify)
                    if denied {
                        Button(t("mac.open_system")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }.buttonStyle(Boxed())
                    } else if notify {
                        Button(t("mac.try")) { Task { await Watch.say("Argus", t("mac.tried"), "argus://incidents", id: "test") } }.buttonStyle(Boxed())
                    }
                }
                .frame(minHeight: Room.button)
                if denied { Text(t("mac.denied")).font(.system(size: Room.small)).foregroundStyle(Color.alarmText) }
            }
            .card(16)
            Hint(t("mac.hint"))
            if let message { Text(message).font(.system(size: Room.small)).foregroundStyle(Color.alarmText) }
            if argus.api != nil {
                HStack {
                    Text(argus.person?.full ?? "").fontWeight(.medium)
                    Spacer()
                    Button(t("settings.sign_out")) { leaving = true }.buttonStyle(Boxed(red: true))
                }
                .card(16)
            }
        }
        .toggleStyle(Tick())
        .foregroundStyle(Color.ink)
        .padding(24)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(Backdrop())
        .tint(Color.azure)
        .navigationTitle(t("nav.settings"))
        .sheet(isPresented: $leaving) { SignOut() }
        .task { await look() }
        // 去系统设置里改完回来
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }

    private func look() async {
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        atLogin = SMAppService.mainApp.status == .enabled
    }
}
