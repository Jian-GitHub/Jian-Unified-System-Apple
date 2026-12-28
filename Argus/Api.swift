// 与 Argus 后端的往来：数据形状、请求、登录、钥匙串。形状与网页那一份（Jian-Unified-System-Vue/argus/src/api.ts）一致，
// 字段名由解码器从 net_in 换成 netIn。

import AuthenticationServices
import CryptoKit
import SwiftUI

// MARK: - 数据形状

struct Snapshot: Decodable {
    var now: Double
    var servers: [Server]
    var services: [Service]
    var openIncidents: Int
}

struct Server: Decodable, Identifiable {
    var id: Int
    var name: String
    var region: String
    var plan: String
    var expiresOn: String?
    var online: Bool
    /// Unix 秒；0 = 从未上报。
    var lastSeen: Double
    var host: Host?
    var state: Reading?
}

struct Host: Decodable {
    var os, kernel, arch, cpu, agent: String
    var cores: Int
    var memTotal, swapTotal, diskTotal, boot: Double
}

/// 此刻的读数。容量是字节，速率是字节每秒，netIn / netOut 是开机以来的累计。
struct Reading: Decodable {
    var cpu, mem, swap, disk: Double
    var load: [Double]
    var netIn, netOut, netInSpeed, netOutSpeed: Double
    var tcp, udp, procs: Int
    var temp: Double?
}

struct Service: Decodable, Identifiable {
    enum Health: String, Decodable { case waiting, up, partial, down }
    /// 一个探测点最近一次的结果；from 0 = 面板自己。
    struct Eye: Decodable, Identifiable {
        var from: Int
        var up: Bool
        var at, latencyMs: Double
        var detail: String
        var id: Int { from }
    }
    var id: Int
    var name, kind, target, expect: String
    var everyS: Double
    var servers: [Int]
    var paused: Bool
    var health: Health
    var latencyMs: Double?
    var certDays: Int?
    var eyes: [Eye]
}

struct History: Decodable {
    struct Point: Decodable {
        var at, cpu, mem, swap, disk, load, netIn, netOut, tcp, udp, procs: Double
    }
    var step: Double
    var points: [Point]

    /// 接上新的一点；中间隔得久（应用放过后台、连接断过）就接不上，返回空，要重新取一次。
    func followed(by p: Point) -> History? {
        guard let last = points.last else { return .init(step: step, points: [p]) }
        guard p.at > last.at else { return self }
        guard p.at - last.at <= step * 2.5 else { return nil }
        return .init(step: step, points: points.suffix(199) + [p])
    }
}

/// 服务 → 每天 [几天前, 成功, 失败, 平均毫秒]。
typealias Uptime = [String: [[Double]]]

struct Latency: Decodable {
    struct Line: Decodable {
        var service, prober: Int
        /// [时刻, 平均毫秒（全失败为空）, 失败占比]
        var points: [[Double?]]
    }
    var step: Double
    var series: [Line]
}

struct Incident: Decodable, Identifiable {
    var id: Int
    /// rule、service、cert
    var kind: String
    var subjectId: Int
    var subject, metric: String
    var above, value: Double?
    var detail: String
    var openedAt: Double
    var closedAt: Double?
}

struct Ledger: Decodable {
    var open, past: [Incident]
    var more: Bool
}

struct Flow: Decodable {
    var at: Double
    /// 有没有东西可看：接着集群，或者有探针在数 nginx。
    var configured, cluster, kubernetes: Bool
    var nodes: [FlowNode]
    var edges: [FlowEdge]
}

struct FlowNode: Decodable, Identifiable, Hashable {
    var id: String
    /// workload、service、outside、unknown、site、port、visitors
    var kind: String
    var ns: String
    var server: Int?
    var name: String
    var rpsIn, failedIn, rpsOut, bytesIn, bytesOut: Double
    var replicas: [Int]?
    var meshed: Bool?
    var health: Service.Health
}

struct FlowEdge: Decodable, Identifiable, Hashable {
    var from, to: String
    var protocols: [String]
    var rps, refused, failed, bytes: Double
    var codes: [String: Double]
    var p50, p95, p99: Double?
    var secure: Bool?
    var id: String { "\(from)>\(to)" }
    var failing: Double { rps > 0 ? failed / rps : 0 }
}

struct FlowCurve: Decodable {
    struct Point: Decodable {
        var at, ok, refused, failed, bytes: Double
        var p50, p95, p99: Double?
    }
    var from, to, step: Double
    var points: [Point]
}

struct Pod: Decodable, Identifiable {
    var name, phase, node, trouble: String
    var images: [String]
    var ready: Bool
    var restarts: Int
    var since: Double
    var id: String { name }
}

struct NodeDetail: Decodable {
    struct PodLine: Decodable {
        var pod: String
        var points: [[Double]]
    }
    struct Usage: Decodable { var cpu, mem: [PodLine] }
    var node: FlowNode
    var peers: [FlowNode]
    var edges: [FlowEdge]
    /// 曲线画的是进来的流量；没有进来的，画出去的。
    var inward: Bool
    var curve: FlowCurve
    var usage: Usage?
    var pods: [Pod]
}

struct EdgeDetail: Decodable {
    var from, to: FlowNode
    var edge: FlowEdge?
    var curve: FlowCurve
}

struct Person: Codable {
    struct Name: Codable { var given, middle, family: String }
    var displayName: String
    var name: Name

    /// 顺序与空格由系统按名字的文字决定：汉字姓在前、不加空格。
    var full: String {
        var n = PersonNameComponents()
        n.givenName = name.given
        n.middleName = name.middle.isEmpty ? nil : name.middle
        n.familyName = name.family
        let s = n.formatted(.name(style: .long)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? displayName : s
    }
}

struct Phone: Decodable, Identifiable {
    var id: Int
    var name: String
    var bell, here: Bool
}

// MARK: - 请求

enum ApiError: Error {
    /// 钥匙不认了：在网页里移除了这台手机，或 90 天没打开。
    case signedOut
    case refused(Int)
    case unreachable
}

struct Api {
    var key: String

    static let site: URL = {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["ARGUS_URL"], let u = URL(string: s) { return u }
        #endif
        return URL(string: "https://argus.jianunifiedsystem.com")!
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private struct Envelope<T: Decodable>: Decodable { var data: T }
    struct Nothing: Decodable {}

    static func request(_ path: String, _ query: [String: String] = [:], key: String? = nil) -> URLRequest {
        var url = site.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return r
    }

    static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw ApiError.signedOut }
        guard (200..<300).contains(status) else { throw ApiError.refused(status) }
    }

    static func run<T: Decodable>(_ r: URLRequest) async throws -> T {
        do {
            let (data, response) = try await URLSession.shared.data(for: r)
            try check(response)
            return try decoder.decode(Envelope<T>.self, from: data).data
        } catch is URLError {
            try Task.checkCancellation()
            throw ApiError.unreachable
        }
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await Self.run(Self.request(path, query, key: key))
    }

    @discardableResult
    func send<T: Decodable>(_ method: String, _ path: String, _ body: [String: String] = [:], as: T.Type = Nothing.self) async throws -> T {
        var r = Self.request(path, key: key)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        return try await Self.run(r)
    }

    /// 实时画面：服务器每 2 秒推一帧。
    func live() async throws -> AsyncLineSequence<URLSession.AsyncBytes> {
        var r = Self.request("live", key: key)
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: r)
        try Self.check(response)
        return bytes.lines
    }
}

// MARK: - 登录

/// 在系统的登录窗口里走完 Apollo，拿一次性的码与自己藏着的 verifier 换一把 90 天的钥匙。
/// 码从 argus:// 回来，别的应用即使截到，没有 verifier 也换不了。
enum SignIn {
    struct Granted: Decodable {
        var token: String
        var person: Person
    }

    static func go(_ web: WebAuthenticationSession) async throws -> Granted {
        let verifier = SymmetricKey(size: .bits256).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let start = Api.request("auth/start", ["app": challenge]).url!
        let back = try await web.authenticate(using: start, callbackURLScheme: "argus")
        let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems
        guard let code = items?.first(where: { $0.name == "code" })?.value else { throw ApiError.refused(403) }
        var r = Api.request("phone/claim")
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["code": code, "verifier": verifier, "name": UIDevice.current.name, "model": model])
        return try await Api.run(r)
    }

    /// 例如 iPhone18,1。
    private static var model: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// 钥匙串里的一格。只在这台设备上，不进备份；锁屏之后仍读得到。
enum Keychain {
    private static let slot: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "argus", kSecAttrAccount: "key",
    ]

    static var key: String? {
        get {
            var out: CFTypeRef?
            let ask = slot.merging([kSecReturnData: true]) { a, _ in a }
            guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            SecItemDelete(slot as CFDictionary)
            guard let newValue else { return }
            let item = slot.merging([
                kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]) { a, _ in a }
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
