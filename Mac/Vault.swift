// 两把钥匙在 Mac 上放哪：由安全隔区加密，存成应用资料夹里的两个文件。
// 不用钥匙串，因为没有付费证书的应用每次更新签名都会变，钥匙串会当它是另一个应用，一遍遍问登录密码。
// 加密用的私钥出不了这块芯片，文件拷到别的机器上打不开。改东西时不另外问指纹或密码：Mac 解锁着，就当是本人。

import CryptoKit
import LocalAuthentication
import SwiftUI

enum Keychain {
    private static let folder = URL.applicationSupportDirectory.appending(path: "Argus")

    static var key: String? {
        get { try? open("key", LAContext()) }
        set { keep(newValue, "key", .privateKeyUsage) }
    }

    static func keep(edit: String?) {
        keep(nil, "edit", .privateKeyUsage)
        keep(edit, "change", .privateKeyUsage)
    }

    /// 旧版存的那把（edit）开一次要过指纹或密码；过了就换成不问的存法，以后不再弹。等人的事不在主线程上做。
    @concurrent
    nonisolated static func edit(why: String) async throws -> String {
        let hand = LAContext()
        hand.localizedReason = why
        do {
            return try open("change", hand)
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            // 往下试旧的那把
        } catch {
            throw ApiError.locked
        }
        do {
            let key = try open("edit", hand)
            await MainActor.run { keep(edit: key) }
            return key
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            throw ApiError.locked
        } catch {
            throw ApiError.canceled
        }
    }

    // MARK: 加密与打开

    private nonisolated struct Box: Codable { var chip, seed, sealed: Data }
    private nonisolated static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256

    private static func keep(_ text: String?, _ name: String, _ gate: SecAccessControlCreateFlags) {
        let file = folder.appending(path: name)
        try? FileManager.default.removeItem(at: file)
        guard let text else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try seal(text, gate, name).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            // 存不下来，这次仍能用，下次打开要重新登录
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// 每次都换一把新的私钥；加密只用得到公钥，所以不必验人。
    static func seal(_ text: String, _ gate: SecAccessControlCreateFlags, _ name: String) throws -> Data {
        var failure: Unmanaged<CFError>?
        guard let rule = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, gate, &failure) else { throw failure!.takeRetainedValue() }
        let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: rule)
        var out = try HPKE.Sender(recipientKey: chip.publicKey, ciphersuite: suite, info: Data(name.utf8))
        return try JSONEncoder().encode(Box(chip: chip.dataRepresentation, seed: out.encapsulatedKey, sealed: out.seal(Data(text.utf8))))
    }

    nonisolated static func unseal(_ data: Data, _ who: LAContext, _ name: String) throws -> String {
        let box = try JSONDecoder().decode(Box.self, from: data)
        let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: box.chip, authenticationContext: who)
        var back = try HPKE.Recipient(privateKey: chip, ciphersuite: suite, info: Data(name.utf8), encapsulatedKey: box.seed)
        return try String(decoding: back.open(box.sealed), as: UTF8.self)
    }

    private nonisolated static func open(_ name: String, _ who: LAContext) throws -> String {
        try unseal(Data(contentsOf: URL.applicationSupportDirectory.appending(path: "Argus/\(name)")), who, name)
    }
}
