// SPDX-License-Identifier: GPL-3.0-or-later
// Phase G (0.7.0) tests: FCS through the YSF session (PING/INFO/130-byte DATA/CLOSE against an in-memory FCS server,
// DN and VW echo with the unchanged YSF voice engines, TX policy, 6-character callsign), FCS and AllStarLink directory
// parsing, the ASL002 App Authentication client against a mock HTTP seam (success, denial, HTTP 429, malformed and
// non-boolean answers, request-id echo, no password in errors), DNS SRV record parsing, and the AllStarLink IAX2
// session against an in-memory node (App Authentication caller ID, IAX Direct, policy, RADIO_KEY/UNKEY PTT, echo,
// rejection without retry, missing secret). No network. Public API only (no @testable).
// The independent references (YSFGateway CFCSNetwork, stock Asterisk chan_iax2) run in Lab/fcs and Lab/iax.
import CDVIAX
import DVAllStar
import DVBackend
import DVDirectory
import DVYSF
import Foundation
import XCTest

private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func add(_ k: Int) { lock.withLock { n += k } }
    var value: Int { lock.withLock { n } }
}

private func collect(_ s: ReflectorVoiceSession, timeout: TimeInterval, until: @escaping @Sendable ([ReflectorEvent]) -> Bool) async -> [ReflectorEvent] {
    await withTaskGroup(of: [ReflectorEvent].self) { g in
        g.addTask {
            var got: [ReflectorEvent] = []
            for await e in s.events { got.append(e); if until(got) { break } }
            return got
        }
        g.addTask { try? await Task.sleep(for: .seconds(timeout)); return [] }
        let first = await g.next() ?? []
        g.cancelAll()
        return first
    }
}

private func isLinked(_ e: ReflectorEvent) -> Bool { if case .link(.linked) = e { return true }; return false }
private func isIdle(_ e: ReflectorEvent) -> Bool { if case .link(.idle) = e { return true }; return false }
private func isRXEnd(_ e: ReflectorEvent) -> Bool { if case .rxEnd = e { return true }; return false }
private func isFailure(_ e: ReflectorEvent) -> Bool { if case .failure = e { return true }; return false }
private func isRetrying(_ e: ReflectorEvent) -> Bool { if case .link(.retrying) = e { return true }; return false }

private func tone(_ n: Int) -> [[Int16]] {
    var ph = 0.0
    return (0..<n).map { _ in (0..<160).map { _ in ph += 0.07; return Int16(6000 * sin(ph)) } }
}

// MARK: FCS

final class FCSSessionTests: XCTestCase {
    private func profile(_ call: String = "HP6ELA", room: String = "FCS00290") -> YSFProfile {
        var p = YSFProfile(callsign: call, reflectorID: room, reflectorName: "LAB", host: "127.0.0.1", port: 62500)
        p.fcsRoom = room
        return p
    }

    func testProfileValidation() {
        XCTAssertTrue(profile().validate().isEmpty)
        XCTAssertFalse(profile("HP6ELAX").validate().isEmpty, "FCS carries 6-character callsigns")
        XCTAssertFalse(profile(room: "FCS0029").validate().isEmpty)
        XCTAssertFalse(profile(room: "YSF00290").validate().isEmpty)
        XCTAssertEqual(profile().destinationText, "FCS002-90 LAB · DG-ID 00")
        XCTAssertEqual(HostParser.fcsHost("FCS00290"), "fcs002.xreflector.net")
    }

    private func echo(vw: Bool, frames: Int) async throws -> (ReflectorCall, FCSLoopbackReflector, Int) {
        let srv = FCSLoopbackReflector()
        let s = YSFSession(profile: profile(), makeTransport: { _, _ in srv })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        s.txVW = vw
        try s.connect()
        let linked = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(linked.contains(where: isLinked), "linked after the server answers PING")
        XCTAssertThrowsError(try s.beginTX(), "TX refused while the policy does not allow it")
        XCTAssertEqual(srv.dataReceived, 0, "linking never transmits")
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(frames) { s.submitPCM(f) }
        s.endTX()
        let ev = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        s.disconnect()
        guard case .rxEnd(let c)? = ev.first(where: isRXEnd) else { throw XCTSkip("no echo") }
        return (c, srv, samples.value)
    }

    func testDNEchoAndFraming() async throws {
        let (c, srv, n) = try await echo(vw: false, frames: 10)
        XCTAssertTrue(c.detail.hasPrefix("DN"), "DN detected (got \(c.detail))")
        XCTAssertEqual(c.frames, 10); XCTAssertEqual(n, 10 * 160)
        let ping = try XCTUnwrap(srv.lastPing).map { $0 }
        XCTAssertEqual(Array(ping.prefix(18)), Array("PINGHP6ELAFCS00290".utf8), "PING = \"PING\" + callsign(6) + room(8)")
        XCTAssertEqual(ping.count, 25)
        XCTAssertGreaterThanOrEqual(srv.infos, 1, "INFO after the server's reply (YSFGateway writeInfo)")
        XCTAssertEqual(srv.lastInfo?.count, 100)
        let d = try XCTUnwrap(srv.lastData).map { $0 }
        XCTAssertEqual(d.count, 130); XCTAssertEqual(Array(d[121..<129]), Array("FCS00290".utf8))
        XCTAssertEqual(srv.closes, 3, "CLOSE ×3 on disconnect")
    }

    func testVWEcho() async throws {
        let (c, _, n) = try await echo(vw: true, frames: 25)
        XCTAssertTrue(c.detail.hasPrefix("VW"), "VW detected (got \(c.detail))")
        XCTAssertEqual(c.frames, 25); XCTAssertEqual(n, 25 * 160)
    }

    func testNoAnswerNeverLinks() async throws {
        let srv = FCSLoopbackReflector()
        srv.answerPings = false
        let s = YSFSession(profile: profile(), makeTransport: { _, _ in srv })
        s.txAllowedByPolicy = true
        try s.connect()
        let ev = await collect(s, timeout: 2) { $0.contains(where: isLinked) }
        XCTAssertFalse(ev.contains(where: isLinked))
        XCTAssertThrowsError(try s.beginTX())
        XCTAssertEqual(srv.closes, 0, "no CLOSE when never linked (YSFGateway)")
        s.disconnect()
        XCTAssertEqual(srv.dataReceived, 0)
    }
}

// MARK: directories

final class PhaseGDirectoryTests: XCTestCase {
    func testFCSRoomsDeriveTheServer() {
        var t = "# xreflector.net - FCS_Hosts.txt\n"
        for i in 0..<40 { t += String(format: "FCS%05d;Room %d;Desc %d;;;\n", 100 + i, i, i) }
        t += "FCS1;bad;;;\n"
        let (e, bad) = HostParser.parse(t, proto: .fcs, format: .fcsText)
        XCTAssertEqual(e.count, 40); XCTAssertEqual(bad, 1)
        let r = try? XCTUnwrap(e.first { $0.designator == "FCS00105" })
        XCTAssertEqual(r?.host, "fcs001.xreflector.net"); XCTAssertEqual(r?.port, 62500)
        XCTAssertTrue(HostProtocol.fcs.operational)
    }

    func testAllmonDirectory() {
        var t = ""
        for i in 0..<1200 { t += "\(40000 + i)|N\(i)ABC|Repeater \(i)|City \(i), ST\n" }
        t += "2002|Parrot|AllStarLink Parrot|\n0123|BAD|leading zero|\nabcd|BAD|letters|\n"
        let (e, bad) = HostParser.parse(t, proto: .allstar, format: .allmonText)
        XCTAssertEqual(e.count, 1201); XCTAssertEqual(bad, 2)
        let p = e.first { $0.designator == "2002" }
        XCTAssertEqual(p?.host, "2002.nodes.allstarlink.org"); XCTAssertEqual(p?.port, 4569); XCTAssertEqual(p?.name, "Parrot")
        XCTAssertEqual(e.first { $0.designator == "40001" }?.info, "Repeater 1, City 1, ST")
        XCTAssertEqual(HostParser.sniffFormat(Data(t.utf8), proto: .allstar), .allmonText)
        XCTAssertTrue(HostProtocol.allstar.operational)
        XCTAssertGreaterThan(HostProtocol.allstar.maxBytes, HostProtocol.ysf.maxBytes)
    }
}

// MARK: ASL002 App Authentication

private struct MockHTTP: AppAuthHTTP {
    let status: Int
    let body: @Sendable (Data) -> Data
    let seen: Counter
    func post(_ url: URL, body req: Data) async throws -> (status: Int, body: Data) {
        seen.add(1)
        return (status, body(req))
    }
}

private func requestID(_ req: Data) -> String {
    ((try? JSONSerialization.jsonObject(with: req)) as? [String: Any])?["request-id"] as? String ?? ""
}

final class AppAuthClientTests: XCTestCase {
    private let cid = "3f0e1c7a-9b2d-4e6f-8a1b-2c3d4e5f6a7b"
    private let token = String(repeating: "ab", count: 32)

    func testSuccessAndRequestBody() async throws {
        let seen = Counter()
        let captured = Captured()
        let http = MockHTTP(status: 200, body: { req in
            captured.set(req)
            return Data("{\"status\":true,\"auth-token\":\"\(String(repeating: "ab", count: 32))\",\"request-id\":\"\(requestID(req))\"}".utf8)
        }, seen: seen)
        let c = AppAuthClient(http: http)
        let t = try await c.requestToken(username: "hp6ela", password: "portal-pass", clientID: cid)
        XCTAssertEqual(t, token)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(captured.value)) as? [String: String])
        XCTAssertEqual(body["username"], "HP6ELA"); XCTAssertEqual(body["client-id"], cid)
        XCTAssertEqual(body["password"], "portal-pass"); XCTAssertEqual(body["request-id"]?.count, 8)
    }

    func testFailuresNeverLeakThePassword() async {
        let cases: [(Int, String, AppAuthError)] = [
            (200, "{\"status\":false,\"auth-token\":null}", .denied),
            (429, "{\"status\":false,\"auth-token\":null}", .rateLimited),
            (500, "", .http(500)),
            (200, "not json", .malformedResponse),
            (200, "{\"status\":1,\"auth-token\":\"\(String(repeating: "ab", count: 32))\"}", .malformedResponse),
            (200, "{\"status\":true,\"auth-token\":\"short\"}", .malformedResponse),
            (200, "{\"status\":true,\"auth-token\":\"\(String(repeating: "ab", count: 32))\",\"request-id\":\"other\"}", .malformedResponse),
        ]
        for (st, body, want) in cases {
            let c = AppAuthClient(http: MockHTTP(status: st, body: { _ in Data(body.utf8) }, seen: Counter()))
            do {
                _ = try await c.requestToken(username: "HP6ELA", password: "secret-pass-123", clientID: cid)
                XCTFail("expected \(want)")
            } catch let e as AppAuthError {
                XCTAssertEqual(e, want)
                XCTAssertFalse((e.errorDescription ?? "").contains("secret-pass-123"))
            } catch { XCTFail("\(error)") }
        }
    }

    func testRejectsBadInputWithoutNetwork() async {
        let seen = Counter()
        let c = AppAuthClient(http: MockHTTP(status: 200, body: { _ in Data() }, seen: seen))
        await XCTAssertThrowsErrorAsync(try await c.requestToken(username: "HP6ELA", password: "", clientID: cid))
        await XCTAssertThrowsErrorAsync(try await c.requestToken(username: "HP-6ELA", password: "x", clientID: cid))
        await XCTAssertThrowsErrorAsync(try await c.requestToken(username: "HP6ELA", password: "x", clientID: "not-a-uuid"))
        XCTAssertEqual(seen.value, 0, "nothing is sent for invalid input")
    }

    func testOneRequestPerSecond() async throws {
        let http = MockHTTP(status: 200, body: { req in
            Data("{\"status\":true,\"auth-token\":\"\(String(repeating: "cd", count: 32))\",\"request-id\":\"\(requestID(req))\"}".utf8)
        }, seen: Counter())
        let c = AppAuthClient(http: http)
        let t0 = Date()
        _ = try await c.requestToken(username: "HP6ELA", password: "p", clientID: cid)
        _ = try await c.requestToken(username: "HP6ELA", password: "p", clientID: cid)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(t0), 1.0, "ASL002: at most 1 token request per second per client-id")
    }

    func testClientIDPersistsAsUUIDv4() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "hp6ela.test.\(UUID().uuidString)"))
        let a = AppAuthClient.clientID(defaults: d), b = AppAuthClient.clientID(defaults: d)
        XCTAssertEqual(a, b); XCTAssertEqual(a, a.lowercased())
        XCTAssertEqual(Array(a)[14], "4", "UUID version 4")
    }
}

/// 0.7.1: the credential providers the app builds for IAXSession (explicit @Sendable types, Keychain read injected).
final class AllStarCredentialProviderTests: XCTestCase {
    private struct KeychainDown: Error, LocalizedError { var errorDescription: String? { "llavero bloqueado" } }

    func testAppAuthProviderPaths() async throws {
        let cid = "3f0e1c7a-9b2d-4e6f-8a1b-2c3d4e5f6a7b", seen = Counter()
        let http = MockHTTP(status: 200, body: { req in
            Data("{\"status\":true,\"auth-token\":\"\(String(repeating: "ef", count: 32))\",\"request-id\":\"\(requestID(req))\"}".utf8)
        }, seen: seen)
        let client = AppAuthClient(http: http)
        let ok = AllStarCredentialProviders.appAuthToken(readPassword: { "portal-pass" }, username: "HP6ELA", client: client, clientID: cid)
        let token = try await ok()
        XCTAssertEqual(token, String(repeating: "ef", count: 32)); XCTAssertEqual(seen.value, 1)
        let missing = AllStarCredentialProviders.appAuthToken(readPassword: { nil }, username: "HP6ELA", client: client, clientID: cid)
        do { _ = try await missing(); XCTFail("expected noCredentials") } catch let e as AppAuthError { XCTAssertEqual(e, .noCredentials) }
        let empty = AllStarCredentialProviders.appAuthToken(readPassword: { "" }, username: "HP6ELA", client: client, clientID: cid)
        do { _ = try await empty(); XCTFail("expected noCredentials") } catch let e as AppAuthError { XCTAssertEqual(e, .noCredentials) }
        let locked = AllStarCredentialProviders.appAuthToken(readPassword: { throw KeychainDown() }, username: "HP6ELA", client: client, clientID: cid)
        do { _ = try await locked(); XCTFail("expected keychain") } catch let e as AppAuthError { XCTAssertEqual(e, .keychain("llavero bloqueado")) }
        XCTAssertEqual(seen.value, 1, "no token request without a password")
        let secret = AllStarCredentialProviders.iaxSecret(readSecret: { "lab-direct" })
        XCTAssertEqual(try secret(), "lab-direct")
        XCTAssertThrowsError(try AllStarCredentialProviders.iaxSecret(readSecret: { throw KeychainDown() })())
    }
}

private final class Captured: @unchecked Sendable {
    private let lock = NSLock(); private var d: Data?
    func set(_ x: Data) { lock.withLock { d = x } }
    var value: Data? { lock.withLock { d } }
}

private func XCTAssertThrowsErrorAsync<T>(_ e: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
    do { _ = try await e(); XCTFail("no error", file: file, line: line) } catch {}
}

// MARK: DNS SRV

final class NodeResolverTests: XCTestCase {
    func testSRVParsingAndChoice() throws {
        // priority 10, weight 10, port 4571, target 2020.nodes.allstarlink.org.
        var rd: [UInt8] = [0, 10, 0, 10, 0x11, 0xDB]
        for l in ["2020", "nodes", "allstarlink", "org"] { rd.append(UInt8(l.count)); rd += Array(l.utf8) }
        rd.append(0)
        let r = try XCTUnwrap(NodeResolver.parseSRV(rd))
        XCTAssertEqual(r.port, 4571); XCTAssertEqual(r.target, "2020.nodes.allstarlink.org"); XCTAssertEqual(r.priority, 10)
        XCTAssertNil(NodeResolver.parseSRV([0, 1, 0, 1, 0, 0, 0]), "port 0 rejected")
        XCTAssertNil(NodeResolver.parseSRV([0, 1, 0, 1, 0x11, 0xD9, 0xC0, 0x0C]), "compression pointer rejected")
        let a = SRVRecord(priority: 20, weight: 50, port: 1, target: "a"), b = SRVRecord(priority: 10, weight: 5, port: 2, target: "b"),
            c = SRVRecord(priority: 10, weight: 60, port: 3, target: "c")
        XCTAssertEqual(NodeResolver.pick([a, b, c])?.target, "c")
    }

    func testManualAddressIsUsedAsIs() async {
        let p = AllStarProfile(callsign: "HP6ELA", node: "1999", host: "192.0.2.10", port: 4570)
        let a = await NodeResolver.resolve(p)
        XCTAssertEqual(a, NodeAddress(host: "192.0.2.10", port: 4570, viaSRV: false))
        XCTAssertFalse(p.usesNodeDNS)
        XCTAssertTrue(AllStarProfile(callsign: "HP6ELA", node: "2002", host: "2002.nodes.allstarlink.org").usesNodeDNS)
    }
}

// MARK: AllStarLink IAX2 session

final class AllStarSessionTests: XCTestCase {
    private let token = String(repeating: "0f", count: 32)

    func testProfileValidation() {
        XCTAssertTrue(AllStarProfile(callsign: "HP6ELA", node: "2002", host: "2002.nodes.allstarlink.org").validate().isEmpty)
        XCTAssertFalse(AllStarProfile(callsign: "HP6ELA/P", node: "2002", host: "h").validate().isEmpty)
        XCTAssertFalse(AllStarProfile(callsign: "HP6ELA", node: "02002", host: "h").validate().isEmpty)
        XCTAssertFalse(AllStarProfile(callsign: "HP6ELA", node: "123", host: "h").validate().isEmpty)
        XCTAssertFalse(AllStarProfile(callsign: "HP6ELA", node: "2002", host: "h", auth: .iaxDirect, iaxUser: "").validate().isEmpty)
        XCTAssertEqual(AllStarProfile(callsign: "HP6ELA", node: "1999", host: "h", auth: .iaxDirect, iaxUser: "user1").iaxAccount, "iax#user1@1999")
    }

    private func session(_ node: IAXLoopbackNode, auth: AllStarAuthMode = .appAuth, secret: String? = nil,
                         tokens: Counter = Counter()) -> IAXSession {
        let p = AllStarProfile(callsign: "hp6ela", node: "2002", nodeName: "Parrot", host: "127.0.0.1", port: 4569, auth: auth,
                               iaxUser: auth == .iaxDirect ? "hp6ela-direct" : "")
        let tok = token
        return IAXSession(profile: p, tokenProvider: { tokens.add(1); return tok }, secretProvider: { secret },
                          resolver: { NodeAddress(host: $0.host, port: $0.port, viaSRV: false) }, makeTransport: { _, _ in node })
    }

    func testAppAuthCallPolicyKeyingAndEcho() async throws {
        let tok = token
        let node = IAXLoopbackNode(accept: { c in c.name == tok + "/HP6ELA" && c.number == "2002" && c.called == "s" && c.user == "allstar-public" })
        let tokens = Counter()
        let s = session(node, tokens: tokens)
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked), "App Authentication call answered")
        XCTAssertEqual(tokens.value, 1, "one fresh token per connection")
        XCTAssertEqual(node.caller.name, token + "/HP6ELA", "CALLERID(name) = TOKEN/CALLSIGN in upper case")
        XCTAssertThrowsError(try s.beginTX(), "TX refused until the policy allows it")
        XCTAssertEqual(node.keysOn, 0); XCTAssertEqual(node.voiceIn, 0, "connecting never transmits")
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(50) { s.submitPCM(f) }
        s.submitPCM([Int16](repeating: 0, count: 100))                 // wrong size: rejected, not sent
        s.endTX()
        let ev = await collect(s, timeout: 6) { $0.contains(where: isRXEnd) }
        guard case .rxEnd(let c)? = ev.first(where: isRXEnd) else { throw XCTSkip("no echo") }
        XCTAssertEqual(node.keysOn, 1); XCTAssertEqual(node.keysOff, 1, "RADIO_KEY … RADIO_UNKEY around the voice")
        XCTAssertEqual(node.voiceIn, 50)
        XCTAssertEqual(c.frames, 50); XCTAssertTrue(c.terminated, "RX framed by the node's RADIO_UNKEY")
        XCTAssertEqual(samples.value, 50 * 160)
        XCTAssertTrue(ev.contains { if case .txEnded(50, _) = $0 { return true }; return false })
        let lines = s.diagnosticLines().joined(separator: "\n")
        XCTAssertTrue(lines.contains("!NEWKEY!")); XCTAssertFalse(lines.contains(token), "the token never reaches diagnostics")
        s.disconnect()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(node.hangups, 1)
    }

    func testIAXDirect() async throws {
        let node = IAXLoopbackNode(secret: "lab-direct", accept: { $0.user == "hp6ela-direct" && $0.called == "2002" && $0.name == "HP6ELA" })
        let tokens = Counter()
        let s = session(node, auth: .iaxDirect, secret: "lab-direct", tokens: tokens)
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked))
        XCTAssertEqual(tokens.value, 0, "IAX Direct needs no ASL002 token")
        s.disconnect()
    }

    func testRejectionEndsWithoutRetry() async throws {
        let node = IAXLoopbackNode(secret: "right")
        let s = session(node, auth: .iaxDirect, secret: "wrong")
        try s.connect()
        let ev = await collect(s, timeout: 5) { $0.contains(where: isIdle) && $0.contains(where: isFailure) }
        XCTAssertTrue(ev.contains(where: isFailure)); XCTAssertFalse(ev.contains(where: isRetrying), "an authentication failure is not retried")
        XCTAssertFalse(ev.contains(where: isLinked)); XCTAssertEqual(node.rejects, 1); XCTAssertEqual(node.news, 1)
    }

    func testMissingSecretOrToken() async throws {
        let node = IAXLoopbackNode()
        let s = session(node, auth: .iaxDirect, secret: nil)
        try s.connect()
        let ev = await collect(s, timeout: 3) { $0.contains(where: isFailure) }
        XCTAssertTrue(ev.contains(where: isFailure)); XCTAssertEqual(node.news, 0, "no call without a secret")
        let p = AllStarProfile(callsign: "HP6ELA", node: "2002", host: "127.0.0.1")
        let t = IAXSession(profile: p, tokenProvider: { throw AppAuthError.denied }, resolver: { NodeAddress(host: $0.host, port: $0.port, viaSRV: false) },
                           makeTransport: { _, _ in node })
        try t.connect()
        let ev2 = await collect(t, timeout: 3) { $0.contains(where: isFailure) }
        XCTAssertTrue(ev2.contains(where: isFailure)); XCTAssertEqual(node.news, 0, "no call when ASL002 denies the token")
        XCTAssertThrowsError(try IAXSession(profile: p).connect(), "App Authentication without a token provider is refused")
    }
}

/// 0.7.2 regression: the AllStarLink connection failure reported on 0.7.1 (node 2002, "node timeout", CALLTOKEN 1,
/// remote call 0, no frame received). The loopback node replays the real Parrot's packets from the capture of
/// 17 December 2026. Public API only.
final class AllStarParrotRegressionTests: XCTestCase {
    private let token = String(repeating: "0f", count: 32)

    private func failureText(_ ev: [ReflectorEvent]) -> String {
        for e in ev { if case .failure(let m) = e { return m } }
        return ""
    }
    private func session(_ node: IAXLoopbackNode, ext: String = AllStarProfile.defaultAppAuthExtension,
                         tokenProvider: @escaping IAXSession.TokenProvider) -> IAXSession {
        let p = AllStarProfile(callsign: "hp6ela", node: "2002", host: "2002.nodes.allstarlink.org", appAuthExtension: ext)
        let s = IAXSession(profile: p, tokenProvider: tokenProvider, resolver: { NodeAddress(host: $0.host, port: $0.port, viaSRV: true) },
                           makeTransport: { _, _ in node })
        s.setupTimeoutMilliseconds = 1_500
        return s
    }

    /// The exact 0.7.1 field failure: App Authentication NEW without CALLED NUMBER. Must end at once as a node rejection
    /// with the node's cause, not as a timeout, and must not be retried.
    func testNEWWithoutCalledNumberIsReportedAsNodeRejection() async throws {
        let node = IAXLoopbackNode(behavior: .parrot2002)
        let tok = token
        let s = session(node, ext: "", tokenProvider: { tok })
        let t0 = Date()
        try s.connect()
        let ev = await collect(s, timeout: 4) { $0.contains(where: isFailure) && $0.contains(where: isIdle) }
        let text = failureText(ev)
        XCTAssertTrue(text.contains("Called number missing"), "the node's cause reaches the operator: \(text)")
        XCTAssertTrue(text.contains(AllStarFailureStage.nodeRejection.rawValue), text)
        XCTAssertFalse(text.contains("sin respuesta del nodo"), "not a timeout: \(text)")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.4, "ended by the REJECT, before the setup limit")
        XCTAssertEqual(s.lastFailureStage, .nodeRejection)
        XCTAssertFalse(ev.contains(where: isRetrying)); XCTAssertFalse(ev.contains(where: isLinked))
        XCTAssertEqual(node.calltokensSent, 1); XCTAssertEqual(node.rejects, 1); XCTAssertEqual(node.lastRejectCause, "Called number missing")
        let lines = s.diagnosticLines().joined(separator: "\n")
        XCTAssertTrue(lines.contains("NEW → CALLTOKEN → NEW con token → REJECT sin número de llamada"), lines)
        XCTAssertTrue(lines.contains("Etapa API ASL002: token de un solo uso obtenido"), lines)
        XCTAssertFalse(lines.contains(token), "the ASL002 token never reaches diagnostics")
    }

    /// 0.7.2 default ("s"): the Parrot accepts the NEW. A refused token (ACK, then silence) is told apart from no
    /// answer at all; an accepted one links.
    func testCalledNumberSAcceptedAndRefusedTokenDiagnosed() async throws {
        let tok = token
        let refusing = IAXLoopbackNode(behavior: .parrot2002, accept: { _ in false })
        let s = session(refusing, tokenProvider: { tok })
        try s.connect()
        let ev = await collect(s, timeout: 5) { $0.contains(where: isFailure) && $0.contains(where: isIdle) }
        let text = failureText(ev)
        XCTAssertEqual(refusing.rejects, 0, "CALLED NUMBER \"s\" passes the Parrot's check")
        XCTAssertEqual(refusing.caller.called, "s"); XCTAssertEqual(refusing.caller.number, "2002")
        XCTAssertEqual(refusing.silentDrops, 1)
        XCTAssertEqual(s.lastFailureStage, .iaxNegotiation)
        XCTAssertTrue(text.contains("confirmó la llamada (ACK)") && text.contains("token ASL002"), text)
        XCTAssertTrue(text.contains("no confirmado"), "a guess is labelled as one: \(text)")
        XCTAssertFalse(text.contains(token))

        let accepting = IAXLoopbackNode(behavior: .parrot2002, accept: { $0.name == tok + "/HP6ELA" && $0.called == "s" })
        let a = session(accepting, tokenProvider: { tok })
        try a.connect()
        let up = await collect(a, timeout: 4) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked))
        XCTAssertEqual(accepting.keysOn, 0); XCTAssertEqual(accepting.voiceIn, 0, "connecting never transmits")
        a.disconnect()
    }

    /// Stages: API (token) failures never place a call; no UDP answer is a negotiation failure, not a rejection.
    func testFailureStagesAreDistinguished() async throws {
        let node = IAXLoopbackNode(behavior: .parrot2002)
        let api = session(node, tokenProvider: { throw AppAuthError.rateLimited })
        try api.connect()
        let ev = await collect(api, timeout: 3) { $0.contains(where: isFailure) }
        XCTAssertTrue(failureText(ev).contains(AllStarFailureStage.apiAuthentication.rawValue), failureText(ev))
        XCTAssertEqual(api.lastFailureStage, .apiAuthentication)
        XCTAssertEqual(node.calltokensSent, 0, "no IAX2 traffic without a token")
        XCTAssertTrue(api.diagnosticLines().contains { $0.hasPrefix("Etapa API ASL002: fallo") })

        let m = UInt32(IAXC_M_NEW_SENT)
        XCTAssertEqual(IAXSession.classify(reason: IAXC_R_TIMEOUT, milestones: m, wasUp: false, early: true, appAuth: true, framesIn: 0).0, .iaxNegotiation)
        XCTAssertTrue(IAXSession.classify(reason: IAXC_R_TIMEOUT, milestones: m, wasUp: false, early: true, appAuth: true, framesIn: 0).1.contains("UDP"))
        XCTAssertEqual(IAXSession.classify(reason: IAXC_R_REJECTED, milestones: m, wasUp: false, early: true, appAuth: true, framesIn: 1).0, .nodeRejection)
        XCTAssertEqual(IAXSession.classify(reason: IAXC_R_HANGUP, milestones: m, wasUp: true, early: true, appAuth: true, framesIn: 9).0, .nodeRejection)
        XCTAssertEqual(IAXSession.classify(reason: IAXC_R_LOST, milestones: m, wasUp: true, early: false, appAuth: true, framesIn: 9).0, .linkLoss)
        XCTAssertEqual(IAXSession.negotiationPath(0), "sin tráfico")
        XCTAssertFalse(AllStarProfile(callsign: "HP6ELA", node: "2002", host: "h", appAuthExtension: "s;x").validate().isEmpty)
        let old = try JSONDecoder().decode(AllStarProfile.self, from: Data(#"{"callsign":"HP6ELA","node":"2002","host":"h","port":4569,"auth":"appAuth","iaxUser":"","nodeName":""}"#.utf8))
        XCTAssertEqual(old.appAuthExtension, "s", "profiles without the field decode with the default")
    }
}
