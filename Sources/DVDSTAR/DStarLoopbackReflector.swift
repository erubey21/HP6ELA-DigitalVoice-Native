// SPDX-License-Identifier: GPL-3.0-or-later
// In-memory D-STAR reflector for XCTest (DExtra, DPlus or DCS): accepts the link (ACK, or the DPlus echo and OKRW),
// answers keepalives and, like a parrot, replays each transmission after its end packet. No sockets. The independent
// references are xlxd and MMDVMHost (Lab/dstar), not this simulator.
import CDVDSTAR
import DVLocalBackend
import Foundation

public final class DStarLoopbackReflector: DatagramTransport, @unchecked Sendable {
    public let proto: DStarProtocol
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var recording: [Data] = []
    public private(set) var links = 0
    public private(set) var logins = 0
    public private(set) var unlinks = 0
    public private(set) var keepalives = 0
    public private(set) var dataReceived = 0
    public private(set) var headers = 0
    public var accept = true
    public var echo = true

    public init(proto: DStarProtocol) { self.proto = proto }

    public func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        lock.withLock { self.queue = queue; self.deliver = onDatagram }
    }
    public func cancel() { lock.withLock { deliver = nil } }

    /// Sends a datagram to the client as if it came from the reflector.
    public func inject(_ data: Data, after ms: Int = 1) { reply(data, after: ms) }

    private func reply(_ data: Data, after ms: Int) {
        let (q, d) = lock.withLock { (queue, deliver) }
        guard let q, let d else { return }
        q.asyncAfter(deadline: .now() + .milliseconds(ms)) { d(data) }
    }

    public func send(_ data: Data) {
        let b = [UInt8](data)
        switch proto {
        case .dextra, .dcs:
            if (b.count == 11 || b.count == 519) && b[9] != 0x20 {
                lock.withLock { links += 1 }
                var r = Array(b[0..<10]); r += accept ? Array("ACK".utf8) : Array("NAK".utf8); r.append(0)
                reply(Data(r), after: 3)
                return
            }
            if (b.count == 11 && b[9] == 0x20) || (proto == .dcs && b.count == 19) { lock.withLock { unlinks += 1 }; return }
            if (proto == .dextra && b.count == 9) || (proto == .dcs && b.count == 17) {
                lock.withLock { keepalives += 1 }
                reply(Data((proto == .dextra ? "XRF999  " : "DCS999 C").utf8) + Data(proto == .dextra ? [0] : Array(repeating: 0x20, count: 9)), after: 2)
                return
            }
        case .dplus:
            if b == [0x05, 0x00, 0x18, 0x00, 0x01] { lock.withLock { links += 1 }; reply(data, after: 2); return }
            if b == [0x05, 0x00, 0x18, 0x00, 0x00] { lock.withLock { unlinks += 1 }; return }
            if b.count == 28 && b[0] == 0x1C {
                lock.withLock { logins += 1 }
                reply(Data([0x08, 0xC0, 0x04, 0x00] + Array((accept ? "OKRW" : "BUSY").utf8)), after: 3)
                return
            }
            if b == [0x03, 0x60, 0x00] { lock.withLock { keepalives += 1 }; reply(data, after: 2); return }
        }
        var p = dsn_packet()
        let t = b.withUnsafeBufferPointer { dsn_parse(proto.c, $0.baseAddress, b.count, &p) }
        guard t.rawValue == DSN_HEADER.rawValue || t.rawValue == DSN_VOICE.rawValue else { return }
        let done: [Data]? = lock.withLock {
            dataReceived += 1
            if t.rawValue == DSN_HEADER.rawValue { headers += 1 }
            recording.append(data)
            if p.last != 0 { let r = recording; recording = []; return r }
            return nil
        }
        if echo, let rec = done { for (i, d) in rec.enumerated() { reply(d, after: 200 + i * 20) } }
    }
}
