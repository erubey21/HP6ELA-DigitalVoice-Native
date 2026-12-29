// SPDX-License-Identifier: GPL-3.0-or-later
// In-memory P25 reflector for XCTest: echoes the poll (like P25Reflector / P25Parrot) and, like a parrot, replays
// each transmission after its 0x80 end record. No sockets. The independent reference is the official P25Parrot of
// P25Clients (Lab/p25), not this simulator.
import DVLocalBackend
import Foundation

public final class P25LoopbackReflector: DatagramTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var recording: [Data] = []
    public private(set) var polls = 0
    public private(set) var unlinks = 0
    public private(set) var dataReceived = 0
    public private(set) var firstData: Data?
    public var echo = true
    public var answerPolls = true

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
        guard let first = b.first else { return }
        switch first {
        case 0xF0 where b.count == 11:
            lock.withLock { polls += 1 }
            if answerPolls { reply(data, after: 2) }
        case 0xF1: lock.withLock { unlinks += 1 }
        case 0x62...0x73, 0x80:
            let done: [Data]? = lock.withLock {
                dataReceived += 1
                if firstData == nil { firstData = data }
                recording.append(data)
                if first == 0x80 { let r = recording; recording = []; return r }
                return nil
            }
            if echo, let rec = done { for (i, p) in rec.enumerated() { reply(p, after: 200 + i * 20) } }
        default: break
        }
    }
}
