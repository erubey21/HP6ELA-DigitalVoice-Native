// SPDX-License-Identifier: GPL-3.0-or-later
// Pruebas de la fase D (0.4.0): opciones y perfiles DMR, llavero, sesión DMR completa contra un master en memoria
// (inicio de sesión con SHA-256, opciones, TX bloqueada/permitida, eco con decodificación) y directorio M17 con varias
// fuentes. Sin red. Las pruebas contra el servidor ADN oficial están en Lab/dmr (no forman parte de XCTest).
import CDVDMR
import DVCredentials
import DVDirectory
@testable import DVDMR   // 0.4.4: DMRCall mantiene su inicializador interno (ParrotEchoWatchTests construye llamadas)
import Foundation
import XCTest

final class DMROptionsTests: XCTestCase {
    func testStringsMatchConfirmedExamples() {
        var o = DMROptions()
        o.ts2 = [714, 7144]
        XCTAssertEqual(o.optionsString, "TS2=714,7144;")
        o.ts2 = [714, 7144, 7145, 7146, 7147, 7148, 7149, 71442, 714911, 714999, 9140]
        o.voice = true; o.lang = "es_ES"; o.single = true; o.timer = 10
        XCTAssertEqual(o.optionsString, "TS2=714,7144,7145,7146,7147,7148,7149,71442,714911,714999,9140;VOICE=1;LANG=es_ES;SINGLE=1;TIMER=10;")
        XCTAssertTrue(o.validate().isEmpty)
        var d = DMROptions(); d.radioMode = .duplex
        XCTAssertEqual(d.optionsString, "TS1=0;TS2=0;", "como la calculadora web de ADN")
        XCTAssertEqual(d.dmrGatewayString, "Options=\"TS1=0;TS2=0;\"")
    }

    func testValidationAndParsing() throws {
        var o = DMROptions(); o.ts1 = [714]
        XCTAssertFalse(o.validate().isEmpty, "simplex solo admite TS2")
        o = DMROptions(); o.ts2 = [714, 714, 9990, 0]
        let e = o.validate()
        XCTAssertTrue(e.contains { $0.contains("repetido") })
        XCTAssertTrue(e.contains { $0.contains("9990") })
        XCTAssertTrue(e.contains { $0.contains("fuera de rango") })
        o = DMROptions(); o.lang = "fr_XX"; XCTAssertFalse(o.validate().isEmpty)
        XCTAssertNil(DMROptions.parse("PASS=secreto123"))
        let p = try XCTUnwrap(DMROptions.parse("Options=\"TS1=0;TS2=714,7144;SINGLE=0;TIMER=5;\""))
        XCTAssertEqual(p.radioMode, DMRRadioMode.duplex); XCTAssertEqual(p.ts1, [Int]()); XCTAssertEqual(p.ts2, [714, 7144])
        XCTAssertEqual(p.single, false); XCTAssertEqual(p.timer, 5)
    }

    func testProfileRules() throws {
        // 0.9.0-rc4: the built-in profile carries no operator identity and cannot pass validation until it is entered.
        let blank = DMRProfile.adn7141()
        XCTAssertEqual(blank.callsign, ""); XCTAssertEqual(blank.dmrID, 0)
        XCTAssertFalse(blank.validate(passwordLength: 10).isEmpty, "no identity, no connection")
        XCTAssertEqual(DMRProfile.template(.brandmeister).callsign, ""); XCTAssertEqual(DMRProfile.template(.brandmeister).dmrID, 0)
        let adn = DMRProfile.adn7141(callsign: "HP6ELA", dmrID: 1_234_567, essid: 5)
        XCTAssertEqual(adn.repeaterID, 123_456_705)
        XCTAssertEqual(adn.keychainAccount, "7141.adn.systems#123456705")
        XCTAssertEqual(adn.optionsMode, .selfService)
        XCTAssertTrue(adn.validate(passwordLength: 10).isEmpty)
        XCTAssertFalse(adn.validate(passwordLength: 4).isEmpty, "SelfService exige ≥ 6")
        XCTAssertEqual(blank.reservedESSIDs, [], "0.9.0-rc4: no reserved ESSIDs of the author by default")
        var vps = adn; vps.reservedESSIDs = [3, 2]; vps.essid = 3
        XCTAssertTrue(vps.validate(passwordLength: 10).contains { $0.contains("03") }, "el ESSID del VPS está reservado")
        var bm = DMRProfile.template(.brandmeister); bm.host = "master.example"; bm.optionsMode = .selfService
        XCTAssertFalse(bm.validate(passwordLength: 10).isEmpty, "PASS es propio de ADN")
        let data = try JSONEncoder().encode(adn)
        XCTAssertEqual(try JSONDecoder().decode(DMRProfile.self, from: data), adn)
        XCTAssertTrue(DMRTalkgroup.panama.contains { $0.id == 9990 } && DMRTalkgroup.unlink == 4000)
    }
}

final class KeychainTests: XCTestCase {
    func testStoreReadDeleteAndRedact() throws {
        let service = "net.hp6ela.digitalvoice.native.public.tests.\(UUID().uuidString)"
        do { try Keychain.setPassword("clave-de-prueba-1", service: service, account: "lab#123456705") }
        catch { throw XCTSkip("llavero no disponible en este entorno: \(error.localizedDescription)") }
        defer { try? Keychain.delete(service: service, account: "lab#123456705") }
        XCTAssertEqual(try Keychain.password(service: service, account: "lab#123456705"), "clave-de-prueba-1")
        try Keychain.setPassword("clave-de-prueba-2", service: service, account: "lab#123456705")
        XCTAssertEqual(try Keychain.password(service: service, account: "lab#123456705"), "clave-de-prueba-2")
        XCTAssertTrue(Keychain.hasPassword(service: service, account: "lab#123456705"))
        try Keychain.delete(service: service, account: "lab#123456705")
        XCTAssertNil(try Keychain.password(service: service, account: "lab#123456705"))
        let t = Keychain.redact("RPTO PASS=abcdef123; y clave-de-prueba-2", secrets: ["clave-de-prueba-2"])
        XCTAssertFalse(t.contains("abcdef123")); XCTAssertFalse(t.contains("clave-de-prueba-2"))
    }
}

final class DMRSessionTests: XCTestCase {
    private func labProfile() -> DMRProfile {
        var p = DMRProfile.adn7141(callsign: "HP6ELA", dmrID: 1_234_567, essid: 5); p.host = "127.0.0.1"; return p
    }

    /// Recoge eventos hasta que `until` devuelve true o vence el plazo.
    private func collect(_ s: DMRSession, timeout: TimeInterval, until: @escaping @Sendable ([DMREvent]) -> Bool) async -> [DMREvent] {
        await withTaskGroup(of: [DMREvent].self) { g in
            g.addTask {
                var got: [DMREvent] = []
                for await e in s.events { got.append(e); if until(got) { break } }
                return got
            }
            g.addTask { try? await Task.sleep(for: .seconds(timeout)); return [] }
            let first = await g.next() ?? []
            g.cancelAll()
            return first
        }
    }

    func testLoginOptionsTXBlockedAndEcho() async throws {
        let master = DMRLoopbackMaster(password: "laboratorio-123")
        let s = DMRSession(profile: labProfile(), makeTransport: { _, _ in master })
        let samples = SampleCounter()
        s.audioSink = { pcm in samples.add(pcm.count) }
        try s.connect(password: "laboratorio-123")
        let login = await collect(s, timeout: 5) { $0.contains { if case .link(.connected) = $0 { return true }; return false } }
        XCTAssertTrue(login.contains { if case .link(.connected) = $0 { return true }; return false }, "inicio de sesión")
        XCTAssertTrue(login.contains { if case .optionsSent(.selfService, 0) = $0 { return true }; return false }, "PASS sin longitud ni contenido en el evento")
        XCTAssertEqual(master.receivedOptions, "PASS=<oculto>")
        // TX bloqueada por defecto, incluso en laboratorio
        XCTAssertThrowsError(try s.beginTX(tg: DMRTalkgroup.parrot))
        s.txPolicy = DMRTXPolicy(allowLabHosts: true)
        try s.beginTX(tg: DMRTalkgroup.parrot)
        var ph = 0.0
        for _ in 0..<30 {
            let f: [Int16] = (0..<160).map { _ in ph += 0.1; return Int16(5000 * sin(ph)) }
            s.submitPCM(f)
        }
        s.endTX()
        let echo = await collect(s, timeout: 8) { $0.contains { if case .rxEnd = $0 { return true }; return false } }
        guard case .rxEnd(let call)? = echo.first(where: { if case .rxEnd = $0 { return true }; return false }) else {
            return XCTFail("sin eco")
        }
        XCTAssertEqual(call.src, 1_234_567); XCTAssertEqual(call.dst, 9990); XCTAssertEqual(call.frames, 30)
        XCTAssertTrue(call.terminated); XCTAssertEqual(call.concealed, 0)
        XCTAssertTrue(echo.contains { if case .txEnded(12, _) = $0 { return true }; return false }, "cabecera + 10 ráfagas de voz + terminador")
        XCTAssertEqual(samples.value, 30 * 160)
        let d = s.diagnostics()
        XCTAssertGreaterThan(d.dmrdIn, 10); XCTAssertGreaterThan(d.dmrdOut, 10)
        s.disconnect()
    }

    func testWrongPasswordIsRefusedWithoutRetries() async throws {
        let master = DMRLoopbackMaster(password: "la-buena-123")
        let s = DMRSession(profile: labProfile(), makeTransport: { _, _ in master })
        try s.connect(password: "la-mala-1234")
        let ev = await collect(s, timeout: 5) { $0.contains { if case .link(.refused) = $0 { return true }; return false } }
        XCTAssertTrue(ev.contains { if case .link(.refused(let r)) = $0 { return r.contains("contraseña") }; return false })
        XCTAssertFalse(master.loggedIn)
        XCTAssertEqual(s.diagnostics().logins, 1)
        s.disconnect()
    }

    func testInvalidProfileIsRejectedBeforeConnecting() {
        // ESSID that the operator's other equipment uses on the same master. 0.9.0-rc4: the reserved list is empty by
        // default (it used to hold the author's own equipment), so the test declares it instead of relying on that default.
        var p = labProfile(); p.reservedESSIDs = [3]; p.essid = 3
        let s = DMRSession(profile: p, makeTransport: { _, _ in DMRLoopbackMaster(password: "x") })
        XCTAssertThrowsError(try s.connect(password: "laboratorio-123"))
        // 0.9.0-rc4: the built-in profile without operator identity is refused before any datagram is sent.
        var blank = DMRProfile.adn7141(); blank.host = "127.0.0.1"
        let master = DMRLoopbackMaster(password: "laboratorio-123")
        let s2 = DMRSession(profile: blank, makeTransport: { _, _ in master })
        XCTAssertThrowsError(try s2.connect(password: "laboratorio-123"))
        XCTAssertFalse(master.loggedIn)
        var noID = labProfile(); noID.dmrID = 0
        XCTAssertThrowsError(try DMRSession(profile: noID, makeTransport: { _, _ in DMRLoopbackMaster(password: "x") }).connect(password: "laboratorio-123"))
    }
}

final class SampleCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func add(_ k: Int) { lock.withLock { n += k } }
    var value: Int { lock.withLock { n } }
}

final class DirectorySourcesTests: XCTestCase {
    private func list(_ base: String, n: Int, host: String = "10.0.0.1", extra: String = "") -> Data {
        Data(((0..<n).map { String(format: "\(base)%03d \(host) 17000", $0) }.joined(separator: "\n") + extra).utf8)
    }

    func testPriorityConflictsVerifiedAndLastKnownGood() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dirsrc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = M17DirectoryStore(directory: dir, seedURL: nil)
        let official = M17DirectoryStore.builtinSources[0], mirror = M17DirectoryStore.builtinSources.last!
        XCTAssertTrue(official.isHTTPS && official.official && !mirror.isHTTPS)
        XCTAssertEqual(store.allSources().last?.url, mirror.url, "el espejo HTTP va detrás de todas las HTTPS")
        try store.accept(list("M17-", n: 40, extra: "\nM17-HP3 m17-hp3.2ham.link 17000"), from: official.url)
        // el espejo HTTP publica otra dirección para M17-HP3 y un reflector que la oficial no tiene
        try store.accept(list("M17-", n: 40, extra: "\nM17-HP3 203.0.113.9 17000\nM17-ZZZ 203.0.113.10 17000"), from: mirror.url)
        let hp3 = try XCTUnwrap(store.items.first { $0.name == "M17-HP3" })
        XCTAssertEqual(hp3.host, "m17-hp3.2ham.link", "HTTP no sustituye a HTTPS")
        XCTAssertNotNil(hp3.conflict)
        XCTAssertEqual(store.items.filter { $0.name == "M17-HP3" }.count, 1, "sin duplicados")
        let zzz = try XCTUnwrap(store.items.first { $0.name == "M17-ZZZ" })
        XCTAssertEqual(zzz.insecureOnly, true)
        // destino verificado: una fuente HTTP no lo cambia aunque la HTTPS desaparezca
        store.markVerified(zzz)
        try store.accept(list("M17-", n: 40, extra: "\nM17-ZZZ 198.51.100.7 17000"), from: mirror.url)
        XCTAssertEqual(store.items.first { $0.name == "M17-ZZZ" }?.host, "203.0.113.10")
        // una respuesta inválida de una fuente no borra su copia válida ni afecta a las demás
        XCTAssertThrowsError(try store.accept(Data("<html>404 Not Found</html>".utf8), from: mirror.url))
        XCTAssertNotNil(store.items.first { $0.name == "M17-ZZZ" })
        XCTAssertNotNil(store.status.sources.first { $0.url == mirror.url }?.lastError)
        XCTAssertEqual(store.status.sources.first { $0.url == official.url }?.entries, 41)
        // espejos de usuario
        XCTAssertThrowsError(try store.addSource(name: "x", url: "ftp://nope"))
        try store.addSource(name: "Mi espejo", url: "https://example.org/M17Hosts.txt")
        XCTAssertTrue(store.allSources().contains { $0.userDefined && $0.name == "Mi espejo" })
        try store.setEnabled(url: mirror.url, false)
        XCTAssertNil(store.items.first { $0.name == "M17-ZZZ" }, "fuente desactivada")
        try store.removeSource(url: "https://example.org/M17Hosts.txt")
        XCTAssertFalse(store.allSources().contains { $0.userDefined })
        // entradas manuales por delante de todo
        try store.saveUser(M17Reflector(name: "M17-HP3", host: "192.168.1.50", port: 17000, origin: .user))
        XCTAssertEqual(store.items.first { $0.name == "M17-HP3" }?.origin, .user)
    }
}

// MARK: 0.4.3 — diagnóstico de TX y eco del Parrot

extension DMRSessionTests {
    /// Cadena completa contra el master en memoria: contadores de micrófono, AMBE+2, ráfagas y DMRD (cabecera + 10 + terminador),
    /// tramas de tamaño incorrecto contadas (antes se descartaban en silencio) y eco del Parrot detectado por ParrotEchoWatch.
    func testTXStatsAndParrotEchoDetection() async throws {
        let master = DMRLoopbackMaster(password: "laboratorio-123")
        let s = DMRSession(profile: labProfile(), makeTransport: { _, _ in master })
        try s.connect(password: "laboratorio-123")
        _ = await collect(s, timeout: 5) { $0.contains { if case .link(.connected) = $0 { return true }; return false } }
        s.submitPCM([Int16](repeating: 0, count: 160))               // sin TX: no cuenta
        s.txPolicy = DMRTXPolicy(allowLabHosts: true)
        try s.beginTX(tg: DMRTalkgroup.parrot)
        var ph = 0.0
        for k in 0..<30 {
            let f: [Int16] = (0..<160).map { _ in ph += 0.1; return Int16(5000 * sin(ph)) }
            s.submitPCM(f)
            if k == 10 { s.submitPCM([Int16](repeating: 0, count: 320)) }   // tamaño incorrecto
        }
        s.endTX()
        let ev = await collect(s, timeout: 8) { $0.contains { if case .rxEnd = $0 { return true }; return false } }
        let progress: [DMRTXStats] = ev.compactMap { if case .txProgress(let st) = $0 { return st }; return nil }
        guard let last = progress.last else { return XCTFail("sin txProgress") }
        XCTAssertEqual(last.tg, 9990)
        XCTAssertEqual(last.micFrames, 30)
        XCTAssertEqual(last.rejectedFrames, 1)
        XCTAssertEqual(last.encodedFrames, 30)
        XCTAssertEqual(last.voiceBursts, 10)
        XCTAssertEqual(last.dmrdSent, 12, "cabecera + 10 ráfagas + terminador")
        XCTAssertEqual(last.sendErrors, 0)
        XCTAssertTrue(last.headerSent); XCTAssertTrue(last.terminatorSent)
        XCTAssertNotNil(last.ended)
        XCTAssertEqual(last.localProblems, ["1 tramas del micrófono con tamaño incorrecto"])
        XCTAssertGreaterThanOrEqual(progress.count, 11, "un aviso al empezar, uno por ráfaga y uno al terminar")

        var watch = ParrotEchoWatch(timeout: 15)
        watch.txEnded(tg: last.tg, privateCall: last.privateCall, at: Date(), dmrdIn: 0)
        for e in ev {
            if case .rxStart(let c) = e { watch.rxStarted(c) }
            if case .rxEnd(let c) = e { watch.rxEnded(c) }
        }
        guard case .received(let src, let frames, _) = watch.state else { return XCTFail("eco no detectado: \(watch.state)") }
        XCTAssertEqual(src, 1_234_567); XCTAssertEqual(frames, 30)
        s.disconnect()
    }
}

final class ParrotEchoWatchTests: XCTestCase {
    private func call(src: UInt32 = 1_234_567, dst: UInt32, priv: Bool = false, frames: UInt32 = 0) -> DMRCall {
        var c = DMRCall(src: src, dst: dst, slot: 2, privateCall: priv, stream: 1, lcSource: "cabecera", start: Date())
        c.frames = frames
        return c
    }

    func testOnlyGroupCallsToParrotAreWatched() {
        var w = ParrotEchoWatch()
        w.txEnded(tg: 714, privateCall: false, at: Date(), dmrdIn: 0)
        XCTAssertEqual(w.state, .idle)
        w.txEnded(tg: 9990, privateCall: true, at: Date(), dmrdIn: 0)
        XCTAssertEqual(w.state, .idle)
        w.txEnded(tg: 9990, privateCall: false, at: Date(), dmrdIn: 0)
        if case .waiting = w.state {} else { XCTFail("\(w.state)") }
    }

    func testOtherTrafficIsNotTakenAsEcho() {
        var w = ParrotEchoWatch()
        w.txEnded(tg: 9990, privateCall: false, at: Date(), dmrdIn: 0)
        XCTAssertFalse(w.rxStarted(call(src: 1_230_001, dst: 7144)))
        XCTAssertTrue(w.rxStarted(call(dst: 9990)))
        XCTAssertTrue(w.rxEnded(call(dst: 9990, frames: 50)))
        guard case .received(let src, let frames, let secs) = w.state else { return XCTFail("\(w.state)") }
        XCTAssertEqual(src, 1_234_567); XCTAssertEqual(frames, 50); XCTAssertEqual(secs, 1.0, accuracy: 1e-9)
    }

    func testTimeoutReportsWhetherTheMasterSentAnything() {
        let t0 = Date()
        var w = ParrotEchoWatch(timeout: 15)
        w.txEnded(tg: 9990, privateCall: false, at: t0, dmrdIn: 100)
        XCTAssertFalse(w.check(now: t0.addingTimeInterval(5), dmrdIn: 100))
        XCTAssertTrue(w.check(now: t0.addingTimeInterval(15.5), dmrdIn: 100))
        guard case .missing(let n, let secs) = w.state else { return XCTFail("\(w.state)") }
        XCTAssertEqual(n, 0); XCTAssertEqual(secs, 15.5, accuracy: 1e-3)
        XCTAssertTrue(w.description?.contains("no devolvió ningún paquete") ?? false)
        var w2 = ParrotEchoWatch(timeout: 15)
        w2.txEnded(tg: 9990, privateCall: false, at: t0, dmrdIn: 100)
        w2.check(now: t0.addingTimeInterval(16), dmrdIn: 140)
        guard case .missing(let n2, _) = w2.state else { return XCTFail("\(w2.state)") }
        XCTAssertEqual(n2, 40)
        XCTAssertTrue(w2.description?.contains("40 paquetes") ?? false)
    }
}
