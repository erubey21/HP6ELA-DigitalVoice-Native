// SPDX-License-Identifier: GPL-3.0-or-later
// Reflector NXDN en memoria para XCTest: devuelve el sondeo (como NXDNParrot) y, como un Parrot, repite cada
// transmisión tras su terminador (bandera 0x08). No abre sockets. La referencia independiente es el NXDNParrot oficial
// de NXDNClients (Lab/nxdn), no este simulador.
import DVLocalBackend
import Foundation

public final class NXDNLoopbackReflector: DatagramTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var recording: [Data] = []
    public private(set) var polls = 0
    public private(set) var unlinks = 0
    public private(set) var dataReceived = 0
    public private(set) var firstData: Data?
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
        guard b.count >= 5, b.starts(with: Array("NXDN".utf8)) else { return }
        switch b[4] {
        case 0x50 where b.count == 17: lock.withLock { polls += 1 }; reply(data, after: 2)     // 'P': eco del sondeo
        case 0x55: lock.withLock { unlinks += 1 }                                               // 'U'
        case 0x44 where b.count == 43:                                                          // 'D'
            let done: [Data]? = lock.withLock {
                dataReceived += 1
                if firstData == nil { firstData = data }
                recording.append(data)
                if (b[9] & 0x08) == 0x08 { let r = recording; recording = []; return r }
                return nil
            }
            if echo, let rec = done { for (i, p) in rec.enumerated() { reply(p, after: 200 + i * 20) } }
        default: break
        }
    }
}
