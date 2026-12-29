// SPDX-License-Identifier: GPL-3.0-or-later
// Pruebas de la fase B (0.2.0): directorio con reglas de HostGuard, historial SQLite, decisión de PTT y las
// funciones de audio/PTT copiadas de la 0.4.0 (mismas pruebas que allí: TXTests.swift de la 0.4.0).
import XCTest
@testable import DVActivity
@testable import DVAudioEngine
@testable import DVBackend
@testable import DVDirectory

final class DirectoryTests: XCTestCase {
    let sample = """
    # comentario
    M17-HPL\t127.0.0.1\t17000\tlaboratorio
    M17-002  89.240.4.99  17000
    m17-abc host.example.org 17001 descripción con espacios
    basura
    M17-TOOLONG 1.2.3.4 17000
    M17-003 192.227.141.209 0
    M17-002 1.1.1.1 17000
    """

    func testParseKeepsValidEntriesAndCountsInvalid() {
        let (e, bad) = M17DirectoryParser.parse(sample, origin: .cache)
        XCTAssertEqual(e.map(\.name), ["M17-HPL", "M17-002", "M17-ABC"])
        XCTAssertEqual(e[0].info, "laboratorio")
        XCTAssertEqual(e[1].host, "89.240.4.99", "la primera aparición gana")
        XCTAssertEqual(bad, 3)
    }

    func testValidationRejectsHTMLEmptyAndSuddenDrop() {
        XCTAssertThrowsError(try M17DirectoryParser.validate(Data("<html><title>403 Forbidden</title></html>".utf8), previous: 0)) {
            XCTAssertEqual($0 as? DirectoryError, .html)
        }
        XCTAssertThrowsError(try M17DirectoryParser.validate(Data(), previous: 0))
        let many = (0..<100).map { String(format: "M17-%03d 10.0.0.%d 17000", $0, $0 % 250 + 1) }.joined(separator: "\n")
        XCTAssertEqual(try M17DirectoryParser.validate(Data(many.utf8), previous: 0).count, 100)
        let few = (0..<30).map { String(format: "M17-%03d 10.0.0.1 17000", $0) }.joined(separator: "\n")
        XCTAssertThrowsError(try M17DirectoryParser.validate(Data(few.utf8), previous: 100)) {
            XCTAssertEqual($0 as? DirectoryError, .suddenDrop(30, 100))
        }
        let dirty = many + "\n" + (0..<20).map { "basura \($0)" }.joined(separator: "\n")
        XCTAssertThrowsError(try M17DirectoryParser.validate(Data(dirty.utf8), previous: 0))
    }

    func testStoreKeepsLastKnownGoodAndUserEntries() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dirtest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = dir.appendingPathComponent("seed.txt")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try (0..<40).map { String(format: "M17-S%02d 10.1.0.1 17000", $0) }.joined(separator: "\n").write(to: seed, atomically: true, encoding: .utf8)
        let store = M17DirectoryStore(directory: dir.appendingPathComponent("d"), seedURL: seed)
        XCTAssertEqual(store.status.loadedFrom, .seed)
        XCTAssertEqual(store.items.count, 40)
        let good = (0..<60).map { String(format: "M17-%03d 10.0.0.1 17000", $0) }.joined(separator: "\n")
        try store.accept(Data(good.utf8), from: "prueba")
        XCTAssertEqual(store.status.loadedFrom, .cache)
        XCTAssertEqual(store.items.count, 60)
        XCTAssertThrowsError(try store.accept(Data("<!DOCTYPE html>".utf8), from: "prueba"))
        XCTAssertEqual(store.items.count, 60, "una respuesta inválida no sustituye la copia válida")
        XCTAssertNotNil(store.status.lastError)
        try store.saveUser(M17Reflector(name: "M17-LAB", host: "192.168.1.10", port: 17000, origin: .user))
        XCTAssertEqual(store.items.first { $0.name == "M17-LAB" }?.origin, .user)
        XCTAssertThrowsError(try store.saveUser(M17Reflector(name: "XYZ", host: "h", port: 1, origin: .user)))
        try store.removeUser("M17-LAB")
        XCTAssertNil(store.items.first { $0.name == "M17-LAB" })
    }
}

final class ActivityStoreTests: XCTestCase {
    func testInsertFinishQueryPruneAndCSV() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("act-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let s = try ActivityStore(path: path)
        let id = s.insert(ActivityEvent(start: Date(timeIntervalSinceNow: -10), direction: .rx, proto: "M17", backend: "autónomo",
                                        callsign: "HP6XYZ", destination: "M17-HPL C", module: "C", kind: .voice, status: "en curso"))
        XCTAssertGreaterThan(id, 0)
        s.finish(id: id, end: Date(), status: "fin normal", frames: 95, lost: 5)
        s.insert(ActivityEvent(start: Date(), direction: .unspecified, proto: "M17", backend: "autónomo", kind: .link, status: "Enlazado, \"ACKN\""))
        let all = s.recent()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[1].lossPercent ?? -1, 5, accuracy: 0.001)
        XCTAssertNil(all[1].ber, "M17 por IP: BER no calculable")
        XCTAssertEqual(s.recent(query: "XYZ").count, 1)
        XCTAssertEqual(s.recent(kinds: [.link]).count, 1)
        let csv = ActivityStore.csv(all)
        XCTAssertTrue(csv.hasPrefix("fecha,hora,rx_tx,protocolo"))
        XCTAssertTrue(csv.contains("\"Enlazado, \"\"ACKN\"\"\""), "comillas y comas escapadas según RFC 4180")
        s.insert(ActivityEvent(start: Date(timeIntervalSinceNow: -40 * 86_400), direction: .rx, proto: "M17", backend: "autónomo", kind: .voice))
        s.prune(days: 30, maxRows: 1000)
        XCTAssertEqual(s.recent().count, 2)
    }
}

final class TXGateTests: XCTestCase {
    private func input(_ f: (inout TXGateInput) -> Void = { _ in }) -> TXGateInput {
        var i = TXGateInput(armed: true, link: .linked, listenOnly: false, isLabHost: true, labTXEnabled: true,
                            publicTXAuthorized: false, micPermission: true, receiving: false, transmitting: false)
        f(&i); return i
    }
    func testLabAllowedOnlyWhenEnabled() {
        XCTAssertTrue(TXGate.allowed(input()))
        XCTAssertFalse(TXGate.allowed(input { $0.labTXEnabled = false }))
    }
    func testPublicBlockedByDefault() {
        let i = input { $0.isLabHost = false }
        XCTAssertFalse(TXGate.allowed(i))
        XCTAssertTrue(TXGate.blockers(i).contains { $0.contains("públicos") })
        XCTAssertTrue(TXGate.allowed(input { $0.isLabHost = false; $0.publicTXAuthorized = true }))
    }
    func testEveryCondition() {
        XCTAssertFalse(TXGate.allowed(input { $0.link = .connecting }))
        XCTAssertFalse(TXGate.allowed(input { $0.listenOnly = true }))
        XCTAssertFalse(TXGate.allowed(input { $0.micPermission = false }))
        XCTAssertFalse(TXGate.allowed(input { $0.armed = false }))
        XCTAssertFalse(TXGate.allowed(input { $0.receiving = true }))
        XCTAssertFalse(TXGate.allowed(input { $0.transmitting = true }))
    }
}

/// Las mismas pruebas que la 0.4.0 (Tests/DVCoreTests/TXTests.swift) sobre la copia de estos tipos.
final class CopiedTXAudioTests: XCTestCase {
    func testProcessorFramesAndNeverExceedsCeiling() {
        var p = TXAudioProcessor(gainDB: 12, ceilingDBFS: -3)
        let ceil = Int16(32767 * pow(10, -3.0 / 20) + 1)
        var frames: [[Int16]] = []
        var t = 0
        for chunk in [37, 211, 160, 401, 91] {
            let x = (0..<chunk).map { (i: Int) -> Float in Float(0.9 * sin(Double(t + i) * 2 * .pi * 440 / 8000)) }
            t += chunk
            frames += p.process(x)
        }
        XCTAssertEqual(frames.count, 900 / 160)
        XCTAssertTrue(frames.allSatisfy { $0.count == 160 })
        XCTAssertTrue(frames.joined().allSatisfy { abs(Int($0)) <= Int(ceil) })
        XCTAssertGreaterThan(p.limitedPercent, 50)
        var q = TXAudioProcessor(gainDB: -6)
        let f = q.process([Float](repeating: 0.5, count: 160))[0]
        XCTAssertEqual(Double(f[0]) / 32767, 0.5 * pow(10, -6.0 / 20), accuracy: 0.002)
    }
    func testDebouncerIgnoresTapsAndRepeats() {
        var d = PTTDebouncer(minHold: 0.15)
        d.press(at: 10.0)
        XCTAssertFalse(d.poll(at: 10.1))
        XCTAssertFalse(d.release())
        d.press(at: 20.0); d.press(at: 20.05)
        XCTAssertTrue(d.poll(at: 20.16)); XCTAssertFalse(d.poll(at: 20.3))
        XCTAssertTrue(d.release())
    }
    func testTOTAndShortcut() {
        let c = TOTClock(maxSeconds: 180, startedAt: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(c.remaining(at: Date(timeIntervalSince1970: 1030)), 150, accuracy: 0.01)
        XCTAssertTrue(c.isWarning(at: Date(timeIntervalSince1970: 1175)))
        XCTAssertEqual(TOTClock.format(179.2), "3:00")
        let s = PTTShortcut(keyCode: 49, modifiers: (1 << 19) | (1 << 8))
        XCTAssertTrue(s.matches(keyCode: 49, modifiers: (1 << 19) | (1 << 16)))
        XCTAssertEqual(s.display, "⌥Espacio")
    }
    func testPlayerLevelsAndQueueCap() {
        let p = AudioPlayer()
        XCTAssertNotNil(p.enqueue([Int16](repeating: 16384, count: 320)))
        for _ in 0..<20 { p.enqueue([Int16](repeating: 100, count: 320)) }
        XCTAssertLessThanOrEqual(p.queuedMilliseconds, AudioPlayer.maxQueued / 8, "la cola no acumula más de 400 ms")
        p.duck = true
        XCTAssertNil(p.enqueue([Int16](repeating: 1, count: 320)), "durante la TX propia la recepción no suena")
        let (rms, peak) = AudioPlayer.levels([Float](repeating: 0.5, count: 160))
        XCTAssertEqual(rms, 20 * log10(0.5), accuracy: 0.01); XCTAssertEqual(peak, rms, accuracy: 0.01)
    }
}
