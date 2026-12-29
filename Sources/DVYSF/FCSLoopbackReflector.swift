// SPDX-License-Identifier: GPL-3.0-or-later
// In-memory FCS server for XCTest (phase G): answers PING with a 10-byte reply (link) and, like a Parrot, sends each
// transmission back after its end bit (byte 120 of the 130-byte DATA = YSFD byte 34). No sockets. The independent
// reference for the FCS framing is YSFGateway's own CFCSNetwork (Lab/fcs/xcheck_fcs), not this simulator.
import DVLocalBackend
import Foundation

public final class FCSLoopbackReflector: DatagramTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var recording: [Data] = []
    public private(set) var pings = 0
    public private(set) var infos = 0
    public private(set) var closes = 0
    public private(set) var dataReceived = 0
    public private(set) var lastPing: Data?
    public private(set) var lastInfo: Data?
    public private(set) var lastData: Data?
    public var answerPings = true
    public var echo = true

    public init() {}

    public func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        lock.withLock { self.queue = queue; self.deliver = onDatagram }
    }
    public func cancel() { lock.withLock { deliver = nil } }

    private func reply(_ data: Data, after ms: Int) {
        let (q, d) = lock.withLock { (queue, deliver) }
        guard let q, let d else { return }
        q.asyncAfter(deadline: .now() + .milliseconds(ms)) { d(data) }
    }

    public func send(_ data: Data) {
        let b = [UInt8](data)
        switch b.count {
        case 25 where b.starts(with: Array("PING".utf8)):
            let ok = lock.withLock { pings += 1; lastPing = data; return answerPings }
            if ok { reply(Data("PONGFCS001".utf8), after: 2) }
        case 100:
            lock.withLock { infos += 1; lastInfo = data }
        case 11 where b.starts(with: Array("CLOSE".utf8)):
            lock.withLock { closes += 1 }
        case 130:
            let done: [Data]? = lock.withLock {
                dataReceived += 1; lastData = data
                recording.append(data)
                if (b[120] & 0x01) == 0x01 { let r = recording; recording = []; return r }
                return nil
            }
            if echo, let rec = done { for (i, p) in rec.enumerated() { reply(p, after: 200 + i * 20) } }
        default: break
        }
    }
}
