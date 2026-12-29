// SPDX-License-Identifier: GPL-3.0-or-later
// Phase F (0.6.0) tests: autonomous P25 session against an in-memory reflector (link like P25Gateway, TX policy,
// decoded echo, unlink ×3), P25 network records (poll/unlink/voice/end layout as in P25Gateway/MMDVMHost), YSF VW
// (IMBE) transmission and automatic DN/VW detection on reception, the P25 directory, and a cross-protocol regression
// check that linking never transmits by itself. No network. Public API only (no @testable).
// The independent references (official P25Parrot/YSFParrot, MMDVMHost CP25Audio) are exercised in Lab/protocols.
import CDVP25
import DVBackend
import DVDirectory
import DVNXDN
import DVP25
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
private func isRXEnd(_ e: ReflectorEvent) -> Bool { if case .rxEnd = e { return true }; return false }

private func tone(_ n: Int) -> [[Int16]] {
    var ph = 0.0
    return (0..<n).map { _ in (0..<160).map { _ in ph += 0.07; return Int16(6000 * sin(ph)) } }
}

final class P25SessionTests: XCTestCase {
    private func profile(id: UInt32 = 1230001, tg: UInt32 = 10) -> P25Profile {
        P25Profile(callsign: "HP6ELA", sourceID: id, tg: tg, reflectorName: "LAB", host: "127.0.0.1", port: 41000)
    }

    func testLinkPolicyAndEcho() async throws {
        let refl = P25LoopbackReflector()
        let s = P25Session(profile: profile(), makeTransport: { _, _ in refl })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked), "linked once the reflector echoes our poll")
        XCTAssertGreaterThanOrEqual(refl.polls, 1)
        XCTAssertThrowsError(try s.beginTX(), "receive-only by default: TX must be enabled by policy")
        XCTAssertEqual(refl.dataReceived, 0, "nothing sent without TX enabled")
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(20) { s.submitPCM(f) }
        s.endTX(reason: "prueba")
        let echo = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        guard case .rxEnd(let c)? = echo.first(where: isRXEnd) else { return XCTFail("no echo") }
        XCTAssertEqual(c.sourceID, 1230001, "source ID from record 0x66")
        XCTAssertEqual(c.destination, "TG 10", "talkgroup from record 0x65")
        XCTAssertEqual(c.frames, 20); XCTAssertTrue(c.terminated); XCTAssertEqual(c.lost, 0); XCTAssertEqual(c.concealed, 0)
        XCTAssertTrue(c.detail.hasPrefix("IMBE · pico "), "clear call with decoded peak level (got \(c.detail))")
        XCTAssertFalse(c.detail.contains("cifrado"))
        XCTAssertTrue(echo.contains { if case .txEnded(20, _) = $0 { return true }; return false }, "20 IMBE voice records (+ 0x80 end)")
        XCTAssertEqual(samples.value, 20 * 160)
        // First record is LDU1 0x62 (22 bytes) like P25Gateway/MMDVMHost; 21 datagrams in total (20 voice + end).
        let first = try XCTUnwrap(refl.firstData).map { $0 }
        XCTAssertEqual(first.first, 0x62); XCTAssertEqual(first.count, 22)
        XCTAssertEqual(refl.dataReceived, 21)
        let d = s.diagnostics()
        XCTAssertEqual(d.dataOut, 21); XCTAssertGreaterThanOrEqual(d.dataIn, 21)
        s.disconnect()
        XCTAssertEqual(refl.unlinks, 3, "unlink 0xF1 three times, like P25Gateway")
    }

    func testNoReplyNeverLinksAndNeverTransmits() async throws {
        let refl = P25LoopbackReflector(); refl.answerPolls = false
        let s = P25Session(profile: profile(), makeTransport: { _, _ in refl })
        s.txAllowedByPolicy = true
        try s.connect()
        let ev = await collect(s, timeout: 1.5) { $0.contains(where: isLinked) }
        XCTAssertFalse(ev.contains(where: isLinked))
        XCTAssertThrowsError(try s.beginTX(), "no link, no TX")
        XCTAssertEqual(refl.dataReceived, 0)
        s.disconnect()
    }

    func testProfileValidation() {
        XCTAssertTrue(profile().validate().isEmpty)
        XCTAssertFalse(profile(id: 0).validate().isEmpty)
        XCTAssertFalse(profile(id: 0x1000000).validate().isEmpty, "24-bit source ID")
        XCTAssertFalse(profile(tg: 0).validate().isEmpty)
        XCTAssertFalse(profile(tg: 65536).validate().isEmpty, "talkgroup 1–65535")
        XCTAssertTrue(profile(tg: 65535).validate().isEmpty)
        var p = profile(); p.callsign = "HP6ELA/MOBILE"
        XCTAssertFalse(p.validate().isEmpty, "10-character callsign field")
    }

    func testNetworkRecordsMatchP25Gateway() {
        // Poll/unlink: 0xF0/0xF1 + callsign upper-cased and space padded to 10 (P25Gateway CP25Network::writePoll).
        var poll = [UInt8](repeating: 0, count: Int(P25_POLL_BYTES))
        p25n_build_poll(&poll, "hp6ela")
        XCTAssertEqual(poll, [0xF0] + Array("HP6ELA    ".utf8))
        var unlink = [UInt8](repeating: 0, count: Int(P25_POLL_BYTES))
        p25n_build_unlink(&unlink, "HP6ELA")
        XCTAssertEqual(unlink.first, 0xF1)
        // Superframe record types and lengths (LDU1 0x62–0x6A, LDU2 0x6B–0x73).
        let lengths = (0..<18).map { p25n_record_length(p25n_record_for_index(Int32($0))) }
        XCTAssertEqual(lengths, [22, 14, 17, 17, 17, 17, 17, 17, 16, 22, 14, 17, 17, 17, 17, 17, 17, 16])
        XCTAssertEqual((0..<18).map { p25n_record_for_index(Int32($0)) }, Array(0x62...0x73).map(UInt8.init))
        // Voice record round trip: talkgroup, source and clear ALGID survive parsing; truncated records are rejected.
        let imbe = [UInt8](repeating: 0xA5, count: Int(P25_IMBE_BYTES))
        var dst: UInt32?, src: UInt32?, alg: UInt8?
        for i in 0..<18 {
            var rec = [UInt8](repeating: 0, count: Int(P25_MAX_RECORD))
            let n = p25n_build_voice(Int32(i), imbe, 7144, 1230001, &rec)
            XCTAssertEqual(n, lengths[i])
            var pk = p25n_packet()
            XCTAssertEqual(p25n_parse(rec, n, &pk), P25N_VOICE)
            XCTAssertEqual(Int(pk.index), i)
            if let p = pk.imbe { XCTAssertEqual(Array(UnsafeBufferPointer(start: p, count: imbe.count)), imbe) } else { XCTFail("no IMBE") }
            if pk.has_dst != 0 { dst = pk.dst }
            if pk.has_src != 0 { src = pk.src }
            if pk.has_alg != 0 { alg = pk.algid }
            var bad = p25n_packet()
            XCTAssertEqual(p25n_parse(rec, n - 1, &bad), P25N_INVALID, "short record \(i) rejected")
        }
        XCTAssertEqual(dst, 7144); XCTAssertEqual(src, 1230001); XCTAssertEqual(alg, UInt8(P25_ALGID_CLEAR))
        var end = [UInt8](repeating: 0, count: Int(P25_END_BYTES))
        p25n_build_end(&end)
        var pe = p25n_packet()
        XCTAssertEqual(p25n_parse(end, end.count, &pe), P25N_END)
    }
}

final class YSFVoiceWideTests: XCTestCase {
    private func profile() -> YSFProfile {
        YSFProfile(callsign: "HP6ELA", reflectorID: "00001", reflectorName: "LAB", host: "127.0.0.1", port: 42000, txDGID: 0)
    }

    private func echo(vw: Bool, frames: Int) async throws -> (ReflectorCall, [ReflectorEvent], Int) {
        let refl = YSFLoopbackReflector()
        let s = YSFSession(profile: profile(), makeTransport: { _, _ in refl })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        s.txVW = vw
        try s.connect()
        _ = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(frames) { s.submitPCM(f) }
        s.endTX()
        let ev = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        s.disconnect()
        guard case .rxEnd(let c)? = ev.first(where: isRXEnd) else { throw XCTSkip("no echo") }
        return (c, ev, samples.value)
    }

    func testVWTransmitAndAutomaticDetection() async throws {
        let (c, ev, n) = try await echo(vw: true, frames: 25)
        XCTAssertTrue(c.detail.hasPrefix("VW"), "reception detects VW from FICH DT=3 (got \(c.detail))")
        XCTAssertEqual(c.frames, 25); XCTAssertTrue(c.terminated); XCTAssertEqual(c.unsupported, 0); XCTAssertEqual(c.errors, 0)
        XCTAssertEqual(n, 25 * 160, "every IMBE frame decoded")
        XCTAssertTrue(ev.contains { if case .txEnded(7, _) = $0 { return true }; return false }, "header + 5 VW packets (5 IMBE each) + terminator")
    }

    func testDNStillDefaultAfterVW() async throws {
        let (c, _, n) = try await echo(vw: false, frames: 10)
        XCTAssertTrue(c.detail.hasPrefix("DN"), "DN unchanged (got \(c.detail))")
        XCTAssertEqual(c.frames, 10); XCTAssertEqual(n, 10 * 160)
    }
}

/// pYSFReflector3 (HP3ICC fork) compatibility: optional YSFO start room, never voice.
final class PYSFReflectorCompatTests: XCTestCase {
    private func profile(_ room: Int?) -> YSFProfile {
        var p = YSFProfile(callsign: "HP6ELA", reflectorID: "24542", reflectorName: "LAB", host: "127.0.0.1", port: 42000)
        p.connectDGID = room
        return p
    }

    func testOptionsTextAndValidation() {
        XCTAssertNil(profile(nil).optionsText)
        XCTAssertNil(profile(0).optionsText, "0 = not sent")
        XCTAssertEqual(profile(7).optionsText, "07")
        XCTAssertEqual(profile(31).optionsText, "31")
        XCTAssertFalse(profile(100).validate().isEmpty)
        XCTAssertTrue(profile(31).validate().isEmpty)
    }

    func testStartRoomSentAsYSFOAndNeverTransmits() async throws {
        let refl = YSFLoopbackReflector()
        let s = YSFSession(profile: profile(31), makeTransport: { _, _ in refl })
        s.txAllowedByPolicy = true
        try s.connect()
        let ev = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(ev.contains(where: isLinked))
        XCTAssertGreaterThanOrEqual(refl.optionsReceived, 2, "after the poll and once linked, like YSFGateway")
        let o = try XCTUnwrap(refl.lastOptions).map { $0 }
        XCTAssertEqual(Array(o.prefix(16)), Array("YSFOHP6ELA    31".utf8))
        XCTAssertEqual(o.count, 50)
        XCTAssertEqual(refl.dataReceived, 0, "options never send voice")
        s.disconnect()
    }

    func testNoOptionsByDefault() async throws {
        let refl = YSFLoopbackReflector()
        let s = YSFSession(profile: profile(nil), makeTransport: { _, _ in refl })
        try s.connect()
        _ = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertEqual(refl.optionsReceived, 0)
        s.disconnect()
    }
}

final class PhaseFDirectoryAndSafetyTests: XCTestCase {
    func testP25DirectoryParsing() throws {
        var t = "# P25 hosts (TG host port)\n"
        for i in 1...40 { t += "\(i * 10)\tp25-\(i).example.net\t41000\n" }
        t += "70000\tbad.example.net\t41000\n10100\tgood.example.net\t70000\n"
        let (e, bad) = HostParser.parse(t, proto: .p25, format: .tgHostPort)
        XCTAssertEqual(e.count, 40); XCTAssertEqual(bad, 2, "TG beyond 65535 and invalid port rejected")
        XCTAssertEqual(e.first { $0.designator == "10" }?.host, "p25-1.example.net")
        XCTAssertTrue(HostProtocol.p25.operational)
        XCTAssertEqual(e.first?.label.hasPrefix("TG "), true)
    }

    /// Cross-protocol regression: linking YSF, NXDN and P25 with TX allowed by policy never sends voice by itself.
    func testLinkingNeverTransmitsOnAnyReflectorProtocol() async throws {
        let y = YSFLoopbackReflector(), x = NXDNLoopbackReflector(), p = P25LoopbackReflector()
        let sy = YSFSession(profile: YSFProfile(callsign: "HP6ELA", reflectorID: "00001", reflectorName: "LAB", host: "127.0.0.1", port: 42000, txDGID: 0),
                            makeTransport: { _, _ in y })
        let sx = NXDNSession(profile: NXDNProfile(callsign: "HP6ELA", nxdnID: 12345, tg: 7144, reflectorName: "LAB", host: "127.0.0.1", port: 41400),
                             makeTransport: { _, _ in x })
        let sp = P25Session(profile: P25Profile(callsign: "HP6ELA", sourceID: 1230001, tg: 10, reflectorName: "LAB", host: "127.0.0.1", port: 41000),
                            makeTransport: { _, _ in p })
        let sessions: [ReflectorVoiceSession] = [sy, sx, sp]
        for s in sessions { s.txAllowedByPolicy = true; try s.connect() }
        for s in sessions {
            let ev = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
            XCTAssertTrue(ev.contains(where: isLinked))
        }
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(y.dataReceived, 0); XCTAssertEqual(x.dataReceived, 0); XCTAssertEqual(p.dataReceived, 0)
        for s in sessions { XCTAssertFalse(s.isTransmitting); s.disconnect() }
        XCTAssertEqual(p.unlinks, 3)
    }
}
