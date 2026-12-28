// Argus 自己的通行密钥：私钥在这台设备的安全芯片里，每次用都要过指纹、面容或设备密码；公钥登记在 Apollo，
// 与别的通行密钥列在一起，随时可以移除。登记与登录走 Apollo 给网页用的同一套接口（WebAuthn），后端不知道区别。
//
// 不用系统“密码”里的那些：没有付费开发者账号签名的应用，系统不许调用它们。

import CryptoKit
import LocalAuthentication
import SwiftUI

nonisolated struct Passkey: Codable {
    /// 凭证的名字，随机 32 字节。
    var id: Data
    /// Apollo 给账户的句柄，登录时原样交回去。
    var user: Data
    var rp: String
    /// 安全芯片加密过的私钥，拷到别的设备上没有用。
    var chip: Data
    /// 登录页上说清楚是谁的。
    var email: String
}

// MARK: - 登记与登录

extension Passkey {
    private static let file = URL.applicationSupportDirectory.appending(path: "Argus/passkey")

    /// 这台设备上的那一枚。
    static var mine: Passkey? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Passkey.self, from: $0) } }

    static func forget() { try? FileManager.default.removeItem(at: file) }

    private func keep() throws {
        var file = Self.file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        var rules = URLResourceValues()
        rules.isExcludedFromBackup = true
        try file.setResourceValues(rules)
    }

    /// 没有安全芯片，或没设过密码的设备，开不了。
    static var possible: Bool { Chip.soft || SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    /// 这台设备认人的方式：触控 ID、面容 ID，都没有就是设备密码。
    static var how: String {
        let who = LAContext()
        guard who.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return t("pass.code") }
        return switch who.biometryType {
        case .touchID: t("pass.touch")
        case .faceID: t("pass.face")
        default: t("pass.code")
        }
    }

    private struct Started: Decodable { var optionsJson, sessionId: String }
    private struct Options<T: Decodable>: Decodable { var publicKey: T }
    private static func start<T: Decodable>(_ path: String, _ body: [String: String], _ token: String?) async throws -> (T, String) {
        let s: Started = try await Api.run(Api.with(Api.request("passkeys/\(path)/start", key: token, at: Api.account), "POST", body))
        return (try JSONDecoder().decode(Options<T>.self, from: Data(s.optionsJson.utf8)).publicKey, s.sessionId)
    }

    /// 给已经登录的账户登记这台设备。登记不必验人：刚核对过密码。
    static func add(to apollo: Apollo, email: String) async throws {
        struct Asked: Decodable {
            struct Id: Decodable { var id: String }
            var challenge: String
            var rp, user: Id
        }
        let name = "Argus · \(Device.name.prefix(30))"
        let (asked, session): (Asked, String) = try await start("bind", ["name": name], apollo.token)
        let (chip, open) = try Chip.make()
        guard let user = Data(url64: asked.user.id) else { throw ApiError.refused(500) }
        let mine = Passkey(id: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }, user: user, rp: asked.rp.id, chip: chip, email: email)
        let body = ["session_id": session, "credential": try mine.credential(asked.challenge, open), "name": name]
        // 先存后登记：登记成了却没存下，会在账户里留一枚谁也用不了的
        try mine.keep()
        do {
            let _: Api.Nothing = try await Api.run(Api.with(Api.request("passkeys/bind/finish", key: apollo.token, at: Api.account), "POST", body))
        } catch {
            forget()
            throw error
        }
    }

    /// 按一下指纹，换来账户的会话。人自己取消是 canceled。
    func open() async throws -> Apollo {
        struct Asked: Decodable { var challenge: String }
        struct Opened: Decodable { var token: String }
        let (asked, session): (Asked, String) = try await Self.start("login", [:], nil)
        let assertion = try await self.assertion(asked.challenge, Chip.sign(chip, why: t("pass.why")))
        do {
            let got: Opened = try await Api.run(Api.with(Api.request("passkeys/login/finish", at: Api.account), "POST", ["session_id": session, "assertion": assertion]))
            return .init(token: got.token)
        } catch ApiError.signedOut {
            // 在别处移除了
            Self.forget()
            throw Refusal(text: t("pass.gone"))
        }
    }
}

// MARK: - WebAuthn 的写法

nonisolated extension Passkey {
    static let origin = "https://account.jianunifiedsystem.com"

    /// 验过人、人在场；登记时再加“带着公钥”。计数恒为 0：安全芯片不替我们数。
    private func facts(_ flags: UInt8) -> Data {
        var out = Data(SHA256.hash(data: Data(rp.utf8)))
        out.append(contentsOf: [flags, 0, 0, 0, 0])
        return out
    }

    private func client(_ type: String, _ challenge: String) -> Data {
        Data(#"{"type":"webauthn.\#(type)","challenge":"\#(challenge)","origin":"\#(Self.origin)","crossOrigin":false}"#.utf8)
    }

    private func wrap(_ response: [String: String]) throws -> String {
        struct Out: Encodable { var id, rawId: String; var type = "public-key"; var response: [String: String]; var extensions = [String: String]() }
        return String(decoding: try JSONEncoder().encode(Out(id: id.url64, rawId: id.url64, response: response)), as: UTF8.self)
    }

    /// 登记用的：公钥写成 COSE（EC2、ES256、P-256），外面包一层不带证明的 CBOR。`open` 是 x 接 y，64 字节。
    func credential(_ challenge: String, _ open: Data) throws -> String {
        var auth = facts(0x45)
        auth.append(Data(count: 16))
        auth.append(contentsOf: [0, UInt8(id.count)])
        auth.append(id)
        auth.append(contentsOf: [0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
        auth.append(open.prefix(32))
        auth.append(contentsOf: [0x22, 0x58, 0x20])
        auth.append(open.suffix(32))
        // {"fmt": "none", "attStmt": {}, "authData": …}
        var whole = Data([0xa3, 0x63])
        whole.append(contentsOf: "fmt".utf8)
        whole.append(0x64)
        whole.append(contentsOf: "none".utf8)
        whole.append(0x67)
        whole.append(contentsOf: "attStmt".utf8)
        whole.append(contentsOf: [0xa0, 0x68])
        whole.append(contentsOf: "authData".utf8)
        whole.append(contentsOf: [0x58, UInt8(auth.count)])
        whole.append(auth)
        return try wrap(["attestationObject": whole.url64, "clientDataJSON": client("create", challenge).url64])
    }

    func assertion(_ challenge: String, _ sign: @Sendable (Data) async throws -> Data) async throws -> String {
        let auth = facts(0x05), client = client("get", challenge)
        let signature = try await sign(auth + Data(SHA256.hash(data: client)))
        return try wrap(["authenticatorData": auth.url64, "clientDataJSON": client.url64, "signature": signature.url64, "userHandle": user.url64])
    }
}

nonisolated extension Data {
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(url64 s: String) {
        let plain = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

// MARK: - 安全芯片

private nonisolated enum Chip {
    /// 界面测试的机器没有安全芯片，用一把普通的私钥代替；发布的版本里没有这条路。
    static let soft: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["ARGUS_CHIP"] == "soft"
        #else
        false
        #endif
    }()

    /// 一把新的：芯片加密过的私钥，与公钥的 x 接 y。
    static func make() throws -> (chip: Data, open: Data) {
        if soft {
            let key = P256.Signing.PrivateKey()
            return (key.rawRepresentation, key.publicKey.rawRepresentation)
        }
        var failure: Unmanaged<CFError>?
        guard let rule = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], &failure) else { throw failure!.takeRetainedValue() }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: rule)
        return (key.dataRepresentation, key.publicKey.rawRepresentation)
    }

    static func sign(_ chip: Data, why: String) -> @Sendable (Data) async throws -> Data {
        { try await sign($0, chip, why) }
    }

    /// 会弹出指纹或面容并等人，所以不在主线程上做。
    @concurrent
    private static func sign(_ what: Data, _ chip: Data, _ why: String) async throws -> Data {
        if soft { return try P256.Signing.PrivateKey(rawRepresentation: chip).signature(for: what).derRepresentation }
        let who = LAContext()
        who.localizedReason = why
        let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: chip, authenticationContext: who)
        do {
            return try key.signature(for: what).derRepresentation
        } catch {
            throw ApiError.canceled
        }
    }
}

// MARK: - 界面

/// 用指纹或面容继续。登录页与账户页都用它。
struct PasskeyButton: View {
    var busy: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Label(t("pass.use", ["how": Passkey.how]), systemImage: Passkey.how == t("pass.face") ? "faceid" : Passkey.how == t("pass.touch") ? "touchid" : "person.badge.key")
                    .opacity(busy ? 0 : 1)
                if busy { ProgressView().controlSize(.small) }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
    }
}

/// 刚用密码登录完，问一次要不要下回按指纹就进。
struct PasskeyOffer: ViewModifier {
    @Environment(Argus.self) private var argus
    @AppStorage("account.email") private var email = ""
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .alert(t("pass.offer", ["how": Passkey.how]), isPresented: .init { argus.offer != nil } set: { if !$0 { argus.offer = nil } }, presenting: argus.offer) { apollo in
                Button(t("pass.enable")) {
                    Task {
                        do { try await Passkey.add(to: apollo, email: email) } catch { failure = explain(error) }
                    }
                }
                Button(t("pass.later"), role: .cancel) {}
            } message: { _ in Text(t("pass.offer_body")) }
            .alert(t("pass.failed"), isPresented: .init { failure != nil } set: { if !$0 { failure = nil } }) {} message: { Text(failure ?? "") }
    }
}
