// SPDX-License-Identifier: GPL-3.0-or-later
// Fase H.1 (0.8.0): índice de identificaciones DMR, ranuras TS1/TS2 independientes, origen de las comunicaciones,
// estadística de recepción y Last Heard. Las mediciones de rendimiento se imprimen con el prefijo «BENCH-» (el
// resumen de la campaña las recoge); no hay umbrales de tiempo, para no depender de la carga de la máquina.
import CDVDMR
import DVActivity
import DVBackend
import DVDirectory
import DVDMR
import DVLocalBackend
import Foundation
import SQLite3
import XCTest

// MARK: datos de prueba reproducibles

/// CSV sintético con la forma de RadioID user.csv (el mismo generador que la prueba de arranque).
enum SyntheticRadioID {
    static func make(rows: Int, seed: UInt64 = 0x48503645) -> Data { RadioIDBenchmark.syntheticCSV(rows: rows, seed: seed) }

    /// Filas con defectos: ID no numérico, indicativo vacío o largo, menos de 7 campos, ID repetido, cabecera repetida.
    static let defects = """
        abc,HP1AA,Malo,,X,,Panama
        5,,SinIndicativo,,X,,Panama
        6,HP1TOOLONGCALL,Largo,,X,,Panama
        7,HP1AB,Corto
        8,HP1AC,Primero,,X,,Panama
        8,HP1AD,Segundo,,X,,Panama
        9, hp1ae ,Minúsculas, Recortadas ,X,,Panama
        """
}

// MARK: índice de identificaciones

final class DigitalIDIndexTests: XCTestCase {
    func testMatchesLegacyParserRecordForRecord() {
        var data = SyntheticRadioID.make(rows: 3_000)
        data.append(Data(("\n" + SyntheticRadioID.defects + "\n").utf8))
        let legacy = RadioIDParser.parse(data)
        let index = DigitalIDIndex.build(data)
        XCTAssertTrue(index.header)
        XCTAssertEqual(index.count, legacy.records.count)
        XCTAssertEqual(index.invalid, legacy.invalid)
        XCTAssertEqual(index.duplicates, 1, "ID 8 dos veces")
        for (id, r) in legacy.records { XCTAssertEqual(index.record(id: id), r, "ID \(id)") }
        XCTAssertEqual(index.record(id: 8)?.callsign, "HP1AD", "con ID repetido vale el último, como el diccionario anterior")
        XCTAssertEqual(index.record(id: 9)?.callsign, "HP1AE")
        XCTAssertEqual(index.record(id: 9)?.name, "Minúsculas Recortadas")
        XCTAssertNil(index.record(id: 6)); XCTAssertNil(index.record(id: 999_999_999))
        XCTAssertNil(DigitalIDIndex.empty.record(id: 1))
    }

    func testCallsignLookupAndQuickSearch() {
        let csv = """
            RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY
            1234567,HP6ELA,Test,Operator,Springfield,State,Panama
            1234568,HP6ELA,Test,Operator,Springfield,State,Panama
            1230001,HP1TST,Ana,,City,Region,Panama
            3100001,K1ABC,John,Smith,Boston,MA,United States
            """
        let x = DigitalIDIndex.build(Data(csv.utf8))
        XCTAssertEqual(x.records(callsign: "hp6ela").map(\.id), [1_234_567, 1_234_568], "varios ID por indicativo, en orden")
        XCTAssertEqual(x.records(callsign: "HP6EL"), [], "exacto: un prefijo no basta")
        XCTAssertEqual(x.search("HP").map(\.callsign), ["HP1TST", "HP6ELA", "HP6ELA"])
        XCTAssertEqual(x.search("hp6", limit: 1).count, 1)
        XCTAssertEqual(x.search("1230001").first?.callsign, "HP1TST", "un número busca el ID")
        XCTAssertEqual(x.search("ZZ"), [])
        XCTAssertEqual(x.record(id: 1_230_001)?.name, "Ana", "datos incompletos (sin apellido) aceptados")
    }

    func testValidationRulesUnchanged() throws {
        let ok = SyntheticRadioID.make(rows: 2_500)
        XCTAssertNoThrow(try DigitalIDIndex.validated(ok, kind: .nxdn, previous: 0))
        XCTAssertThrowsError(try DigitalIDIndex.validated(Data("<html></html>".utf8), kind: .nxdn, previous: 0))
        XCTAssertThrowsError(try DigitalIDIndex.validated(Data("1,A1A,,,,,X\n".utf8), kind: .nxdn, previous: 0), "sin cabecera")
        XCTAssertThrowsError(try DigitalIDIndex.validated(SyntheticRadioID.make(rows: 2_500), kind: .nxdn, previous: 6_000), "caída brusca")
        XCTAssertThrowsError(try DigitalIDIndex.validated(SyntheticRadioID.make(rows: 2_500), kind: .dmr, previous: 0), "mínimo DMR 50 000")
    }

    /// Consultas concurrentes mientras se sustituye el índice: cada respuesta es la del índice anterior o la del nuevo.
    func testConcurrentLookupsDuringIndexSwap() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("radioid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RadioIDStore(directory: dir)
        let a = DigitalIDIndex.build(SyntheticRadioID.make(rows: 5_000, seed: 1))
        let b = DigitalIDIndex.build(SyntheticRadioID.make(rows: 5_000, seed: 2))
        store.install(.dmr, index: a, date: Date())
        let probe = Array(Set(a.search("H", limit: 300).map(\.id) + b.search("K", limit: 300).map(\.id)))
        let bad = SampleCounter()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for i in 0..<400 { store.install(.dmr, index: i % 2 == 0 ? b : a, date: Date()) }
            done.signal()
        }
        DispatchQueue.concurrentPerform(iterations: 8) { w in
            for k in 0..<20_000 {
                let id = probe[(k &* 7 &+ w) % probe.count]
                let r = store.lookup(id, kind: .dmr)
                if r != a.record(id: id) && r != b.record(id: id) { bad.add(1) }
            }
        }
        done.wait()
        XCTAssertEqual(bad.value, 0)
        XCTAssertEqual(store.status.dmrRecords, a.count)
    }

    /// Antes/después con el mismo CSV sintético (100 000 filas): carga, consultas y memoria (compilación de pruebas,
    /// sin optimizar; la prueba de arranque mide la compilación Release con 300 000 filas).
    func testBenchmarkLegacyDictionaryVersusIndex() {
        let r = RadioIDBenchmark.run(rows: 100_000)
        XCTAssertTrue(r.identical, "mismos registros y mismas respuestas")
        print("BENCH-DMRID (XCTest, Debug) " + r.line)
    }
}

// MARK: estadística de recepción

final class RXMetricsTests: XCTestCase {
    private let frame = 60_000_000 as UInt64        // 60 ms (una ráfaga DMR)

    func testJitterRegularIrregularAndConcealed() {
        var s = RXStreamStats()
        for i in 0..<50 { s.notePacket(samples: 480, arrivalNanoseconds: UInt64(i) * frame) }
        XCTAssertEqual(s.jitter ?? -1, 0, accuracy: 0.001, "llegadas regulares: jitter 0")
        XCTAssertEqual(s.maxGapMs, 60, accuracy: 0.001)
        var t = RXStreamStats(), at: UInt64 = 0
        for i in 0..<400 { at += i % 2 == 0 ? 40_000_000 : 80_000_000; t.notePacket(samples: 480, arrivalNanoseconds: at) }
        XCTAssertEqual(t.jitter ?? 0, 20, accuracy: 1.0, "|D| = 20 ms constante → J converge a 20 ms")
        var u = RXStreamStats()
        u.notePacket(samples: 480, arrivalNanoseconds: 0)
        u.notePacket(samples: 960, arrivalNanoseconds: 2 * frame)    // una ráfaga perdida: 3 tramas ocultadas + 3 reales
        XCTAssertEqual(u.jitter ?? -1, 0, accuracy: 0.001, "las tramas ocultadas ocupan el hueco: no es jitter")
        XCTAssertNil(RXStreamStats().jitter, "sin dos paquetes: N/D")
    }

    func testAudioLevelDBFS() {
        var s = RXStreamStats()
        let sine: [Int16] = (0..<1600).map { Int16(32767 * sin(Double($0) * 2 * .pi / 40)) }
        s.notePacket(samples: sine.count, arrivalNanoseconds: 0, pcm: sine)
        XCTAssertEqual(s.levelDBFS ?? 0, -3.01, accuracy: 0.1, "seno a fondo de escala ≈ −3 dBFS RMS")
        XCTAssertEqual(s.peakDBFS ?? -99, 0, accuracy: 0.01)
        var q = RXStreamStats()
        q.notePacket(samples: 160, arrivalNanoseconds: 0, pcm: [Int16](repeating: 0, count: 160))
        XCTAssertNil(q.levelDBFS, "silencio digital: N/D, no −∞")
    }

    func testLossPerProtocolAndUnavailableMetrics() {
        var d = RXMetrics(proto: "DMR"); d.frames = 30; d.lostPackets = 10    // 10 ráfagas recibidas, 10 perdidas
        XCTAssertEqual(d.lossPercent ?? -1, 50, accuracy: 0.001)
        var y = RXMetrics(proto: "YSF"); y.frames = 50; y.lostPackets = 0
        XCTAssertEqual(y.lossPercent ?? -1, 0, accuracy: 0.001)
        var a = RXMetrics(proto: "ASL"); a.frames = 500; a.lostPackets = 3
        XCTAssertNil(a.lossPercent, "AllStarLink: el cliente no cuenta pérdidas (N/D)")
        XCTAssertFalse(RXCapabilities.of("YSF").ber); XCTAssertFalse(RXCapabilities.of("P25").reportedRSSI)
        XCTAssertTrue(RXCapabilities.of("DMR").ber); XCTAssertFalse(RXCapabilities.of("M17").jitter, "M17: búfer de reproducción")
        XCTAssertEqual(RXMetrics.text(rssi: nil), "—"); XCTAssertEqual(RXMetrics.text(ber: nil), "—")
        XCTAssertEqual(RXMetrics.berFromFEC(errors: 47, frames: 100, protectedBitsPerFrame: 47) ?? 0, 0.01, accuracy: 1e-9)
        XCTAssertNil(RXMetrics.berFromFEC(errors: 3, frames: 0, protectedBitsPerFrame: 47))
        XCTAssertEqual(RXMetrics.reportedRSSI(byte: 75), -75)
        XCTAssertNil(RXMetrics.reportedRSSI(byte: 0), "0 = no informado")
        XCTAssertNil(RXMetrics.reportedRSSI(byte: 255))
        var e = ActivityEvent(start: Date(), direction: .rx, proto: "DMR", backend: "autónomo", kind: .voice)
        e.frames = 30; e.lostFrames = 10
        XCTAssertEqual(e.lossPercent ?? -1, 50, accuracy: 0.001, "historial: misma fórmula por protocolo")
    }

    func testCallDurationAndDMRMetrics() {
        var c = DMRCall(src: 1, dst: 2, slot: 1, privateCall: false, stream: 3, lcSource: "cabecera", start: Date())
        c.frames = 150; c.concealed = 6; c.lost = 2; c.fecErrors = 70
        XCTAssertEqual(c.duration, 3.12, accuracy: 0.0001)
        let m = c.metrics(rttMs: 0)
        XCTAssertNil(m.rttMs, "RTT 0 = sin medida")
        XCTAssertEqual(m.ber ?? 0, 70.0 / (150 * 47), accuracy: 1e-9)
        XCTAssertNil(m.rssiDBm); XCTAssertNil(m.jitterMs, "sin paquetes de voz medidos")
        XCTAssertEqual(m.lossPercent ?? 0, 100 * 2 / 52.0, accuracy: 0.001)
    }

    func testRecorderStartsANewCommunicationAfterAGap() {
        let r = RXStatsRecorder(segmentGap: 1)
        let pcm = [Int16](repeating: 1000, count: 160)
        r.note(pcm, at: 1_000_000_000); r.note(pcm, at: 1_020_000_000)
        r.note(pcm, at: 3_000_000_000)           // 2 s después: otra comunicación
        XCTAssertEqual(r.snapshot().audioPackets, 1)
        XCTAssertEqual(r.take().audioPackets, 1)
        XCTAssertEqual(r.snapshot().audioPackets, 0)
    }
}

// MARK: ranuras DMR

final class DMRSlotBoardTests: XCTestCase {
    private func call(_ slot: Int, _ stream: UInt32, src: UInt32 = 1_230_001) -> DMRCall {
        DMRCall(src: src, dst: 714, slot: slot, privateCall: false, stream: stream, lcSource: "cabecera", start: Date())
    }

    func testSlotsAreIsolatedAndEndIndependently() {
        var b = DMRSlotBoard()
        b.rxStarted(call(1, 0xA)); b.rxStarted(call(2, 0xB, src: 3_100_001))
        XCTAssertTrue(b.simultaneousRX)
        XCTAssertEqual(b[1].rx?.stream, 0xA); XCTAssertEqual(b[2].rx?.src, 3_100_001)
        b.rxEnded(call(1, 0xA))
        XCTAssertNil(b[1].rx); XCTAssertEqual(b[1].last?.stream, 0xA)
        XCTAssertEqual(b[2].rx?.stream, 0xB, "el fin de TS1 no borra TS2")
        b.rxUpdated(call(2, 0xC))
        XCTAssertEqual(b[2].rx?.stream, 0xB, "un paquete de otro flujo no pisa el flujo en curso")
        b.rxEnded(call(2, 0xC))
        XCTAssertEqual(b[2].rx?.stream, 0xB, "el fin de otro flujo no cierra el que sigue en el aire")
        b.rxEnded(call(2, 0xB))
        XCTAssertTrue(b[2].isIdle)
        XCTAssertEqual(b[2].last?.stream, 0xB)
    }

    func testSingleOperatorTransmissionPolicy() {
        var b = DMRSlotBoard()
        XCTAssertNil(b.txBlocker(slot: 2))
        b.rxStarted(call(1, 1))
        XCTAssertNotNil(b.txBlocker(slot: 2), "ninguna TX mientras alguna ranura recibe (política vigente)")
        b.rxEnded(call(1, 1))
        b.txStarted(slot: 2, tg: 714, privateCall: false)
        XCTAssertEqual(b.activeTXSlot, 2)
        XCTAssertNotNil(b.txBlocker(slot: 1), "una sola transmisión")
        XCTAssertNotNil(b.txBlocker(slot: 2))
        XCTAssertNotNil(b.txBlocker(slot: 3))
        b.txEnded()
        XCTAssertNil(b.txBlocker(slot: 1))
    }
}

/// TS1 y TS2 simultáneos a través de la sesión real (núcleo C, master en memoria).
final class DMRSessionSlotTests: XCTestCase {
    /// Cabecera + `bursts` ráfagas de voz + terminador de una estación remota.
    private func transmission(slot: Int, src: UInt32, dst: UInt32, stream: UInt32, bursts: Int) -> [Data] {
        guard let tx = dmrv_tx_create() else { return [] }
        defer { dmrv_tx_free(tx) }
        var out = [UInt8](repeating: 0, count: Int(DMRD_BYTES))
        var pkts: [Data] = []
        let n = out.withUnsafeMutableBufferPointer { dmrv_tx_start(tx, src, dst, 0, Int32(slot), 1, 123_456_701, stream, $0.baseAddress) }
        if n > 0 { pkts.append(Data(out[0..<n])) }
        var ph = Double(slot)
        for _ in 0..<(bursts * 3) {
            let f: [Int16] = (0..<160).map { _ in ph += 0.07; return Int16(6000 * sin(ph)) }
            let k = f.withUnsafeBufferPointer { p in out.withUnsafeMutableBufferPointer { dmrv_tx_pcm(tx, p.baseAddress, $0.baseAddress) } }
            if k > 0 { pkts.append(Data(out[0..<k])) }
        }
        var end = [UInt8](repeating: 0, count: 2 * Int(DMRD_BYTES))
        let c = end.withUnsafeMutableBufferPointer { dmrv_tx_finish(tx, $0.baseAddress) }
        for i in 0..<Int(c) { pkts.append(Data(end[(i * Int(DMRD_BYTES))..<((i + 1) * Int(DMRD_BYTES))])) }
        return pkts
    }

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

    func testSimultaneousTS1AndTS2StayIndependent() async throws {
        let master = DMRLoopbackMaster(password: "laboratorio-123")
        master.echo = false
        var p = DMRProfile.adn7141(callsign: "HP6ELA", dmrID: 1_234_567, essid: 5); p.host = "127.0.0.1"
        let s = DMRSession(profile: p, makeTransport: { _, _ in master })
        let samples = SampleCounter()
        s.audioSink = { pcm in samples.add(pcm.count) }
        try s.connect(password: "laboratorio-123")
        _ = await collect(s, timeout: 5) { $0.contains { if case .link(.connected) = $0 { return true }; return false } }

        // TS1: 10 ráfagas desde t = 0; TS2: 20 ráfagas desde t = 150 ms (empieza con TS1 en el aire y termina después).
        let ts1 = transmission(slot: 1, src: 1_230_001, dst: 714, stream: 0x1111_0001, bursts: 10)
        let ts2 = transmission(slot: 2, src: 3_100_001, dst: 91, stream: 0x2222_0002, bursts: 20)
        var schedule: [(Int, Data)] = []
        for (i, d) in ts1.enumerated() { schedule.append((20 + i * 60, d)) }
        for (i, d) in ts2.enumerated() { schedule.append((170 + i * 60, d)) }
        master.inject(schedule)

        let ev = await collect(s, timeout: 8) { got in
            got.filter { if case .rxEnd = $0 { return true }; return false }.count >= 2
        }
        var starts: [Int: DMRCall] = [:], ends: [Int: DMRCall] = [:]
        for e in ev {
            if case .rxStart(let c) = e { starts[c.slot] = c }
            if case .rxEnd(let c) = e { ends[c.slot] = c }
        }
        XCTAssertEqual(starts[1]?.src, 1_230_001); XCTAssertEqual(starts[2]?.src, 3_100_001)
        XCTAssertEqual(ends[1]?.stream, 0x1111_0001); XCTAssertEqual(ends[2]?.stream, 0x2222_0002)
        XCTAssertEqual(ends[1]?.frames, 30, "TS1 completo"); XCTAssertEqual(ends[2]?.frames, 60, "TS2 completo")
        XCTAssertEqual(ends[1]?.dst, 714); XCTAssertEqual(ends[2]?.dst, 91)
        XCTAssertTrue(ends[1]?.terminated ?? false); XCTAssertTrue(ends[2]?.terminated ?? false)
        XCTAssertEqual(starts[1]?.audible, true, "la primera ranura en empezar tiene el audio")
        XCTAssertEqual(starts[2]?.audible, false, "TS2 empieza con TS1 sonando: se registra sin audio")
        XCTAssertEqual(ends[2]?.audible, true, "al terminar TS1, TS2 pasa a sonar")
        XCTAssertNotNil(ends[2]?.stats.jitter, "jitter medido en la ranura que no sonaba")
        let delivered = samples.value / 160
        XCTAssertGreaterThan(delivered, 30, "TS1 entero + la parte de TS2 sin TS1")
        XCTAssertLessThan(delivered, 90, "nunca las dos ranuras mezcladas a la vez")
        // Fin del orden: TS1 termina antes que TS2 y sin afectarlo.
        let order = ev.compactMap { e -> Int? in if case .rxEnd(let c) = e { return c.slot }; return nil }
        XCTAssertEqual(order, [1, 2])
        s.disconnect()
    }

    func testNewStreamWithoutTerminatorClosesThePreviousOne() async throws {
        let master = DMRLoopbackMaster(password: "laboratorio-123")
        master.echo = false
        var p = DMRProfile.adn7141(callsign: "HP6ELA", dmrID: 1_234_567, essid: 5); p.host = "127.0.0.1"
        let s = DMRSession(profile: p, makeTransport: { _, _ in master })
        try s.connect(password: "laboratorio-123")
        _ = await collect(s, timeout: 5) { $0.contains { if case .link(.connected) = $0 { return true }; return false } }
        let a = transmission(slot: 2, src: 1_230_001, dst: 714, stream: 0xAAAA_0001, bursts: 4).dropLast()   // sin terminador
        let b = transmission(slot: 2, src: 1_230_002, dst: 714, stream: 0xBBBB_0002, bursts: 4)
        var schedule: [(Int, Data)] = []
        for (i, d) in a.enumerated() { schedule.append((20 + i * 60, d)) }
        for (i, d) in b.enumerated() { schedule.append((20 + (a.count + i) * 60, d)) }
        master.inject(schedule)
        let ev = await collect(s, timeout: 6) { got in got.filter { if case .rxEnd = $0 { return true }; return false }.count >= 2 }
        let ends = ev.compactMap { e -> DMRCall? in if case .rxEnd(let c) = e { return c }; return nil }
        XCTAssertEqual(ends.map(\.stream), [0xAAAA_0001, 0xBBBB_0002], "el flujo interrumpido se cierra al entrar el siguiente")
        XCTAssertFalse(ends.first?.terminated ?? true)
        s.disconnect()
    }
}

// MARK: Last Heard

@MainActor
final class ActivityLogTests: XCTestCase {
    private func tempDB() -> String { FileManager.default.temporaryDirectory.appendingPathComponent("lh-\(UUID().uuidString).sqlite").path }

    private func rx(_ proto: String, _ call: String, slot: String = "", dest: String = "TG 714") -> ActivityEvent {
        var e = ActivityEvent(start: Date(), direction: .rx, proto: proto, backend: "autónomo", callsign: call, destination: dest,
                              timeslot: slot, kind: .voice, status: "en curso")
        e.origin = .network
        return e
    }

    func testOneEntryPerCommunicationLiveUpdatesAndPersistence() async throws {
        let path = tempDB()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let log = ActivityLog(store: try ActivityStore(path: path), flushDelay: 0)
        var changes = 0
        log.onChange = { changes += 1 }
        let id = log.begin(rx("DMR", "HP6ELA", slot: "TS2"))
        XCTAssertTrue(log.event(id)?.onAir ?? false)
        for k in 1...20 {                                    // métricas en vivo: solo memoria
            var m = RXMetrics(proto: "DMR"); m.frames = UInt64(k * 3); m.lostPackets = 0; m.jitterMs = 2.5
            log.update(id) { $0.apply(m) }
        }
        var m = RXMetrics(proto: "DMR"); m.frames = 300; m.lostPackets = 2; m.jitterMs = 3.25; m.levelDBFS = -18.5; m.ber = 0.004; m.rssiDBm = -71
        log.finish(id) { e in e.apply(m); e.status = "fin con terminador" }
        XCTAssertEqual(log.entries.count, 1, "una fila por comunicación, no por trama")
        XCTAssertFalse(log.event(id)?.onAir ?? true)
        XCTAssertGreaterThanOrEqual(changes, 22)
        await log.flushNow()
        let again = try ActivityStore(path: path).recent()
        XCTAssertEqual(again.count, 1)
        let e = try XCTUnwrap(again.first)
        XCTAssertEqual(e.id, id); XCTAssertEqual(e.frames, 300); XCTAssertEqual(e.lostFrames, 2)
        XCTAssertEqual(e.jitterMs ?? 0, 3.25, accuracy: 1e-9); XCTAssertEqual(e.levelDBFS ?? 0, -18.5, accuracy: 1e-9)
        XCTAssertEqual(e.rssiDBm, -71); XCTAssertEqual(e.ber ?? 0, 0.004, accuracy: 1e-12)
        XCTAssertEqual(e.origin, .network); XCTAssertEqual(e.timeslot, "TS2")
        XCTAssertNotNil(e.end)
        // Un historial nuevo continúa los identificadores y carga lo guardado sin duplicar.
        let log2 = ActivityLog(store: try ActivityStore(path: path), flushDelay: 0)
        let id2 = log2.begin(rx("YSF", "HP3ICC", dest: "PA-Chiriqui-Link"))
        XCTAssertGreaterThan(id2, id)
        await log2.loadRecent()
        XCTAssertEqual(log2.entries.map(\.id), [id2, id])
    }

    func testSimultaneousCommunicationsAreMarked() {
        let log = ActivityLog(store: nil)
        let a = log.begin(rx("DMR", "HP6ELA", slot: "TS1"))
        let tech = log.begin(ActivityEvent(start: Date(), end: Date(), direction: .unspecified, proto: "DMR", backend: "autónomo", kind: .link, status: "x"))
        XCTAssertFalse(log.event(tech)?.concurrent ?? true)
        XCTAssertFalse(log.event(a)?.concurrent ?? true, "sola en el aire")
        let b = log.begin(rx("DMR", "K1ABC", slot: "TS2"))
        XCTAssertTrue(log.event(a)?.concurrent ?? false); XCTAssertTrue(log.event(b)?.concurrent ?? false)
        log.finish(a); log.finish(b)
        let c = log.begin(rx("DMR", "HP3ICC", slot: "TS2"))
        XCTAssertFalse(log.event(c)?.concurrent ?? true, "las anteriores ya terminaron")
    }

    func testFiltersAndCacheLimit() {
        let log = ActivityLog(store: nil, cacheLimit: 100)
        for i in 0..<150 {
            let id = log.begin(rx(i % 3 == 0 ? "DMR" : "YSF", i % 2 == 0 ? "HP6ELA" : "K1ABC", slot: i % 3 == 0 ? (i % 2 == 0 ? "TS1" : "TS2") : "",
                                  dest: i % 5 == 0 ? "TG 91" : "TG 714"))
            log.finish(id)
        }
        XCTAssertEqual(log.entries.count, 100, "límite de filas en memoria")
        var f = ActivityFilter()
        f.protocols = ["DMR"]
        XCTAssertTrue(f.apply(log.entries).allSatisfy { $0.proto == "DMR" })
        f.slot = "TS1"
        XCTAssertTrue(f.apply(log.entries).allSatisfy { $0.timeslot == "TS1" })
        var g = ActivityFilter(); g.destination = "91"
        XCTAssertTrue(g.apply(log.entries).allSatisfy { $0.destination.contains("91") })
        var h = ActivityFilter(); h.query = "hp6"
        XCTAssertTrue(h.apply(log.entries).allSatisfy { $0.callsign == "HP6ELA" })
        XCTAssertEqual(h.apply(log.entries, limit: 7).count, 7)
        var t = ActivityFilter(); t.section = .technical
        XCTAssertTrue(t.apply(log.entries).isEmpty)
    }

    func testOldDatabaseIsMigratedWithoutLosingRows() throws {
        let path = tempDB()
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {   // base de 0.7.x: tabla sin las columnas nuevas, con una fila
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
            let sql = """
                CREATE TABLE activity(id INTEGER PRIMARY KEY AUTOINCREMENT, start REAL NOT NULL, end REAL, direction TEXT, proto TEXT, backend TEXT,
                  callsign TEXT, name TEXT, digital_id TEXT, destination TEXT, talkgroup TEXT, timeslot TEXT, module TEXT,
                  kind TEXT, status TEXT, frames INTEGER, lost INTEGER, ber REAL);
                INSERT INTO activity(start,end,direction,proto,backend,callsign,kind,status,frames,lost) VALUES(1000,1010,'RX','YSF','autónomo','HP3ICC','voz','fin',250,1);
                """
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
            sqlite3_close(db)
        }
        let store = try ActivityStore(path: path)
        let rows = store.recent()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.callsign, "HP3ICC"); XCTAssertEqual(rows.first?.origin, .unknown)
        XCTAssertNil(rows.first?.jitterMs); XCTAssertEqual(rows.first?.lossPercent ?? 0, 100 / 51.0, accuracy: 0.001)
        XCTAssertEqual(store.maxID(), 1)
        let csv = ActivityStore.csv(rows)
        XCTAssertTrue(csv.hasPrefix("fecha,hora,rx_tx,protocolo"))
        XCTAssertTrue(csv.contains("origen,via,ocultadas,duplicadas,jitter_ms,nivel_dbfs,rssi_dbm,rtt_ms,simultanea,en_el_aire"))
        XCTAssertFalse(csv.contains("—"), "CSV: métrica no disponible = celda vacía")
    }

    /// Coste de registrar comunicaciones en el hilo principal: antes (INSERT/UPDATE + consulta de 1000 filas) y ahora
    /// (memoria + escritura agrupada en segundo plano), con 5000 filas previas.
    func testBenchmarkMainThreadCostOldVersusNew() async throws {
        let path = tempDB()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try ActivityStore(path: path)
        for i in 0..<5_000 { store.insert(ActivityEvent(start: Date(timeIntervalSinceNow: -Double(10_000 - i)), end: Date(), direction: .rx, proto: "DMR", backend: "autónomo", callsign: "HP\(i)", kind: .voice)) }
        func ms(_ f: () -> Void) -> Double { let t = DispatchTime.now().uptimeNanoseconds; f(); return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 }
        let n = 100
        let old = ms {
            for _ in 0..<n {
                let id = store.insert(rx("DMR", "HP6ELA"))
                _ = store.recent(limit: 1000)
                store.finish(id: id, end: Date(), status: "fin", frames: 30, lost: 0)
                _ = store.recent(limit: 1000)
            }
        }
        let log = ActivityLog(store: store)
        await log.loadRecent()
        var f = ActivityFilter(); f.section = .communications
        let new = ms {
            for _ in 0..<n {
                let id = log.begin(rx("DMR", "HP6ELA"))
                _ = f.apply(log.entries, limit: 1000)
                log.finish(id) { $0.status = "fin"; $0.frames = 30 }
                _ = f.apply(log.entries, limit: 1000)
            }
        }
        await log.flushNow()
        XCTAssertEqual(store.recent(limit: 10_000).count, 5_000 + 2 * n)
        print(String(format: "BENCH-LASTHEARD %d comunicaciones con 5000 filas previas · hilo principal: antes (SQLite síncrono + consulta de 1000 filas) %.1f ms, ahora (memoria; disco en segundo plano) %.1f ms · %.2f ms frente a %.3f ms por comunicación",
                     n, old, new, old / Double(n), new / Double(n)))
    }
}
