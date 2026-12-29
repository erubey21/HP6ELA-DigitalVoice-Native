// SPDX-License-Identifier: GPL-3.0-or-later
// Reflector YSF en memoria para XCTest y la prueba de arranque: contesta YSFP como YSFParrot («PARROT») y, como un
// Parrot, devuelve cada transmisión tras su bit de fin. No abre sockets. La referencia independiente es el YSFParrot
// oficial de YSFClients (Lab/ysf), no este simulador.
import DVLocalBackend
import Foundation

public final class YSFLoopbackReflector: DatagramTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var recording: [Data] = []
    public private(set) var polls = 0
    public private(set) var unlinks = 0
    public private(set) var dataReceived = 0
    public private(set) var lastData: Data?
    /// YSFO options packets received (50 bytes) and the last one, for interoperability tests (phase F).
    public private(set) var optionsReceived = 0
    public private(set) var lastOptions: Data?
    public var answerPolls = true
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
        guard b.count >= 4, b[0] == 0x59, b[1] == 0x53, b[2] == 0x46 else { return }   // "YSF"
        switch b[3] {
        case 0x50:                                                                        // 'P'
            let ok = lock.withLock { polls += 1; return answerPolls }
            if ok { reply(Data("YSFPPARROT    ".utf8), after: 2) }
        case 0x55: lock.withLock { unlinks += 1 }                                         // 'U'
        case 0x4F where b.count == 50: lock.withLock { optionsReceived += 1; lastOptions = data }   // 'O'
        case 0x44 where b.count == 155:                                                   // 'D'
            let done: [Data]? = lock.withLock {
                dataReceived += 1; lastData = data
                recording.append(data)
                if (b[34] & 0x01) == 0x01 { let r = recording; recording = []; return r }
                return nil
            }
            if echo, let rec = done { for (i, p) in rec.enumerated() { reply(p, after: 200 + i * 20) } }
        default: break
        }
    }
}
