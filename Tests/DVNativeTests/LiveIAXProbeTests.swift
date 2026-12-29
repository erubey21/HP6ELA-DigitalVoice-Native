// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in live IAX2 probe (0.7.2 investigation). Skipped unless the operator creates the flag file
//   ~/Downloads/HP6ELA – Development TEMP/iax-sonda-en-vivo.habilitar
// It then calls the public AllStarLink Parrot (node 2002) with NO credentials: the [allstar-public] user/secret published
// in ASL3 and a deliberately invalid ASL002 token ("000…/PROBE"); the portal password and the Keychain are never read.
// It never keys and never sends voice. The raw helpers log every datagram at header level (call numbers, R bit,
// timestamps, sequence numbers, type, subclass, IE ids and lengths); the server's CALLTOKEN only as length and shape,
// printable text IEs sent by the server (causes) in full. The trace goes to the same TEMP folder.
// 0.7.2: the test drives IAXSession itself (the app's code path, Network.framework transport, DNS SRV) twice: with the
// 0.7.1 NEW (no CALLED NUMBER), which the node must now report as a rejection with its cause, and with the 0.7.2 NEW
// ("s"), which the node must get past its CALLED NUMBER check. Captures of the investigation: Lab/results/asl-parrot-2002-20261217.
import CDVIAX
import DVAllStar
import DVBackend
import Foundation
import Network
import XCTest

private final class ProbeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private let t0 = DispatchTime.now().uptimeNanoseconds
    func ms() -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 }
    func add(_ s: String) { let t = ms(); lock.withLock { lines.append(String(format: "%9.1f ms  ", t) + s) } }
    var text: String { lock.withLock { lines.joined(separator: "\n") } }
}

/// Header-level description of one IAX2 datagram, without IE values.
private func describe(_ d: [UInt8], fromServer: Bool = false) -> String {
    var f = iax2_frame()
    let rc = d.withUnsafeBufferPointer { iax2_parse($0.baseAddress, $0.count, &f) }
    guard rc == 0 else { return "no analizable (\(d.count) B, primeros bytes \(d.prefix(4).map { String(format: "%02x", $0) }.joined()))" }
    if f.full == 0 { return "mini scall=\(f.scall) ts=\(f.ts) \(f.len) B" }
    var s = "full scall=\(f.scall) dcall=\(f.dcall) R=\(f.retransmitted) ts=\(f.ts) o=\(f.oseq) i=\(f.iseq) type=\(f.type) sub=\(f.subclass == IAX2_SUBCLASS_NONE ? "-1" : String(f.subclass)) \(d.count) B"
    if f.type == UInt8(IAX2_FT_IAX), f.len > 0, let p = f.data {
        var ies: [String] = []
        var i = 0
        let b = Array(UnsafeBufferPointer(start: p, count: f.len))
        while i + 2 <= b.count {
            let id = Int(b[i]), len = Int(b[i + 1])
            guard i + 2 + len <= b.count else { ies.append("IE\(id):desborda"); break }
            let v = b[(i + 2)..<(i + 2 + len)]
            let printable = !v.isEmpty && v.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
            if id == Int(IAX2_IE_CALLTOKEN) {
                // Server token: only its length and shape (Asterisk uses "epoch?sha1", 51 characters).
                ies.append("CALLTOKEN:\(len)" + (len > 0 ? (v.contains(UInt8(ascii: "?")) ? "(epoch?hash)" : "(sin '?')") : ""))
            } else if id == Int(IAX2_IE_CHALLENGE) {
                ies.append("CHALLENGE:\(len)")
            } else if id == Int(IAX2_IE_AUTHMETHODS), len == 2 {
                ies.append("AUTHMETHODS=\(Int(b[i + 2]) << 8 | Int(b[i + 3]))")
            } else if id == Int(IAX2_IE_CAUSE) {
                ies.append("CAUSE=\"\(String(decoding: b[(i + 2)..<(i + 2 + len)], as: UTF8.self))\"")   // server text, not secret
            } else if fromServer && printable {
                ies.append("IE\(id)=\"\(String(decoding: v, as: UTF8.self))\"")      // server-sent text only
            } else {
                ies.append("IE\(id):\(len)")
            }
            i += 2 + len
        }
        s += " [" + ies.joined(separator: " ") + "]"
    }
    return s
}

private protocol ProbeTransport: AnyObject {
    func start(queue: DispatchQueue, log: ProbeLog, onDatagram: @escaping ([UInt8]) -> Void)
    func send(_ d: [UInt8])
    func stop()
}

private final class NWProbeTransport: ProbeTransport, @unchecked Sendable {   // used only on its own queue
    let host: String, port: UInt16, voiceClass: Bool
    var conn: NWConnection?
    weak var log: ProbeLog?
    init(host: String, port: UInt16, voiceClass: Bool) { self.host = host; self.port = port; self.voiceClass = voiceClass }
    func start(queue: DispatchQueue, log: ProbeLog, onDatagram: @escaping ([UInt8]) -> Void) {
        self.log = log
        guard let p = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.udp
        if voiceClass { params.serviceClass = .interactiveVoice }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: params)
        conn = c
        c.stateUpdateHandler = { [weak c] st in
            let local = c?.currentPath?.localEndpoint.map { "\($0)" } ?? "?"
            let remote = c?.currentPath?.remoteEndpoint.map { "\($0)" } ?? "?"
            log.add("NW estado \(st) local=\(local) remoto=\(remote)")
        }
        func rx() {
            c.receiveMessage { data, _, _, error in
                if let data, !data.isEmpty { onDatagram([UInt8](data)) }
                if let error { log.add("NW error de recepción: \(error)"); return }
                rx()
            }
        }
        c.start(queue: queue)
        rx()
    }
    func send(_ d: [UInt8]) {
        conn?.send(content: Data(d), completion: .contentProcessed { [weak self] err in
            if let err { self?.log?.add("NW error de envío: \(err)") }
        })
    }
    func stop() { conn?.cancel(); conn = nil }
}

private final class BSDProbeTransport: ProbeTransport, @unchecked Sendable {  // used only on its own queue
    let host: String, port: UInt16
    var fd: Int32 = -1
    var source: DispatchSourceRead?
    init(host: String, port: UInt16) { self.host = host; self.port = port }
    func start(queue: DispatchQueue, log: ProbeLog, onDatagram: @escaping ([UInt8]) -> Void) {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_DGRAM, ai_protocol: IPPROTO_UDP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res, let sa = ai.pointee.ai_addr else {
            log.add("BSD: no se pudo resolver \(host)"); return
        }
        defer { freeaddrinfo(res) }
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0, connect(fd, sa, ai.pointee.ai_addrlen) == 0 else { log.add("BSD: socket/connect falló errno \(errno)"); return }
        var local = sockaddr_in(), remote = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &remote) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &len) } }
        func addr(_ a: sockaddr_in) -> String {
            var x = a.sin_addr
            var buf = [CChar](repeating: 0, count: 32)
            inet_ntop(AF_INET, &x, &buf, socklen_t(buf.count))
            return String(cString: buf) + ":\(UInt16(bigEndian: a.sin_port))"
        }
        log.add("BSD local=\(addr(local)) remoto=\(addr(remote))")
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let fdc = fd
        s.setEventHandler {
            var buf = [UInt8](repeating: 0, count: 2048)
            let n = recv(fdc, &buf, buf.count, 0)
            if n > 0 { onDatagram(Array(buf[0..<n])) }
        }
        s.resume()
        source = s
    }
    func send(_ d: [UInt8]) {
        guard fd >= 0 else { return }
        let fdc = fd
        _ = d.withUnsafeBufferPointer { Darwin.send(fdc, $0.baseAddress, $0.count, 0) }
    }
    func stop() { source?.cancel(); source = nil; if fd >= 0 { close(fd) }; fd = -1 }
}

private final class ProbeRun: @unchecked Sendable {
    let log: ProbeLog
    let transport: ProbeTransport
    let queue = DispatchQueue(label: "net.hp6ela.iax.probe")
    var call: OpaquePointer?
    var states: [String] = []
    var ended = false
    var endedAt: DispatchTime?
    let t0 = DispatchTime.now().uptimeNanoseconds
    let calledNumber: String
    init(log: ProbeLog, transport: ProbeTransport, calledNumber: String = "") { self.log = log; self.transport = transport; self.calledNumber = calledNumber }
    func now() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000 }

    func run(seconds: Double) async -> (String, iaxc_stats) {
        await withCheckedContinuation { (cont: CheckedContinuation<(String, iaxc_stats), Never>) in
            queue.async { self.begin(seconds: seconds, cont) }
        }
    }

    private static func setC<T>(_ field: inout T, _ s: String) {
        withUnsafeMutableBytes(of: &field) { buf in
            for i in 0..<buf.count { buf[i] = 0 }
            for (i, b) in s.utf8.prefix(buf.count - 1).enumerated() { buf[i] = b }
        }
    }

    private func begin(seconds: Double, _ cont: CheckedContinuation<(String, iaxc_stats), Never>) {
        var cfg = iaxc_config()
        iaxc_config_init(&cfg)
        Self.setC(&cfg.username, AllStarProfile.publicUser)
        Self.setC(&cfg.secret, AllStarProfile.publicSecret)
        Self.setC(&cfg.calling_number, "2002")
        Self.setC(&cfg.called_number, calledNumber)
        Self.setC(&cfg.calling_name, String(repeating: "0", count: 64) + "/PROBE")
        cfg.local_call = UInt16.random(in: 1...0x7FFF)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        call = iaxc_create(&cfg, { ctx, d, n in
            guard let ctx, let d else { return -1 }
            let me = Unmanaged<ProbeRun>.fromOpaque(ctx).takeUnretainedValue()
            let b = Array(UnsafeBufferPointer(start: d, count: n))
            me.log.add("→ " + describe(b))
            me.transport.send(b)
            return 0
        }, { ctx, e in
            guard let ctx, let e else { return }
            let me = Unmanaged<ProbeRun>.fromOpaque(ctx).takeUnretainedValue()
            if e.pointee.kind.rawValue == IAXC_EV_STATE.rawValue {
                let st = String(cString: iaxc_state_name(e.pointee.state)), rs = String(cString: iaxc_reason_name(e.pointee.reason))
                me.states.append(st)
                me.log.add("estado \(st)" + (e.pointee.state.rawValue == IAXC_ENDED.rawValue ? " motivo \(rs)" : ""))
                if e.pointee.state.rawValue == IAXC_ENDED.rawValue { me.ended = true }
                if e.pointee.state.rawValue == IAXC_UP.rawValue {           // never key: hang up after 2 s if the node does not
                    me.queue.asyncAfter(deadline: .now() + 2) { if let c = me.call, !me.ended { iaxc_hangup(c, me.now()) } }
                }
            } else if e.pointee.kind.rawValue == IAXC_EV_TEXT.rawValue {
                me.log.add("texto del nodo (\(e.pointee.text_len) B)")
            }
        }, ctx)
        guard let c = call else { cont.resume(returning: ("sin núcleo", iaxc_stats())); return }
        transport.start(queue: queue, log: log) { [weak self] b in
            guard let self, let c = self.call else { return }
            self.log.add("← " + describe(b, fromServer: true))
            b.withUnsafeBufferPointer { iaxc_handle(c, $0.baseAddress, $0.count, self.now()) }
        }
        iaxc_start(c, now())
        let deadline = DispatchTime.now() + seconds
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self, let c = self.call else { return }
            iaxc_tick(c, self.now())
            if self.ended && self.endedAt == nil { self.endedAt = DispatchTime.now() }
            let graceOver = self.endedAt.map { DispatchTime.now() >= $0 + 1.5 } ?? false
            if DispatchTime.now() >= deadline || graceOver {
                timer.cancel()
                var st = iaxc_stats()
                iaxc_get_stats(c, &st)
                self.transport.stop()
                iaxc_free(c)
                self.call = nil
                cont.resume(returning: (self.states.joined(separator: ">"), st))
            }
        }
        timer.resume()
    }
}

/// Raw NEW exchanges that the core cannot produce (no CALLTOKEN IE, other caller names), to locate where the node
/// validates. Header-level log as above; the reply is printed, never acknowledged beyond what the node needs.
private final class RawExchange: @unchecked Sendable {
    let log: ProbeLog, host: String, port: UInt16
    init(log: ProbeLog, host: String, port: UInt16) { self.log = log; self.host = host; self.port = port }

    private static func ies(callingName: String, called: String?, token: [UInt8]?) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: 512)
        var len = 0
        buf.withUnsafeMutableBufferPointer { b in
            var w = iax2_ie_writer()
            iax2_ie_init(&w, b.baseAddress, b.count)
            iax2_ie_u16(&w, UInt8(IAX2_IE_VERSION), 2)
            if let c = called { iax2_ie_str(&w, UInt8(IAX2_IE_CALLED_NUMBER), c) }
            iax2_ie_str(&w, UInt8(IAX2_IE_CALLING_NUMBER), "2002")
            iax2_ie_str(&w, UInt8(IAX2_IE_CALLING_NAME), callingName)
            iax2_ie_str(&w, UInt8(IAX2_IE_USERNAME), AllStarProfile.publicUser)
            iax2_ie_u32(&w, UInt8(IAX2_IE_FORMAT), IAX2_FORMAT_ULAW)
            iax2_ie_u32(&w, UInt8(IAX2_IE_CAPABILITY), IAX2_FORMAT_ULAW)
            if let t = token { t.withUnsafeBufferPointer { iax2_ie_raw(&w, UInt8(IAX2_IE_CALLTOKEN), $0.baseAddress, t.count) } }
            len = w.len
        }
        return Array(buf[0..<len])
    }

    /// Sends NEW (with `token` IE: nil = no IE, [] = empty), waits 2.5 s, logs replies. If `followToken` and a
    /// CALLTOKEN arrives, sends NEW again with it (same call number, sequence numbers reset) and waits 2.5 s.
    func run(name: String, callingName: String, called: String? = nil, token: [UInt8]?, followToken: Bool,
             waitAfterToken: Int = 2500, voiceClass: Bool = true) async {
        log.add("==== \(name)")
        let q = DispatchQueue(label: "net.hp6ela.iax.raw")
        let t = NWProbeTransport(host: host, port: port, voiceClass: voiceClass)
        let scall = UInt16.random(in: 1...0x7FFF)
        let t0 = DispatchTime.now().uptimeNanoseconds
        func ts() -> UInt32 { UInt32((DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000) + 1 }
        func newFrame(_ tok: [UInt8]?) -> [UInt8] {
            let p = Self.ies(callingName: callingName, called: called, token: tok)
            var out = [UInt8](repeating: 0, count: 1500)
            let n = p.withUnsafeBufferPointer { pp in out.withUnsafeMutableBufferPointer {
                iax2_build_full($0.baseAddress, $0.count, scall, 0, 0, ts(), 0, 0, UInt8(IAX2_FT_IAX), UInt32(IAX2_NEW), pp.baseAddress, pp.count) } }
            return Array(out[0..<n])
        }
        let got = Captured2()
        t.start(queue: q, log: log) { [log = self.log] b in
            log.add("← " + describe(b, fromServer: true))
            var f = iax2_frame()
            if b.withUnsafeBufferPointer({ iax2_parse($0.baseAddress, $0.count, &f) }) == 0, f.full != 0,
               f.type == UInt8(IAX2_FT_IAX), f.subclass == UInt32(IAX2_CALLTOKEN), f.len > 0, let p = f.data {
                var ie = iax2_ies()
                if iax2_parse_ies(p, f.len, &ie) == 0, ie.has_calltoken != 0 {
                    let tok = withUnsafeBytes(of: ie.calltoken) { Array($0.prefix(ie.calltoken_len)) }
                    got.set(tok)
                }
            }
        }
        q.async { let f = newFrame(token); self.log.add("→ " + describe(f)); t.send(f) }
        try? await Task.sleep(for: .milliseconds(2500))
        if followToken, let tok = got.value {
            q.async { let f = newFrame(tok); self.log.add("→ " + describe(f)); t.send(f) }
            try? await Task.sleep(for: .milliseconds(waitAfterToken))
        }
        q.sync { t.stop() }
    }
}

private final class Captured2: @unchecked Sendable {
    private let lock = NSLock(); private var v: [UInt8]?
    func set(_ x: [UInt8]) { lock.withLock { if v == nil { v = x } } }
    var value: [UInt8]? { lock.withLock { v } }
}

final class LiveIAXProbeTests: XCTestCase {
    private var tempDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/HP6ELA – Development TEMP")
    }

    func testLiveParrot2002Negotiation() async throws {
        let flag = tempDir.appendingPathComponent("iax-sonda-en-vivo.habilitar")
        guard FileManager.default.fileExists(atPath: flag.path) else {
            throw XCTSkip("sonda en vivo desactivada (sin \(flag.lastPathComponent))")
        }
        let log = ProbeLog()
        var summary: [String] = []
        let dummy = String(repeating: "0", count: 64)                  // not a token: ASL002 never issued it
        for (name, ext) in [("0.7.1 (sin número llamado)", ""), ("0.7.2 (número llamado s)", AllStarProfile.defaultAppAuthExtension)] {
            log.add("==== IAXSession \(name)")
            let p = AllStarProfile(callsign: "PROBE", node: "2002", host: "2002.nodes.allstarlink.org", appAuthExtension: ext)
            let s = IAXSession(profile: p, tokenProvider: { dummy })
            let started = Date()
            try s.connect()
            var failure = "—"
            let deadline = Date().addingTimeInterval(25)
            for await e in s.events {
                if case .failure(let m) = e { failure = m; break }
                if case .link(.linked) = e { failure = "enlazado (no esperado con un token ficticio)"; break }
                if Date() > deadline { break }
            }
            let secs = String(format: "%.1f s", Date().timeIntervalSince(started))
            let lines = s.diagnosticLines()
            s.disconnect()
            let line = "\(name): \(failure) · etapa \(s.lastFailureStage?.rawValue ?? "—") · \(secs)"
            log.add("RESUMEN " + line)
            for l in lines { log.add("  " + l) }
            XCTAssertFalse(lines.joined().contains(dummy), "the token never reaches diagnostics")
            summary.append(line)
            try await Task.sleep(for: .seconds(2))
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let out = tempDir.appendingPathComponent("iax-sonda-\(stamp).txt")
        try (summary.joined(separator: "\n") + "\n\n" + log.text + "\n").write(to: out, atomically: true, encoding: .utf8)
        print(summary.joined(separator: "\n"))
    }
}
