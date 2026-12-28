// 设置：出事时怎么让手机响、去管理什么、我是谁、退出。
// 自己的应用要付费的开发者账号才收得到苹果的推送，所以响铃借用 App Store 里的 Bark；点开通知由 argus:// 回到这里。

import SwiftUI

struct SettingsView: View {
    @Environment(Argus.self) private var argus
    @State private var phone: Phone?
    @State private var known = false
    @State private var address = ""
    @State private var busy = false
    @State private var message: (text: String, bad: Bool)?
    @State private var leaving = false

    private let bark = URL(string: "https://apps.apple.com/app/id1403753865")!

    var body: some View {
        Group {
            Block(t("bell.title")) {
                if known { bell.card(14) } else { ProgressView().frame(maxWidth: .infinity).card(14) }
                if let message {
                    Text(message.text).font(.footnote).foregroundStyle(message.bad ? Color.down : .secondary)
                }
            }
            Block(t("app.manage")) {
                VStack(spacing: 0) {
                    ForEach(Managed.allCases, id: \.self) { m in
                        if m != .servers { Divider().padding(.leading, 46) }
                        go(.manage(m), m.title, m.icon).accessibilityIdentifier(m.rawValue)
                    }
                }
                .card(0)
            }
            Block(t("settings.account")) {
                go(.account, argus.person?.full ?? "", "person.crop.circle").accessibilityIdentifier("account").card(0)
                Button(role: .destructive) { leaving = true } label: { Text(t("settings.sign_out")).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity) }.card(14)
            }
        }
        .page()
        .task { await load() }
        .confirmationDialog(t("app.sign_out_sure"), isPresented: $leaving, titleVisibility: .visible) {
            Button(t("settings.sign_out"), role: .destructive) { act { try await argus.leave() } }
        }
    }

    private func go(_ page: Page, _ title: String, _ icon: String) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary)
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Chevron()
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var bell: some View {
        if phone?.bell == true {
            VStack(alignment: .leading, spacing: 12) {
                Label(t("bell.on"), systemImage: "bell.badge.fill").font(.subheadline.weight(.medium))
                HStack {
                    Button(t("bell.test")) { act { try await test() } }.buttonStyle(.borderedProminent)
                    Button(t("bell.off")) { act { try await register("") } }.buttonStyle(.bordered)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("bell.why")).font(.subheadline)
                step(1) { Link(t("bell.step1"), destination: bark) }
                step(2) { Text(t("bell.step2")) }
                step(3) { Text(t("bell.step3")) }
                HStack {
                    TextField("https://api.day.app/…", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(save)
                    PasteButton(payloadType: String.self) { found in
                        Task { @MainActor in
                            address = found.first ?? ""
                            save()
                        }
                    }
                    .labelStyle(.iconOnly)
                }
                if !address.isEmpty {
                    Button(action: save) { Text(t("bell.turn_on")).frame(maxWidth: .infinity).padding(.vertical, 3) }.buttonStyle(.borderedProminent)
                }
                Text(t("bell.privacy")).font(.caption).foregroundStyle(.secondary)
            }
            .disabled(busy)
        }
    }

    private func step(_ n: Int, @ViewBuilder _ what: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(n, format: .number).font(.caption.weight(.bold)).frame(width: 20, height: 20).background(.quaternary, in: Circle())
            what().font(.subheadline)
        }
    }

    // MARK: 动作

    private func act(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        (busy, message) = (true, nil)
        Task {
            defer { busy = false }
            do { try await work() } catch { message = (explain(error), true) }
        }
    }

    private func load() async {
        struct List: Decodable { var phones: [Phone] }
        do {
            let list: List? = try await argus.api?.get("phones")
            (phone, known) = (list?.phones.first { $0.here }, true)
            // 换过界面语言，通知也跟着换
            if phone?.bell == true { try await argus.api?.send("PUT", "phone", ["lang": language]) }
        } catch {
            if !Task.isCancelled, !known { message = (explain(error), true) }
        }
    }

    private func register(_ url: String) async throws {
        try await argus.api?.send("PUT", "phone", ["lang": language, "bark": url])
        await load()
    }

    private func save() {
        act {
            do {
                try await register(address)
            } catch ApiError.refused(400) {
                message = (t("bell.bad"), true)
                return
            }
            address = ""
            try await test()
        }
    }

    private func test() async throws {
        struct Outcome: Decodable { var ok: Bool; var error: String? }
        guard let phone, let api = argus.api else { return }
        let o: Outcome = try await api.send("POST", "phones/\(phone.id)/test")
        message = o.ok ? (t("bell.sent"), false) : (t("bell.failed", ["e": o.error ?? ""]), true)
    }
}
