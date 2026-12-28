// 出事就弹一条 Mac 自己的通知，不经过 Bark，也不经过苹果的推送：应用开着、电脑醒着，就由它自己盯着。

import SwiftUI
import UserNotifications

/// 哪些事已经说过。睡醒之后，仍在发生的补说一遍；睡着时开始又结束的不再打扰，事件页里有。
struct Told: Equatable {
    /// 说过、还没结束的。空的可选值 = 从没看过，第一次只记下，不把旧事翻出来说。
    var open: Set<Int>?

    enum News: Equatable { case opened(Int), closed(Int) }

    /// 拿此刻的账本对一遍，得到该说的，按发生的先后。
    mutating func hear(_ ledger: Ledger) -> [News] {
        let now = Set(ledger.open.map(\.id))
        defer { open = now }
        guard let open else { return [] }
        let over = ledger.past.filter { open.contains($0.id) }.map { ($0.closedAt ?? 0, News.closed($0.id)) }
        let fresh = ledger.open.filter { !open.contains($0.id) }.map { ($0.openedAt, News.opened($0.id)) }
        return (over + fresh).sorted { $0.0 < $1.0 }.map(\.1)
    }
}

final class Watch: NSObject, UNUserNotificationCenterDelegate {
    static let key = "notify"
    private static let kept = "told"
    private let argus: Argus
    private var told = Told(open: (UserDefaults.standard.array(forKey: kept) as? [Int]).map(Set.init))

    init(_ argus: Argus) {
        self.argus = argus
        UserDefaults.standard.register(defaults: [Self.key: true])
    }

    func start() {
        // 界面测试里不弹系统的询问
        guard ProcessInfo.processInfo.environment["ARGUS_URL"] == nil else { return }
        UNUserNotificationCenter.current().delegate = self
        Task { await run() }
    }

    private func run() async {
        var (asked, count, at) = (false, -1, Date.distantPast)
        while true {
            try? await Task.sleep(for: .seconds(2))
            guard let api = argus.api else {
                // 换了人，从头记
                (told, count) = (Told(), -1)
                UserDefaults.standard.removeObject(forKey: Self.kept)
                continue
            }
            if !asked {
                asked = true
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            }
            // 数目变了就去问；一件刚开始、一件刚结束时数目不变，所以每分钟也问一次
            guard let n = argus.snap?.openIncidents, !argus.stale, n != count || at.timeIntervalSinceNow < -60 else { continue }
            guard let ledger: Ledger = try? await api.get("incidents", ["page": "1", "size": "50"]) else { continue }
            (count, at) = (n, .now)
            for x in told.hear(ledger) { await say(x, ledger) }
            UserDefaults.standard.set(Array(told.open ?? []), forKey: Self.kept)
        }
    }

    private func say(_ x: Told.News, _ ledger: Ledger) async {
        guard UserDefaults.standard.bool(forKey: Self.key) else { return }
        let (id, over) = switch x {
        case .opened(let id): (id, false)
        case .closed(let id): (id, true)
        }
        guard let i = (over ? ledger.past : ledger.open).first(where: { $0.id == id }) else { return }
        // 设成不通知的服务，这里也不出声
        if i.kind != "rule", argus.services.first(where: { $0.id == i.subjectId })?.notify == false { return }
        let text = over ? "\(t("incident.over_now")) · \(i.lasted(argus.now))" : i.why
        // 同一件事的两条用同一个标识，结束的那条顶掉开始的
        await Self.say("\(i.subject) · \(i.title)", text, "argus://incidents/\(id)", id: "incident-\(id)")
    }

    static func say(_ title: String, _ text: String, _ to: String, id: String) async {
        let c = UNMutableNotificationContent()
        (c.title, c.body, c.sound, c.userInfo) = (title, text, .default, ["to": to])
        try? await UNUserNotificationCenter.current().add(.init(identifier: id, content: c, trigger: nil))
    }

    // MARK: 系统来问的

    /// 应用正在前台，也照样弹。
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    /// 点开通知：与别处来的 argus:// 走同一条路，窗口关着也会打开。
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard let to = (r.notification.request.content.userInfo["to"] as? String).flatMap(URL.init) else { return }
        _ = await MainActor.run { NSWorkspace.shared.open(to) }
    }
}
