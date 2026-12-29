// SPDX-License-Identifier: GPL-3.0-or-later
// Master Homebrew en memoria para la prueba de arranque y XCTest: responde al inicio de sesión (verifica el SHA-256 de
// la contraseña), acepta opciones, contesta PING y, como un Parrot, devuelve cada transmisión recibida tras su
// terminador con otro identificador de flujo. No abre sockets ni toca la red. No sustituye a las pruebas contra el
// servidor ADN oficial (Lab/dmr), que son las que cuentan como referencia independiente.
import CDVDMR
import DVLocalBackend
import Foundation

public final class DMRLoopbackMaster: DatagramTransport, @unchecked Sendable {
    private let password: [UInt8]
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private var salt: [UInt8] = [0x5A, 0x11, 0x7E, 0x03]
    private var recording: [Data] = []
    public private(set) var receivedOptions: String?
    public private(set) var loggedIn = false
    public private(set) var dmrdReceived = 0
    public var echo = true

    public init(password: String) { self.password = Array(password.utf8) }

    public func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        lock.withLock { self.queue = queue; self.deliver = onDatagram }
    }
    public func cancel() { lock.withLock { deliver = nil } }

    private func reply(_ bytes: [UInt8], after ms: Int = 2) {
        let (q, d) = lock.withLock { (queue, deliver) }
        guard let q, let d else { return }
        let data = Data(bytes)
        q.asyncAfter(deadline: .now() + .milliseconds(ms)) { d(data) }
    }
    private static func id(_ b: [UInt8], at i: Int) -> [UInt8] { b.count >= i + 4 ? Array(b[i..<(i + 4)]) : [0, 0, 0, 0] }

    /// 0.8.0: envía al cliente tráfico de red simulado (DMRD de otras estaciones), p. ej. TS1 y TS2 a la vez, para
    /// las pruebas de ranuras. `schedule`: (retardo en ms, datagrama).
    public func inject(_ schedule: [(Int, Data)]) {
        let (q, d) = lock.withLock { (queue, deliver) }
        guard let q, let d else { return }
        for (ms, data) in schedule { q.asyncAfter(deadline: .now() + .milliseconds(ms)) { d(data) } }
    }

    public func send(_ data: Data) {
        let b = [UInt8](data)
        func has(_ p: String) -> Bool { b.count >= p.utf8.count && b.starts(with: Array(p.utf8)) }
        if has("RPTPING") { reply(Array("MSTPONG".utf8) + Self.id(b, at: 7)); return }
        if has("RPTCL") { lock.withLock { loggedIn = false }; return }
        if has("RPTL") { reply(Array("RPTACK".utf8) + salt); return }
        if has("RPTK"), b.count == 40 {
            var want = [UInt8](repeating: 0, count: 32)
            let input = salt + password
            input.withUnsafeBufferPointer { i in want.withUnsafeMutableBufferPointer { dmrhb_sha256(i.baseAddress, i.count, $0.baseAddress) } }
            if Array(b[8..<40]) == want { reply(Array("RPTACK".utf8) + Self.id(b, at: 4)) } else { reply(Array("MSTNAK".utf8) + Self.id(b, at: 4)) }
            return
        }
        if has("RPTC"), b.count == 302 { lock.withLock { loggedIn = true }; reply(Array("RPTACK".utf8) + Self.id(b, at: 4)); return }
        if has("RPTO") {
            let opt = String(decoding: b.dropFirst(8), as: UTF8.self)
            lock.withLock { receivedOptions = opt.hasPrefix("PASS=") ? "PASS=<oculto>" : opt }
            reply(Array("RPTACK".utf8) + Self.id(b, at: 4)); return
        }
        if has("DMRD"), b.count >= 53 {
            let done: [Data]? = lock.withLock {
                dmrdReceived += 1
                recording.append(data)
                let terminator = (b[15] & 0x30) == 0x20 && (b[15] & 0x0F) == 2
                if terminator { let r = recording; recording = []; return r }
                return nil
            }
            if echo, let rec = done {
                let stream: [UInt8] = [0x0E, 0xC0, UInt8.random(in: 0...255), UInt8.random(in: 0...255)]
                for (i, pkt) in rec.enumerated() {
                    var p = [UInt8](pkt); p.replaceSubrange(16..<20, with: stream)
                    reply(p, after: 300 + i * 60)
                }
            }
        }
    }
}
