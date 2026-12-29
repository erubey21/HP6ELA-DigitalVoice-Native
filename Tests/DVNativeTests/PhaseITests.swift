// SPDX-License-Identifier: GPL-3.0-or-later
// Phase I (0.9.0) tests: autonomous D-STAR session (DExtra, DPlus, DCS) against an in-memory reflector — link, TX policy,
// decoded echo with radio header and slow data text, refusal, TX blocked during RX, DPlus registration through an injected
// closure (no network) — plus the DPlus registration reply parser, the D-STAR host lists (Pi-Star formats) and the D-STAR
// RX capabilities. No network. Public API only (no @testable).
// The independent references (DVSI frames, MMDVMHost CDStarSlowData/CRC, real xlxd) are exercised in Lab/dstar and the C suite.
import CDVDSTAR
import DVBackend
import DVAppState
import DVDirectory
import DVDSTAR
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
private func isFailure(_ e: ReflectorEvent) -> Bool { if case .failure = e { return true }; return false }

private func speechLike(_ n: Int) -> [[Int16]] {
    var ph = 0.0, ph2 = 0.0
    return (0..<n).map { k in
        let env = 0.5 + 0.5 * sin(Double(k) * 0.3)
        return (0..<160).map { _ in ph += 0.11; ph2 += 0.37; return Int16(env * (5000 * sin(ph) + 2000 * sin(ph2))) }
    }
}

final class DStarSessionTests: XCTestCase {
    private func profile(_ p: DStarProtocol, reflector: String? = nil, text: String = "", registration: Bool = false) -> DStarProfile {
        let r = reflector ?? (p == .dextra ? "XRF999" : p == .dplus ? "REF999" : "DCS999")
        return DStarProfile(callsign: "HP6ELA", suffix: "MAC", localModule: "B", proto: p, reflector: r, module: "C",
                            host: "127.0.0.1", port: p.defaultPort, text: text, dplusRegistration: registration)
    }

    private func noRegistration() -> @Sendable (String, @escaping @Sendable (Result<DPlusRegistration, Error>) -> Void) -> Void {
        { _, _ in XCTFail("registration must not run for this profile") }
    }

    private func linkTXEcho(_ p: DStarProtocol) async throws {
        let refl = DStarLoopbackReflector(proto: p)
        let s = DStarSession(profile: profile(p, text: "Prueba HP6ELA"), makeTransport: { _, _ in refl }, register: noRegistration())
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked), "\(p.title): linked once the reflector accepts")
        XCTAssertEqual(refl.links, 1, "\(p.title): one link request")
        if p == .dplus { XCTAssertEqual(refl.logins, 1, "DPlus: login after the connect echo") }
        XCTAssertThrowsError(try s.beginTX(), "receive-only by default: TX must be enabled by policy")
        XCTAssertEqual(refl.dataReceived, 0, "\(p.title): nothing sent without TX enabled")
        s.txAllowedByPolicy = true
        try s.beginTX()
        XCTAssertTrue(s.isTransmitting)
        let frames = 63          // three superframes: header blocks of the slow data are complete
        for f in speechLike(frames) { s.submitPCM(f) }
        s.endTX(reason: "prueba")
        let echo = await collect(s, timeout: 10) { $0.contains(where: isRXEnd) }
        XCTAssertTrue(echo.contains { if case .txEnded(let n, _) = $0 { return n == UInt32(frames) }; return false }, "\(p.title): \(frames) voice frames sent")
        guard case .rxEnd(let c)? = echo.first(where: isRXEnd) else { return XCTFail("\(p.title): no echo") }
        let f = try XCTUnwrap(c.dstar, "\(p.title): D-STAR fields")
        XCTAssertTrue(f.hasHeader); XCTAssertFalse(f.lateEntry, "\(p.title): header packet received first")
        XCTAssertEqual(f.mycall, "HP6ELA"); XCTAssertEqual(f.suffix, "MAC"); XCTAssertEqual(f.urcall, "CQCQCQ")
        XCTAssertEqual(f.rpt2, "\(profile(p).reflector) C", "\(p.title): RPT2 = reflector + module")
        XCTAssertEqual(f.rpt1, "HP6ELA B", "\(p.title): RPT1 = callsign + own module")
        XCTAssertEqual(f.text, "PRUEBA HP6ELA", "\(p.title): slow data text (sent upper case, as dstar_field does)")
        XCTAssertEqual(c.source, "HP6ELA"); XCTAssertEqual(c.destination, "\(profile(p).reflector) C")
        XCTAssertEqual(c.frames, UInt32(frames)); XCTAssertTrue(c.terminated)
        XCTAssertEqual(c.lost, 0); XCTAssertEqual(c.duplicates, 0); XCTAssertEqual(c.outOfOrder, 0); XCTAssertEqual(c.errors, 0)
        XCTAssertEqual(samples.value, frames * 160)
        XCTAssertEqual(refl.headers, p == .dcs ? 0 : 1, "\(p.title): header packets (DCS has none)")
        // DCS carries the header in every voice packet (no separate header packet); DExtra/DPlus send it once.
        XCTAssertEqual(refl.dataReceived, p == .dcs ? frames + 1 : frames + 2, "\(p.title): datagrams sent")
        s.disconnect()
        XCTAssertGreaterThanOrEqual(refl.unlinks, 1, "\(p.title): unlink on disconnect")
    }

    func testDExtraLinkTXEcho() async throws { try await linkTXEcho(.dextra) }
    func testDPlusLinkTXEcho() async throws { try await linkTXEcho(.dplus) }
    func testDCSLinkTXEcho() async throws { try await linkTXEcho(.dcs) }

    func testRefusalStopsWithoutRetriesAndNeverTransmits() async throws {
        for p in DStarProtocol.allCases {
            let refl = DStarLoopbackReflector(proto: p); refl.accept = false
            let s = DStarSession(profile: profile(p), makeTransport: { _, _ in refl }, register: noRegistration())
            s.txAllowedByPolicy = true
            try s.connect()
            let ev = await collect(s, timeout: 3) { $0.contains(where: isFailure) }
            XCTAssertTrue(ev.contains(where: isFailure), "\(p.title): refusal reported")
            XCTAssertFalse(ev.contains(where: isLinked), "\(p.title): never linked")
            try? await Task.sleep(for: .milliseconds(2500))
            XCTAssertEqual(refl.links, 1, "\(p.title): no retry after an explicit refusal")
            XCTAssertThrowsError(try s.beginTX(), "\(p.title): no link, no TX")
            XCTAssertEqual(refl.dataReceived, 0)
            s.disconnect()
        }
    }

    func testTXBlockedWhileReceiving() async throws {
        let refl = DStarLoopbackReflector(proto: .dextra)
        let s = DStarSession(profile: profile(.dextra), makeTransport: { _, _ in refl }, register: noRegistration())
        s.txAllowedByPolicy = true
        try s.connect()
        _ = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        // A remote station starts talking: header + a few voice frames, no end.
        var h = dstar_header()
        dstar_header_make(&h, "EA1ABC", "", CChar(bitPattern: 0x42), "XRF999", CChar(bitPattern: 0x43))
        let stream: [UInt8] = [0x12, 0x34]
        let silence: [UInt8] = [0x9E, 0x8D, 0x32, 0x88, 0x26, 0x1A, 0x3F, 0x61, 0xE8]
        var buf = [UInt8](repeating: 0, count: Int(DSTAR_MAX_PACKET))
        let cap = buf.count
        let n = buf.withUnsafeMutableBufferPointer { dsn_build_header(DSTAR_DEXTRA, stream, &h, $0.baseAddress, cap) }
        XCTAssertEqual(n, 56)
        refl.inject(Data(buf[0..<n]))
        for seq in 0..<5 {
            let slow: [UInt8] = seq == 0 ? [0x55, 0x2D, 0x16] : [0x16, 0x29, 0xF5]
            let m = buf.withUnsafeMutableBufferPointer {
                dsn_build_voice(DSTAR_DEXTRA, stream, Int32(seq), 0, silence, slow, &h, 0, nil, $0.baseAddress, cap)
            }
            XCTAssertEqual(m, 27)
            refl.inject(Data(buf[0..<m]), after: 5 + seq * 20)
        }
        let ev = await collect(s, timeout: 3) { $0.contains { if case .rxStart = $0 { return true }; return false } }
        guard case .rxStart(let c)? = ev.first(where: { if case .rxStart = $0 { return true }; return false }) else { return XCTFail("no RX") }
        XCTAssertEqual(c.source, "EA1ABC")
        XCTAssertThrowsError(try s.beginTX(), "TX is refused while a reception is in progress")
        XCTAssertFalse(s.isTransmitting)
        XCTAssertEqual(refl.dataReceived, 0, "nothing transmitted over the remote station")
        s.disconnect()
    }

    func testDPlusRegistrationRunsBeforeLinkingOnlyForREF() async throws {
        let calls = Counter()
        let refl = DStarLoopbackReflector(proto: .dplus)
        let s = DStarSession(profile: profile(.dplus, registration: true), makeTransport: { _, _ in refl }, register: { call, done in
            XCTAssertEqual(call, "HP6ELA")
            calls.add(1)
            done(.success(DPlusRegistration(packets: 1, entries: 3, activeReflectors: 2)))
        })
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked))
        XCTAssertEqual(calls.value, 1)
        XCTAssertTrue(s.diagnosticsExtra().contains("registrado"), s.diagnosticsExtra())
        s.disconnect()

        // XLX over DPlus needs no registration.
        let refl2 = DStarLoopbackReflector(proto: .dplus)
        let s2 = DStarSession(profile: profile(.dplus, reflector: "XLX999", registration: true), makeTransport: { _, _ in refl2 }, register: noRegistration())
        try s2.connect()
        let up2 = await collect(s2, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up2.contains(where: isLinked))
        s2.disconnect()
    }

    func testDPlusRegistrationFailureIsReportedAndLinkStillTried() async throws {
        struct Down: Error {}
        let refl = DStarLoopbackReflector(proto: .dplus)
        let s = DStarSession(profile: profile(.dplus, registration: true), makeTransport: { _, _ in refl }, register: { _, done in done(.failure(Down())) })
        try s.connect()
        let ev = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(ev.contains(where: isFailure), "registration failure is reported")
        XCTAssertTrue(ev.contains(where: isLinked), "the reflector decides; here it accepts")
        s.disconnect()
    }

    func testProfileValidation() {
        XCTAssertTrue(profile(.dextra).validate().isEmpty)
        var p = profile(.dextra); p.reflector = "REF001"
        XCTAssertFalse(p.validate().isEmpty, "REF is not a DExtra reflector")
        p = profile(.dcs); p.module = "1"
        XCTAssertFalse(p.validate().isEmpty, "module must be A–Z")
        p = profile(.dplus); p.callsign = "123"
        XCTAssertFalse(p.validate().isEmpty, "callsign needs letters and digits")
        p = profile(.dextra); p.suffix = "TOOLONG"
        XCTAssertFalse(p.validate().isEmpty)
        p = profile(.dextra, reflector: "XLX299")
        XCTAssertTrue(p.validate().isEmpty, "XLX works over DExtra")
        XCTAssertTrue(profile(.dplus, registration: true).needsDPlusRegistration)
        XCTAssertFalse(profile(.dplus, reflector: "XLX299", registration: true).needsDPlusRegistration)
        XCTAssertFalse(profile(.dextra, registration: true).needsDPlusRegistration)
    }

    func testDPlusRegistrationParser() throws {
        // One reply packet: header (len 8 + 2 entries · 26), two entries, the first active.
        var d = [UInt8](repeating: 0, count: 8 + 2 * 26)
        d[0] = UInt8(d.count & 0xFF); d[1] = 0xC0 | UInt8(d.count >> 8); d[2] = 0x01
        func entry(_ at: Int, _ addr: String, _ name: String, active: Bool) {
            for (i, b) in addr.utf8.enumerated() { d[at + i] = b }
            for (i, b) in name.utf8.enumerated() { d[at + 16 + i] = b }
            d[at + 25] = active ? 0x80 : 0
        }
        entry(8, "192.0.2.10", "REF001  ", active: true)
        entry(34, "192.0.2.11", "REF002  ", active: false)
        let r = try DPlusAuthenticator.parse(Data(d)).get()
        XCTAssertEqual(r.packets, 1); XCTAssertEqual(r.entries, 2); XCTAssertEqual(r.activeReflectors, 1)
        var bad = d; bad[1] = 0x00
        XCTAssertThrowsError(try DPlusAuthenticator.parse(Data(bad)).get(), "malformed reply rejected")
        let req = [UInt8](DPlusAuthenticator.request(callsign: "HP6ELA"))
        XCTAssertEqual(req.count, 56); XCTAssertEqual(Array(req[0..<4]), [0x38, 0xC0, 0x01, 0x00])
        XCTAssertEqual(String(decoding: req[4..<10], as: UTF8.self), "HP6ELA")
        XCTAssertEqual(String(decoding: req[12..<20], as: UTF8.self), "DV019999")
        XCTAssertFalse(req.contains(where: { $0 == 0x3A }), "no password or token field in the request")
    }

    func testDStarRXCapabilities() {
        let m = RXMetrics(proto: "D-STAR")
        XCTAssertTrue(m.capabilities.loss); XCTAssertTrue(m.capabilities.duplicates); XCTAssertTrue(m.capabilities.outOfSequence)
        XCTAssertTrue(m.capabilities.ber); XCTAssertFalse(m.capabilities.rtt, "D-STAR has no echoed probe: RTT is N/D")
        XCTAssertFalse(m.capabilities.reportedRSSI)
    }
}

final class DStarDirectoryTests: XCTestCase {
    func testPiStarHostFiles() {
        let dplus = """
        # DPlus_Hosts.txt — updated on 2026-12-19
        REF001\tref001.dstargateway.org\tL
        REF00B\tref00b.example.net
        W4LCO\t192.0.2.44
        REF002\tbad_host!.example.net
        XRF757\txrf757.example.net
        REF001\tduplicate.example.net
        """
        let r = HostParser.parse(dplus, proto: .dplus, format: .dcsText)
        XCTAssertEqual(r.entries.map(\.designator), ["REF001", "REF00B"], "gateway callsigns and foreign prefixes skipped")
        XCTAssertEqual(r.invalid, 1, "only the bad address counts as invalid")
        XCTAssertEqual(r.entries.first?.port, 20001)
        XCTAssertEqual(r.entries.first?.host, "ref001.dstargateway.org")

        let dcs = "DCS006\tdcs006.example.net\nXLX299\t192.0.2.99\nDCS0X\tx.example.net\n"
        let c = HostParser.parse(dcs, proto: .dcs, format: .dcsText)
        XCTAssertEqual(c.entries.map(\.designator), ["DCS006", "XLX299"])
        XCTAssertEqual(c.invalid, 1)
        XCTAssertTrue(c.entries.allSatisfy { $0.port == 30051 })

        let xlx = "299;xlx299.example.net;4004\n0AB;192.0.2.7;4004\nabc;x.example.net;4004\n"
        let x = HostParser.parse(xlx, proto: .dextra, format: .xlxText)
        XCTAssertEqual(x.entries.map(\.designator), ["XLX299", "XLX0AB"])
        XCTAssertTrue(x.entries.allSatisfy { $0.port == 30001 }, "XLX via DExtra uses the DExtra port, not 4004")
        XCTAssertEqual(x.invalid, 1)

        XCTAssertEqual(HostParser.sniffFormat(Data(xlx.utf8), proto: .dplus), .xlxText)
        XCTAssertEqual(HostParser.sniffFormat(Data(dplus.utf8), proto: .dplus), .dcsText)
    }

    func testDStarProtocolsAndSources() {
        for p in [HostProtocol.dextra, .dplus, .dcs] {
            XCTAssertTrue(p.isDStar); XCTAssertTrue(p.operational)
            XCTAssertTrue(p.dstarPrefixes.contains("XLX"), "\(p): XLX reachable")
        }
        XCTAssertEqual(HostProtocol.dextra.dstarPort, 30001)
        XCTAssertEqual(HostProtocol.dplus.dstarPort, 20001)
        XCTAssertEqual(HostProtocol.dcs.dstarPort, 30051)
        XCTAssertFalse(HostProtocol.ysf.isDStar)
    }
}

/// Regression (0.9.0-rc2): the D-STAR card was enabled in the mode strip, but AppSettings.modes (a separate copy of the
/// list) did not contain "D-STAR", so AppModel.setMode ignored the click and the saved mode fell back to M17.
/// The selector, the saved-mode restore and the Last Heard filter now share NetworkModes.all; these tests also check
/// the app's mode enums (read from the sources: the app target cannot be imported) against that list.
final class NetworkModesTests: XCTestCase {
    func testDStarIsSelectable() {
        XCTAssertTrue(NetworkModes.isSelectable("D-STAR"))
        for from in NetworkModes.all where from != "D-STAR" {
            XCTAssertTrue(NetworkModes.shouldSwitch(from: from, to: "D-STAR"), "a click on D-STAR from \(from) selects it")
            XCTAssertTrue(NetworkModes.shouldSwitch(from: "D-STAR", to: from), "and back to \(from)")
        }
        XCTAssertFalse(NetworkModes.shouldSwitch(from: "D-STAR", to: "D-STAR"), "a second click changes nothing")
        XCTAssertEqual(NetworkModes.restored("D-STAR"), "D-STAR", "the saved D-STAR mode survives a restart")
        XCTAssertEqual(NetworkModes.restored("DSTAR"), "M17", "unknown values still fall back to M17")
        XCTAssertFalse(NetworkModes.shouldSwitch(from: "M17", to: "D-STAR "), "exact names only")
    }

    func testEveryModeIsSelectableAndUnique() {
        XCTAssertEqual(NetworkModes.all, ["M17", "DMR", "YSF", "FCS", "D-STAR", "NXDN", "P25", "ASL"])
        XCTAssertEqual(Set(NetworkModes.all).count, NetworkModes.all.count)
        for m in NetworkModes.all { XCTAssertEqual(NetworkModes.restored(m), m) }
    }

    /// Raw values of an enum's single `case a = "A", b = "B"` line in an app source file.
    private func rawValues(file: String, enumName: String) throws -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("Sources/HP6ELADigitalVoiceNative/\(file)"), encoding: .utf8)
        guard let start = src.range(of: "enum \(enumName)") else { XCTFail("enum \(enumName) not found in \(file)"); return [] }
        let body = src[start.upperBound...]
        guard let caseLine = body.split(separator: "\n").first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("case ") && $0.contains("=") }) else {
            XCTFail("no raw-value case line in \(enumName)"); return []
        }
        return caseLine.split(separator: "\"").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
    }

    func testAppModeEnumsMatchTheSelectableList() throws {
        let strip = try rawValues(file: "ModeStrip.swift", enumName: "DigitalMode")
        XCTAssertEqual(strip, NetworkModes.all, "every card in the mode strip can be selected, in the same order")
        let reflector = try rawValues(file: "ReflectorController.swift", enumName: "ReflectorMode")
        XCTAssertTrue(reflector.contains("D-STAR"))
        for m in reflector { XCTAssertTrue(NetworkModes.isSelectable(m), "reflector mode \(m) is selectable, so its panel can appear") }
    }
}
