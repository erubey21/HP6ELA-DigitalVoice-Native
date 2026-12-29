// SPDX-License-Identifier: GPL-3.0-or-later
// DPlus registration, as ircDDBGateway's CDPlusAuthenticator: one TCP connection to auth.dstargateway.org:20001 with the
// callsign (no password, nothing stored), then the server's list is read to the end. REF reflectors accept a DPlus
// login only from addresses registered this way. Used only when the operator links to a REF reflector over DPlus.
import CDVDSTAR
import Foundation
import Network

public struct DPlusRegistration: Equatable, Sendable {
    public var packets: Int
    public var entries: UInt32
    public var activeReflectors: UInt32
    public init(packets: Int, entries: UInt32, activeReflectors: UInt32) {
        self.packets = packets; self.entries = entries; self.activeReflectors = activeReflectors
    }
}

public enum DPlusAuthenticator {
    public static let host = "auth.dstargateway.org"
    public static let port: UInt16 = 20001

    public enum Failure: Error, LocalizedError {
        case network(String), malformed, empty
        public var errorDescription: String? {
            switch self {
            case .network(let s): return s
            case .malformed: return "respuesta no válida del servidor de registro"
            case .empty: return "el servidor de registro no envió la lista (¿indicativo no registrado?)"
            }
        }
    }

    /// Parses the reply (exposed for tests).
    public static func parse(_ data: Data) -> Result<DPlusRegistration, Error> {
        var e: UInt32 = 0, a: UInt32 = 0
        let n = data.withUnsafeBytes { raw -> Int32 in
            guard let b = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return dsn_parse_dplus_auth(b, data.count, &e, &a)
        }
        if n < 0 { return .failure(Failure.malformed) }
        if n == 0 { return .failure(Failure.empty) }
        return .success(DPlusRegistration(packets: Int(n), entries: e, activeReflectors: a))
    }

    public static func request(callsign: String) -> Data {
        var b = [UInt8](repeating: 0, count: 56)
        _ = dsn_build_dplus_auth(callsign, &b)
        return Data(b)
    }

    /// Registers `callsign`; completes once (on an internal queue) within `timeout` seconds.
    public static func register(callsign: String, completion: @escaping @Sendable (Result<DPlusRegistration, Error>) -> Void) {
        register(callsign: callsign, timeout: 15, completion: completion)
    }

    public static func register(callsign: String, timeout: TimeInterval,
                                completion: @escaping @Sendable (Result<DPlusRegistration, Error>) -> Void) {
        let q = DispatchQueue(label: "net.hp6ela.dstar.dplus-auth")
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        final class State: @unchecked Sendable { var data = Data(); var done = false }
        let st = State()
        func finish(_ r: Result<DPlusRegistration, Error>) {
            guard !st.done else { return }
            st.done = true
            conn.cancel()
            completion(r)
        }
        func readMore() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { chunk, _, complete, error in
                if let chunk { st.data.append(chunk) }
                if complete || error != nil { finish(parse(st.data)); return }
                if st.data.count > 4 * 1024 * 1024 { finish(parse(st.data)); return }
                readMore()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: request(callsign: callsign), completion: .contentProcessed { e in
                    if let e { finish(.failure(Failure.network(e.localizedDescription))) } else { readMore() }
                })
            case .failed(let e): finish(.failure(Failure.network(e.localizedDescription)))
            case .waiting(let e): finish(.failure(Failure.network(e.localizedDescription)))
            default: break
            }
        }
        conn.start(queue: q)
        q.asyncAfter(deadline: .now() + timeout) {
            // The server closes the connection after the list; a long silence keeps what arrived.
            if st.data.isEmpty { finish(.failure(Failure.network("tiempo de espera agotado"))) } else { finish(parse(st.data)) }
        }
    }
}
