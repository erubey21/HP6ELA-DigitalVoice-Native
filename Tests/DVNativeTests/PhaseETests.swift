// SPDX-License-Identifier: GPL-3.0-or-later
// Pruebas de la fase E (0.5.0): sesiones YSF DN y NXDN completas contra reflectores en memoria (enlace, TX bloqueada
// por la política, DG-ID 00–99, eco decodificado, desconexión con YSFU/NXDNU), directorios multiprotocolo (análisis,
// validación HostGuard, conflictos, entradas manuales, DVRef, índice HTTP) y la base local de IDs (RadioID).
// Sin red. Solo API pública: no hace falta @testable (lección de 0.4.3).
import CDVNXDN
import CDVYSF
import DVBackend
import DVDirectory
import DVNXDN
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

final class YSFSessionTests: XCTestCase {
    private func profile(dg: Int = 0) -> YSFProfile {
        YSFProfile(callsign: "HP6ELA", reflectorID: "00001", reflectorName: "LAB", host: "127.0.0.1", port: 42000, txDGID: dg)
    }

    func testLinkPolicyDGIDAndEcho() async throws {
        let refl = YSFLoopbackReflector()
        let s = YSFSession(profile: profile(dg: 37), makeTransport: { _, _ in refl })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked), "enlace con YSFP")
        XCTAssertGreaterThanOrEqual(refl.polls, 1)
        XCTAssertThrowsError(try s.beginTX(), "solo recepción por defecto: la TX exige habilitarla")
        XCTAssertEqual(refl.dataReceived, 0, "nada enviado sin habilitar la TX")
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(25) { s.submitPCM(f) }
        s.endTX(reason: "prueba")
        let echo = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        guard case .rxEnd(let c)? = echo.first(where: isRXEnd) else { return XCTFail("sin eco") }
        XCTAssertEqual(c.source, "HP6ELA"); XCTAssertEqual(c.dgid, 37, "DG-ID de TX en el FICH")
        XCTAssertEqual(c.frames, 25); XCTAssertTrue(c.terminated); XCTAssertEqual(c.concealed, 0); XCTAssertEqual(c.errors, 0)
        XCTAssertTrue(echo.contains { if case .txEnded(7, _) = $0 { return true }; return false }, "cabecera + 5 paquetes de voz + terminador")
        XCTAssertEqual(samples.value, 25 * 160)
        let d = s.diagnostics()
        XCTAssertEqual(d.dataOut, 7); XCTAssertGreaterThanOrEqual(d.dataIn, 7)
        s.disconnect()
        XCTAssertEqual(refl.unlinks, 3, "YSFU tres veces, como YSFGateway")
    }

    func testRXDGIDSquelchAndValidation() async throws {
        XCTAssertFalse(profile(dg: 100).validate().isEmpty)
        XCTAssertTrue(profile(dg: 99).validate().isEmpty)
        let refl = YSFLoopbackReflector()
        let s = YSFSession(profile: profile(dg: 5), makeTransport: { _, _ in refl })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        s.rxDGID = 6                                   // silenciador local distinto del DG-ID transmitido
        try s.connect()
        _ = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(10) { s.submitPCM(f) }
        s.endTX()
        let echo = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        guard case .rxEnd(let c)? = echo.first(where: isRXEnd) else { return XCTFail("sin eco") }
        XCTAssertTrue(c.filtered); XCTAssertEqual(c.dgid, 5)
        XCTAssertEqual(samples.value, 0, "audio silenciado por el DG-ID de RX")
        s.disconnect()
    }

    func testNoReplyNeverLinksAndNeverTransmits() async throws {
        let refl = YSFLoopbackReflector(); refl.answerPolls = false
        let s = YSFSession(profile: profile(), makeTransport: { _, _ in refl })
        s.txAllowedByPolicy = true
        try s.connect()
        let ev = await collect(s, timeout: 1.5) { $0.contains(where: isLinked) }
        XCTAssertFalse(ev.contains(where: isLinked))
        XCTAssertThrowsError(try s.beginTX(), "sin enlace no se transmite")
        XCTAssertEqual(refl.dataReceived, 0)
        s.disconnect()
    }
}

final class NXDNSessionTests: XCTestCase {
    private func profile() -> NXDNProfile {
        NXDNProfile(callsign: "HP6ELA", nxdnID: 12345, tg: 7144, reflectorName: "LAB", host: "127.0.0.1", port: 41400)
    }

    func testLinkPolicyAndEcho() async throws {
        let refl = NXDNLoopbackReflector()
        let s = NXDNSession(profile: profile(), makeTransport: { _, _ in refl })
        let samples = Counter()
        s.audioSink = { samples.add($0.count) }
        try s.connect()
        let up = await collect(s, timeout: 5) { $0.contains(where: isLinked) }
        XCTAssertTrue(up.contains(where: isLinked), "enlace con NXDNP")
        XCTAssertThrowsError(try s.beginTX())
        s.txAllowedByPolicy = true
        try s.beginTX()
        for f in tone(20) { s.submitPCM(f) }
        s.endTX()
        let echo = await collect(s, timeout: 8) { $0.contains(where: isRXEnd) }
        guard case .rxEnd(let c)? = echo.first(where: isRXEnd) else { return XCTFail("sin eco") }
        XCTAssertEqual(c.sourceID, 12345); XCTAssertEqual(c.destination, "TG 7144")
        XCTAssertEqual(c.frames, 20); XCTAssertTrue(c.terminated); XCTAssertEqual(c.errors, 0)
        XCTAssertTrue(echo.contains { if case .txEnded(7, _) = $0 { return true }; return false }, "cabecera + 5 paquetes de voz + terminador")
        XCTAssertEqual(samples.value, 20 * 160)
        // Cabecera idéntica a la de NXDNGateway (Voice::createHeader): LICH 0x83, SACCH idle, VCALL de grupo.
        let first = try XCTUnwrap(refl.firstData).map { $0 }
        XCTAssertEqual(Array(first[0..<10]), Array("NXDND".utf8) + [0x30, 0x39, 0x1B, 0xE8, 0x05])
        XCTAssertEqual(Array(first[10..<18]), [0x83, 0x01, 0x10, 0x00, 0x0F, 0x01, 0x00, 0x20])
        s.disconnect()
        XCTAssertEqual(refl.unlinks, 3, "NXDNU tres veces, como NXDNGateway")
    }

    func testProfileValidation() {
        var p = profile(); XCTAssertTrue(p.validate().isEmpty)
        p.nxdnID = 0; XCTAssertFalse(p.validate().isEmpty)
        p = profile(); p.tg = 0; XCTAssertFalse(p.validate().isEmpty)
        XCTAssertEqual(NXDNProfile.chiriquiLink().tg, 7144)
        XCTAssertEqual(NXDNProfile.chiriquiLink().nxdnID, 0, "0.9.0-rc4: no NXDN ID by default")
        XCTAssertFalse(NXDNProfile.chiriquiLink().validate().isEmpty, "no identity, no connection")
        XCTAssertEqual(YSFProfile.chiriquiLink().callsign, "")
        XCTAssertEqual(NXDNProfile.chiriquiLink(callsign: "HP6ELA", nxdnID: 12345).nxdnID, 12345)
        XCTAssertEqual(YSFProfile.chiriquiLink().reflectorID, "24542")
    }
}

final class HostDirectoryTests: XCTestCase {
    private func ysfText(_ n: Int, hostFor: (Int) -> String = { "10.0.\($0 / 250).\($0 % 250 + 1)" }) -> Data {
        var t = "# YSF_Hosts.txt\n# Generated: 2026-12-10 01:17:40 UTC\n"
        for i in 1...n { t += String(format: "%05d", i) + ";XX-R\(i);Desc \(i);\(hostFor(i));42000;000;\n" }
        t += "24542;PA-Chiriqui-Link;Chiriqui-Link;190.140.37.105;42000;000;\n"
        return Data(t.utf8)
    }
    private func nxdnText(_ n: Int) -> Data {
        var t = "# NXDN_Hosts.txt\n"
        for i in 1...n { t += "\(i)\tnxdn\(i).example.org\t41400\n" }
        t += "7144\tnxdn-hp3.2ham.link\t41400\n"
        return Data(t.utf8)
    }
    private func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testParsersAndValidation() throws {
        let (y, bad) = HostParser.parse(String(decoding: ysfText(150), as: UTF8.self), proto: .ysf, format: .ysfText)
        XCTAssertEqual(bad, 0); XCTAssertEqual(y.count, 151)
        let ch = try XCTUnwrap(y.first { $0.designator == "24542" })
        XCTAssertEqual(ch.host, "190.140.37.105"); XCTAssertEqual(ch.country, "PA"); XCTAssertEqual(ch.port, 42000)
        let (nx, _) = HostParser.parse(String(decoding: nxdnText(40), as: UTF8.self), proto: .nxdn, format: .tgHostPort)
        XCTAssertEqual(nx.first { $0.designator == "7144" }?.host, "nxdn-hp3.2ham.link")
        // Validación HostGuard: HTML, vacío, demasiado pocos, demasiadas líneas inválidas, caída brusca.
        XCTAssertThrowsError(try HostParser.validate(Data("<!DOCTYPE html><html><title>404 Not Found</title>".utf8), proto: .ysf, format: .ysfText, previous: 0))
        XCTAssertThrowsError(try HostParser.validate(Data(), proto: .ysf, format: .ysfText, previous: 0))
        XCTAssertThrowsError(try HostParser.validate(ysfText(20), proto: .ysf, format: .ysfText, previous: 0), "mínimo 100 reflectores YSF")
        var junk = String(decoding: ysfText(150), as: UTF8.self)
        for i in 0..<40 { junk += "basura \(i);;;\n" }
        XCTAssertThrowsError(try HostParser.validate(Data(junk.utf8), proto: .ysf, format: .ysfText, previous: 0), "demasiadas líneas inválidas")
        XCTAssertThrowsError(try HostParser.validate(ysfText(120), proto: .ysf, format: .ysfText, previous: 400), "caída brusca")
        let ok = try HostParser.validate(ysfText(150), proto: .ysf, format: .ysfText, previous: 140)
        XCTAssertEqual(ok.entries.count, 151); XCTAssertEqual(ok.generated, "2026-12-10 01:17:40 UTC")
        // Puertos y designadores fuera de rango
        let (bad2, inv) = HostParser.parse("123;X;Y;h.example;42000;000;\n00001;X;Y;h.example;70000;000;\n00002;X;Y;h e;42000;000;\n", proto: .ysf, format: .ysfText)
        XCTAssertTrue(bad2.isEmpty); XCTAssertEqual(inv, 3)
    }

    func testDVRefJSONAndIndexDiscovery() throws {
        let json = """
        {"status":"success","generated_at":"2026-12-10T00:00:00Z","_dvref_metadata":{},"data":{"reflectors":[
         {"designator":"24542","name":"PA-Chiriqui-Link","description":"Chiriqui-Link","dns":null,"ipv4":"190.140.37.105","port":42000,"country":"PA"},
         {"designator":"9","name":"Corto","dns":"ysf.example.org","port":42000,"country":"GB"},
         {"designator":"00003","name":"Malo","dns":"","ipv4":"","port":42000}]}}
        """
        let r = try HostParser.parseDVRef(Data(json.utf8), proto: .ysf)
        XCTAssertEqual(r.entries.count, 2); XCTAssertEqual(r.invalid, 1)
        XCTAssertEqual(r.entries.first?.host, "190.140.37.105")
        XCTAssertEqual(r.entries.last?.designator, "00009", "designador YSF normalizado a 5 cifras")
        XCTAssertThrowsError(try HostParser.parseDVRef(Data("{\"detail\":\"Anonymous DVRef API clients may retrieve this resource once every six hours.\"}".utf8), proto: .ysf))
        let html = "<html><body><a href=\"../\">..</a><a href=\"YSF_Hosts.txt\">YSF_Hosts.txt</a><a href=\"NXDNHosts.txt\">n</a><a href=\"/etc/passwd\">x</a><a href=\"http://evil/YSFHosts.txt\">e</a></body></html>"
        let links = HostParser.indexLinks(html)
        XCTAssertEqual(HostParser.pickFile(links, proto: .ysf), "YSF_Hosts.txt")
        XCTAssertEqual(HostParser.pickFile(links, proto: .nxdn), "NXDNHosts.txt")
        XCTAssertNil(HostParser.pickFile(links, proto: .p25))
        XCTAssertFalse(links.contains { $0.contains("passwd") || $0.contains("evil") }, "solo enlaces relativos del mismo directorio")
        XCTAssertEqual(HostParser.sniffFormat(ysfText(5), proto: .ysf), .ysfText)
        XCTAssertNil(HostParser.sniffFormat(nxdnText(5), proto: .ysf), "un listado NXDN no se acepta como YSF")
    }

    func testStoreMergeConflictsManualAndAtomicReplacement() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HostDirectoryStore(directory: dir)
        let srcs = store.allSources(.ysf)
        let https = try XCTUnwrap(srcs.first { $0.isHTTPS && $0.format == .ysfText })
        let http = try XCTUnwrap(srcs.first { !$0.isHTTPS })
        try store.accept(ysfText(150), from: https)
        XCTAssertEqual(store.items(.ysf).count, 151)
        // Una fuente HTTP con otra dirección para 24542 no la cambia: queda anotada como conflicto.
        let other = ysfText(150) { $0 == 1 ? "10.9.9.9" : "10.0.\($0 / 250).\($0 % 250 + 1)" }
        var txt = String(decoding: other, as: UTF8.self)
        txt = txt.replacingOccurrences(of: "190.140.37.105", with: "203.0.113.7")
        try store.accept(Data(txt.utf8), from: http, resolvedFile: "YSF_Hosts.txt")
        let ch = try XCTUnwrap(store.find(.ysf, designator: "24542"))
        XCTAssertEqual(ch.host, "190.140.37.105"); XCTAssertNotNil(ch.conflict)
        XCTAssertGreaterThanOrEqual(store.status(.ysf).conflicts, 2)
        XCTAssertEqual(store.status(.ysf).sources.first { $0.id == http.id }?.resolvedFile, "YSF_Hosts.txt")
        // Entrada manual: se conserva tras una actualización y gana sobre las fuentes.
        try store.saveManual(HostEntry(proto: .ysf, designator: "99999", name: "MI-LAB", host: "192.0.2.10", port: 42001, manual: true))
        try store.accept(ysfText(155), from: https)
        XCTAssertEqual(store.find(.ysf, designator: "99999")?.manual, true)
        XCTAssertThrowsError(try store.saveManual(HostEntry(proto: .ysf, designator: "12", host: "h", port: 1)), "designador YSF de 5 cifras")
        // Una descarga inválida no sustituye la copia válida.
        XCTAssertThrowsError(try store.accept(Data("<html>error</html>".utf8), from: https))
        XCTAssertEqual(store.items(.ysf).filter { !$0.manual }.count, 156)
        XCTAssertEqual(store.search(.ysf, "chiriqui").first?.designator, "24542")
        XCTAssertEqual(store.search(.ysf, "PA").contains { $0.designator == "24542" }, true)
        // 0.6.0 (phase F): P25 is operational. 0.7.0 (phase G): FCS and AllStarLink too.
        // 0.9.0 (phase I): D-STAR is enabled, so its three directories (DCS, DExtra, DPlus, each with XLX) are operational
        // and HostDirectoryStore.update downloads them. Until 0.8.1 this line asserted that DCS was still disabled.
        XCTAssertTrue(HostProtocol.p25.operational); XCTAssertTrue(HostProtocol.nxdn.operational)
        XCTAssertTrue(HostProtocol.fcs.operational); XCTAssertTrue(HostProtocol.allstar.operational)
        XCTAssertTrue(HostProtocol.dcs.operational); XCTAssertTrue(HostProtocol.dextra.operational); XCTAssertTrue(HostProtocol.dplus.operational)
        XCTAssertEqual(HostProtocol.allCases.filter { !$0.operational }, [], "every directory protocol has an enabled mode")
    }
}

final class RadioIDTests: XCTestCase {
    func testParseValidateAndLookup() throws {
        var csv = "RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY\r\n"
        for i in 1...2500 { csv += "\(100_000 + i),HP\(i)XX,Nombre \(i),,Ciudad,,Panama\r\n" }
        csv += "12345,HP6ELA,Test,,Springfield,State,Panama\r\n\"12346\",\"HP6TST\",\"A, B\",,,,Panama\r\nxx,bad\r\n"
        let (r, bad, header) = RadioIDParser.parse(Data(csv.utf8))
        XCTAssertTrue(header); XCTAssertEqual(bad, 1)
        XCTAssertEqual(r[12345]?.callsign, "HP6ELA")
        XCTAssertEqual(r[12346]?.name, "A, B", "comillas con coma")
        XCTAssertNil(r[1], "un ID no registrado no se inventa")
        XCTAssertNoThrow(try RadioIDParser.validate(Data(csv.utf8), kind: .nxdn, previous: 0))
        XCTAssertThrowsError(try RadioIDParser.validate(Data("<html></html>".utf8), kind: .nxdn, previous: 0))
        XCTAssertThrowsError(try RadioIDParser.validate(Data("RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY\n1,A1A,,,,,X\n".utf8), kind: .nxdn, previous: 3000))
    }
}
