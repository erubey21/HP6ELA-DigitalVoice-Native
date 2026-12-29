// SPDX-License-Identifier: GPL-3.0-or-later
// Backend M17 con transporte falso y reloj manual: sin red, deterministas.
import XCTest
import CDVProto
@testable import DVBackend
@testable import DVLocalBackend

final class FakeTransport: DatagramTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [Data] = []
    var sent: [Data] { lock.lock(); defer { lock.unlock() }; return _sent }
    func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {}
    func send(_ data: Data) { lock.lock(); _sent.append(data); lock.unlock() }
    func cancel() {}
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var t: UInt64 = 1000
    var now: UInt64 { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ ms: UInt64) { lock.lock(); t += ms; lock.unlock() }
}

final class EventLog: @unchecked Sendable {
    private let lock = NSLock(); private var e: [DVBackendEvent] = []
    func add(_ x: DVBackendEvent) { lock.lock(); e.append(x); lock.unlock() }
    var all: [DVBackendEvent] { lock.lock(); defer { lock.unlock() }; return e }
}

final class M17BackendTests: XCTestCase {
    private func make(host: String = "127.0.0.1", lab: Bool = true) async throws -> (M17LocalBackend, FakeTransport, Clock, EventLog, Task<Void, Never>) {
        let fake = FakeTransport(), clock = Clock(), log = EventLog()
        let b = M17LocalBackend(txPolicy: M17TXPolicy(allowLabHosts: lab), nowMs: { clock.now }, autoTick: false, makeTransport: { _, _ in fake })
        let task = Task { for await ev in b.events { log.add(ev) } }
        try await b.connect(DVTarget(host: host, port: 17000, reflector: "M17-HPL", module: "C", listenOnly: false), callsign: "HP6ELA")
        await b.inputForTesting(Data("ACKN".utf8))
        return (b, fake, clock, log, task)
    }
    private func settle() async { try? await Task.sleep(nanoseconds: 50_000_000) }

    func testLinkAndKeepalive() async throws {
        let (b, fake, _, log, task) = try await make()
        defer { task.cancel() }
        XCTAssertEqual(fake.sent.first.map { String(decoding: $0.prefix(4), as: UTF8.self) }, "CONN")
        var ping = Data("PING".utf8); ping.append(contentsOf: [0, 0, 0, 0, 0, 1])
        await b.inputForTesting(ping)
        await settle()
        XCTAssertEqual(fake.sent.last.map { String(decoding: $0.prefix(4), as: UTF8.self) }, "PONG")
        XCTAssertTrue(log.all.contains { if case .link(.linked) = $0 { return true }; return false })
    }

    func testPublicTXDeniedByDefault() async throws {
        let (b, _, _, _, task) = try await make(host: "203.0.113.5", lab: true)
        defer { task.cancel() }
        do { try await b.beginTX(); XCTFail("debió denegarse") } catch let e as DVBackendError {
            if case .txNotAuthorized = e {} else { XCTFail("\(e)") }
        }
    }

    func testTXFramesPacedAndTerminated() async throws {
        let (b, fake, clock, log, task) = try await make()
        defer { task.cancel() }
        try await b.beginTX()
        await b.sendPCM([Int16](repeating: 1000, count: 640))       // dos tramas de 40 ms
        let before = fake.sent.count
        await b.tickForTesting()                                      // primera trama inmediata
        await b.tickForTesting()                                      // < 40 ms: no envía
        clock.advance(40); await b.tickForTesting()
        XCTAssertEqual(fake.sent.count - before, 2)
        await b.endTX(); clock.advance(40); await b.tickForTesting()
        let frames = fake.sent.suffix(3).map { [UInt8]($0) }
        XCTAssertTrue(frames.allSatisfy { $0.count == 54 && $0.starts(with: Array("M17 ".utf8)) })
        let lastFN = UInt16(frames[2][34]) << 8 | UInt16(frames[2][35])
        XCTAssertEqual(lastFN & 0x8000, 0x8000)
        await settle()
        XCTAssertTrue(log.all.contains { if case .tx(.ended(.released)) = $0 { return true }; return false })
        XCTAssertFalse(log.all.contains { if case .tx(.acceptedByNetwork) = $0 { return true }; return false })
    }

    func testRXStreamDecodedThroughJitterBuffer() async throws {
        let (b, _, clock, log, task) = try await make()
        defer { task.cancel() }
        var f = m17_stream_frame()
        f.sid = 0x1234; f.lsd.type = 0x0005
        _ = withUnsafeMutableBytes(of: &f.lsd.src) { m17_addr_encode("HP6XYZ", $0.baseAddress!.assumingMemoryBound(to: UInt8.self)) }
        _ = withUnsafeMutableBytes(of: &f.lsd.dst) { m17_addr_encode("@ALL", $0.baseAddress!.assumingMemoryBound(to: UInt8.self)) }
        for fn in 0..<5 {
            f.fn = UInt16(fn) | (fn == 4 ? 0x8000 : 0)
            var buf = [UInt8](repeating: 0, count: 54)
            XCTAssertEqual(m17_build_stream(&buf, 54, &f), 54)
            await b.inputForTesting(Data(buf))
            clock.advance(20); await b.tickForTesting(); clock.advance(20); await b.tickForTesting()
        }
        await settle()
        let ev = log.all
        XCTAssertTrue(ev.contains { if case .rxStart(let i) = $0 { return i.source == "HP6XYZ" && !i.encrypted }; return false })
        let audio = ev.filter { if case .rxAudio = $0 { return true }; return false }.count
        XCTAssertEqual(audio, 5)
        XCTAssertTrue(ev.contains { if case .rxEnd(_, let s) = $0 { return s.endedByFlag && s.frames == 5 && s.lost == 0 }; return false })
    }

    func testLabHostClassification() {
        for h in ["127.0.0.1", "10.1.2.3", "192.168.0.5", "172.16.0.1", "172.31.255.1", "localhost", "::1", "fd12:3456::1"] {
            XCTAssertTrue(M17TXPolicy.isLabHost(h), h)
        }
        for h in ["203.0.113.5", "172.32.0.1", "8.8.8.8", "fdroid.example.com", "fc.example.org", "m17.example", "2001:db8::1"] {
            XCTAssertFalse(M17TXPolicy.isLabHost(h), h)
        }
    }

    func testCProtocolVectorsFromSwift() {
        XCTAssertEqual(m17_crc16(Array("123456789".utf8), 9), 0x772B)
        var a = [UInt8](repeating: 0, count: 6)
        XCTAssertEqual(m17_addr_encode("#PARROT", &a), M17_ADDR_HASH)
    }
}
