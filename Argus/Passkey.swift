// 用系统“密码”里的通行密钥登录：系统弹出它自己的选择与指纹，验证走 Apollo 给网页用的同一套接口（WebAuthn）。
//
// 系统只许付费开发者账号签名的应用这么做，所以入口先藏着；有了账号，照 README 打开 SYSTEM_PASSKEYS 就显示。
// 还没有在真机上跑过。

import AuthenticationServices
import SwiftUI

enum Passkey {
    /// 应用有没有那项权限。没有却去调用，系统只会拒绝，所以不显示入口。
    static let ready = Bundle.main.object(forInfoDictionaryKey: "SystemPasskeys") as? String == "YES"

    /// 换来账户的会话。人自己取消是 canceled。
    static func open(_ sheet: AuthorizationController) async throws -> Apollo {
        struct Started: Decodable { var optionsJson, sessionId: String }
        struct Opened: Decodable { var token: String }
        let start: Started = try await Api.run(Api.with(Api.request("passkeys/login/start", at: Api.account), "POST", [String: String]()))
        let request = try ask(start.optionsJson)
        let result: ASAuthorizationResult
        do {
            result = try await sheet.performRequest(request)
        } catch let e as ASAuthorizationError where e.code == .canceled {
            throw ApiError.canceled
        }
        guard case .passkeyAssertion(let x) = result else { throw ApiError.canceled }
        let answer = try wrap(id: x.credentialID, auth: x.rawAuthenticatorData, client: x.rawClientDataJSON, signature: x.signature, user: x.userID)
        do {
            let got: Opened = try await Api.run(Api.with(Api.request("passkeys/login/finish", at: Api.account), "POST", ["session_id": start.sessionId, "assertion": answer]))
            return .init(token: got.token)
        } catch ApiError.signedOut {
            throw Refusal(text: t("app.passkey_unknown"))
        }
    }

    /// Apollo 出的题，换成给系统的请求。
    static func ask(_ options: String) throws -> ASAuthorizationPlatformPublicKeyCredentialAssertionRequest {
        struct Options: Decodable {
            struct Key: Decodable { var challenge, rpId: String }
            var publicKey: Key
        }
        let key = try JSONDecoder().decode(Options.self, from: Data(options.utf8)).publicKey
        guard let challenge = Data(url64: key.challenge) else { throw ApiError.refused(500) }
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: key.rpId).createCredentialAssertionRequest(challenge: challenge)
        request.userVerificationPreference = .required
        return request
    }

    /// 系统的回答，写成网页里 PublicKeyCredential 的样子。
    static func wrap(id: Data, auth: Data, client: Data, signature: Data, user: Data) throws -> String {
        struct Out: Encodable {
            var id, rawId: String
            var type = "public-key"
            var response: [String: String]
            var extensions = [String: String]()
        }
        let response = ["authenticatorData": auth.url64, "clientDataJSON": client.url64, "signature": signature.url64, "userHandle": user.url64]
        return String(decoding: try JSONEncoder().encode(Out(id: id.url64, rawId: id.url64, response: response)), as: UTF8.self)
    }
}

/// base64url，不带末尾的等号。
nonisolated extension Data {
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(url64 s: String) {
        let plain = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
