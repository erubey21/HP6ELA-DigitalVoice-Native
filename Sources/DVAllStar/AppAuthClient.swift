// SPDX-License-Identifier: GPL-3.0-or-later
// AllStarLink App Authentication client (ASL002, asl-standards 34be0335).
//  POST https://api.allstarlink.org/v1/appauth/request  {"username","password","client-id","request-id"}
//  → HTTP 200 {"status": true|false, "auth-token": "<sha256 hex>"|null, "request-id": …}; HTTP 429 when rate-limited.
// Rules applied here: the client-id is a UUIDv4 generated once per installation and persisted (it is telemetry, not a
// credential); at most one request per second per client-id; a token is one-time use, requested right before each
// call and considered consumed once the call is placed. The password is never logged, never put in a URL and never
// kept by this type beyond the request body.
import Foundation

public enum AppAuthError: Error, Equatable, LocalizedError {
    case denied
    case rateLimited
    case malformedResponse
    case http(Int)
    case transport(String)
    case noCredentials
    case keychain(String)
    public var errorDescription: String? {
        switch self {
        case .denied: return "AllStarLink rechazó la autenticación (usuario o contraseña del portal, o indicativo sin validar)"
        case .rateLimited: return "AllStarLink limita las solicitudes de token (HTTP 429): espere unos segundos"
        case .malformedResponse: return "respuesta de AllStarLink no válida"
        case .http(let c): return "AllStarLink respondió HTTP \(c)"
        case .transport(let m): return "sin conexión con api.allstarlink.org: \(m)"
        case .noCredentials: return "falta la contraseña del portal AllStarLink en el llavero (Ajustes → AllStarLink)"
        case .keychain(let m): return "no se pudo leer la contraseña del portal en el llavero: \(m)"
        }
    }
}

/// HTTP POST seam, so tests never reach the network.
public protocol AppAuthHTTP: Sendable {
    func post(_ url: URL, body: Data) async throws -> (status: Int, body: Data)
}

public struct URLSessionAppAuthHTTP: AppAuthHTTP {
    public init() {}
    public func post(_ url: URL, body: Data) async throws -> (status: Int, body: Data) {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = body
        let cfg = URLSessionConfiguration.ephemeral          // no cookies, no cache, no credential storage
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (d, resp) = try await session.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
}

public actor AppAuthClient {
    public static let endpointString = "https://api.allstarlink.org/v1/appauth/request"
    private let http: AppAuthHTTP
    private let endpoint: URL?
    private var lastRequest: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    public private(set) var requests = 0

    public init(http: AppAuthHTTP = URLSessionAppAuthHTTP(), endpoint: String = AppAuthClient.endpointString) {
        self.http = http
        self.endpoint = URL(string: endpoint)
    }

    /// Persistent per-installation client-id (UUIDv4, lower case). Created on first use.
    public static func clientID(defaults: UserDefaults = .standard, key: String = "allstarClientID") -> String {
        if let s = defaults.string(forKey: key), UUID(uuidString: s) != nil { return s.lowercased() }
        let s = UUID().uuidString.lowercased()            // Foundation's UUID() is version 4 (random)
        defaults.set(s, forKey: key)
        return s
    }

    static func isToken(_ s: String) -> Bool { s.count == 64 && s.allSatisfy { $0.isHexDigit } }

    public func requestToken(username: String, password: String, clientID: String) async throws -> String {
        guard let url = endpoint else { throw AppAuthError.transport("URL") }
        guard !password.isEmpty else { throw AppAuthError.noCredentials }
        let user = username.uppercased()
        guard AllStarProfile.isValidCallsign(user), password.count <= 64, UUID(uuidString: clientID) != nil else { throw AppAuthError.denied }
        if let last = lastRequest {                         // ASL002: 1 request/s per client-id
            let wait = Duration.milliseconds(1100) - (clock.now - last)
            if wait > .zero { try await Task.sleep(for: wait) }
        }
        lastRequest = clock.now
        requests += 1
        let rid = String(UUID().uuidString.prefix(8)).lowercased()
        let body = try JSONSerialization.data(withJSONObject: ["username": user, "password": password, "client-id": clientID,
                                                               "request-id": rid], options: [.sortedKeys])
        let resp: (status: Int, body: Data)
        do { resp = try await http.post(url, body: body) } catch { throw AppAuthError.transport(error.localizedDescription) }
        return try Self.parse(status: resp.status, body: resp.body, requestID: rid)
    }

    static func parse(status: Int, body: Data, requestID: String) throws -> String {
        if status == 429 { throw AppAuthError.rateLimited }
        guard status == 200 else { throw AppAuthError.http(status) }
        // "status" must be a JSON boolean (a number 1 is not accepted as true).
        guard let obj = try? JSONSerialization.jsonObject(with: body), let d = obj as? [String: Any],
              let num = d["status"] as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() else { throw AppAuthError.malformedResponse }
        let ok = num.boolValue
        if let echoed = d["request-id"] as? String, echoed != requestID { throw AppAuthError.malformedResponse }
        guard ok else { throw AppAuthError.denied }
        guard let tok = d["auth-token"] as? String, isToken(tok) else { throw AppAuthError.malformedResponse }
        return tok
    }
}
