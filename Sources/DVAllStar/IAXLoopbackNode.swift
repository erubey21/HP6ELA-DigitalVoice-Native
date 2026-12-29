// SPDX-License-Identifier: GPL-3.0-or-later
// In-memory AllStarLink node for XCTest (phase G): answers like chan_iax2 + an [allstar-public]/[iaxrpt] dialplan
// (NEW → AUTHREQ MD5 → AUTHREP check → ACCEPT µ-law → ANSWER → TEXT "!NEWKEY!") and, like a parrot, plays each
// transmission back between RADIO_KEY and RADIO_UNKEY after the client unkeys. No sockets. The independent reference
// is a stock Asterisk in Lab/iax, not this simulator.
// `.parrot2002` (0.7.2) replays what the real AllStarLink Parrot did in the packet capture of 17 December 2026: a
// mandatory CALLTOKEN (32 characters, no '?'), an apathetic REJECT (source and destination call 0, cause text in IE 49)
// for a NEW without CALLED NUMBER or with a wrong token, and an explicit ACK followed by silence when the call is not
// accepted (seen with a dummy ASL002 token). What the real node sends after accepting a valid token was not observed;
// this mode then answers like chan_iax2 without AUTHREQ (ACCEPT → ANSWER → "!NEWKEY!") — an assumption, marked as such.
import CDVIAX
import DVLocalBackend
import Foundation

// The IAX2 constants are anonymous C enums (imported as Int): typed copies for this file.
private let FT_IAX = UInt8(IAX2_FT_IAX), FT_CONTROL = UInt8(IAX2_FT_CONTROL), FT_VOICE = UInt8(IAX2_FT_VOICE), FT_TEXT = UInt8(IAX2_FT_TEXT)
private let S_NEW = UInt32(IAX2_NEW), S_ACK = UInt32(IAX2_ACK), S_INVAL = UInt32(IAX2_INVAL), S_VNAK = UInt32(IAX2_VNAK)
private let S_AUTHREQ = UInt32(IAX2_AUTHREQ), S_AUTHREP = UInt32(IAX2_AUTHREP), S_ACCEPT = UInt32(IAX2_ACCEPT), S_REJECT = UInt32(IAX2_REJECT)
private let S_PING = UInt32(IAX2_PING), S_PONG = UInt32(IAX2_PONG), S_LAGRQ = UInt32(IAX2_LAGRQ), S_LAGRP = UInt32(IAX2_LAGRP)
private let S_HANGUP = UInt32(IAX2_HANGUP)
private let C_ANSWER = UInt32(IAX2_CTL_ANSWER), C_KEY = UInt32(IAX2_CTL_RADIO_KEY), C_UNKEY = UInt32(IAX2_CTL_RADIO_UNKEY)

public final class IAXLoopbackNode: DatagramTransport, @unchecked Sendable {
    public struct Caller: Equatable, Sendable { public var user = "", called = "", number = "", name = "" }
    public enum Behavior: Sendable { case chanIAX2, parrot2002 }

    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var deliver: (@Sendable (Data) -> Void)?
    private let secret: String
    private let accept: @Sendable (Caller) -> Bool
    private let challenge = "214748364"
    private let nodeCall: UInt16 = 911
    private var clientCall: UInt16 = 0
    private var oseq: UInt8 = 0, iseq: UInt8 = 0
    private var ts: UInt32 = 0
    private var keyed = false
    private var recording: [[UInt8]] = []
    private var delay = 0

    public private(set) var caller = Caller()
    public private(set) var news = 0, keysOn = 0, keysOff = 0, voiceIn = 0, hangups = 0, rejects = 0
    /// `.parrot2002` counters: CALLTOKEN challenges sent, NEWs acknowledged and then left unanswered.
    public private(set) var calltokensSent = 0, silentDrops = 0
    public private(set) var lastRejectCause = ""
    public var echo = true
    private let behavior: Behavior
    private let parrotToken = Array("a1b2c3d4e5f60718293a4b5c6d7e8f90".utf8)

    /// `secret`: the IAX secret this node expects; `accept`: the dialplan decision (token check, extension).
    public init(secret: String = "allstar", behavior: Behavior = .chanIAX2, accept: @escaping @Sendable (Caller) -> Bool = { _ in true }) {
        self.secret = secret
        self.behavior = behavior
        self.accept = accept
    }

    /// Delivers a frame that names no call of the client's (source `scall`, 0 for the Parrot's REJECT). Lock held.
    private func apathetic(_ sub: UInt32, scall: UInt16, dcall: UInt16, ts: UInt32, iseq: UInt8, _ payload: [UInt8]) {
        var out = [UInt8](repeating: 0, count: 400)
        let n = payload.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                iax2_build_full(o.baseAddress, o.count, max(scall, 1), dcall, 0, ts, 0, iseq, FT_IAX, sub, p.baseAddress, p.count)
            }
        }
        guard n > 0, let q = queue, let d = deliver else { return }
        if scall == 0 { out[0] = 0x80; out[1] = 0 }                     // the builder never makes source call 0 itself
        let data = Data(out[0..<n])
        q.asyncAfter(deadline: .now() + .milliseconds(1)) { d(data) }
    }

    /// The Parrot's handling of NEW. Lock held.
    private func parrotNEW(_ f: iax2_frame, _ payload: [UInt8]) {
        var ie = iax2_ies()
        _ = payload.withUnsafeBufferPointer { iax2_parse_ies($0.baseAddress, $0.count, &ie) }
        let token = withUnsafeBytes(of: ie.calltoken) { Array($0.prefix(ie.calltoken_len)) }
        if ie.calltoken_len == 0 {
            calltokensSent += 1
            let body = Self.ies { w in parrotToken.withUnsafeBufferPointer { iax2_ie_raw(&w, UInt8(IAX2_IE_CALLTOKEN), $0.baseAddress, $0.count) } }
            apathetic(UInt32(IAX2_CALLTOKEN), scall: 1, dcall: f.scall, ts: 1, iseq: f.oseq &+ 1, body)
            return
        }
        let c = Caller(user: dvString(ie.username), called: dvString(ie.called_number), number: dvString(ie.calling_number),
                       name: dvString(ie.calling_name))
        let cause: String? = token != parrotToken ? "Unknown" : c.called.isEmpty ? "Called number missing" : nil
        if let cause {
            rejects += 1
            lastRejectCause = cause
            let body = Self.ies { w in iax2_ie_str(&w, UInt8(IAX2_IE_RR_DROPPED), cause) }
            apathetic(S_REJECT, scall: 0, dcall: 0, ts: 0, iseq: 0, body)
            return
        }
        news += 1
        caller = c
        clientCall = f.scall
        oseq = 0; iseq = 1; ts = 0
        frame(FT_IAX, S_ACK, ts: 0, after: 1)
        guard accept(c) else { silentDrops += 1; clientCall = 0; return }    // the call is forgotten: later frames ignored
        let fmt = Self.ies { w in iax2_ie_u32(&w, UInt8(IAX2_IE_FORMAT), IAX2_FORMAT_ULAW) }
        frame(FT_IAX, S_ACCEPT, fmt, after: 2)
        frame(FT_CONTROL, C_ANSWER, after: 5)
        frame(FT_TEXT, 0, Array("!NEWKEY!".utf8) + [0], after: 8)
    }

    public func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        lock.withLock { self.queue = queue; self.deliver = onDatagram }
    }
    public func cancel() { lock.withLock { deliver = nil } }

    private static func unsequenced(_ type: UInt8, _ sub: UInt32) -> Bool {
        type == FT_IAX && (sub == S_ACK || sub == S_INVAL || sub == S_VNAK)
    }

    /// Builds a full frame now (sequence numbers in order) and delivers it `after` ms later. Called with the lock held.
    private func frame(_ type: UInt8, _ sub: UInt32, _ payload: [UInt8] = [], ts fixed: UInt32? = nil, after ms: Int) {
        var out = [UInt8](repeating: 0, count: 1600)
        ts += 3
        let t = fixed ?? ts
        let n = payload.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                iax2_build_full(o.baseAddress, o.count, nodeCall, clientCall, 0, t, oseq, iseq, type, sub, p.baseAddress, p.count)
            }
        }
        if !Self.unsequenced(type, sub) { oseq &+= 1 }
        guard n > 0, let q = queue, let d = deliver else { return }
        let data = Data(out[0..<n])
        delay = max(delay, ms)
        q.asyncAfter(deadline: .now() + .milliseconds(delay)) { d(data) }
        delay += 1                                                    // keep delivery order
    }
    private func mini(_ payload: [UInt8], ts t: UInt32, after ms: Int) {
        var out = [UInt8](repeating: 0, count: 400)
        let n = payload.withUnsafeBufferPointer { p in out.withUnsafeMutableBufferPointer { iax2_build_mini($0.baseAddress, $0.count, nodeCall, t, p.baseAddress, p.count) } }
        guard n > 0, let q = queue, let d = deliver else { return }
        let data = Data(out[0..<n])
        delay = max(delay, ms)
        q.asyncAfter(deadline: .now() + .milliseconds(delay)) { d(data) }
        delay += 1
    }

    private static func ies(_ build: (inout iax2_ie_writer) -> Void) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: 512)
        var len = 0
        buf.withUnsafeMutableBufferPointer { b in
            var w = iax2_ie_writer()
            iax2_ie_init(&w, b.baseAddress, b.count)
            build(&w)
            len = w.len
        }
        return Array(buf[0..<len])
    }

    public func send(_ data: Data) {
        let bytes = [UInt8](data)
        lock.withLock {
            delay = 0
            var f = iax2_frame()
            guard bytes.withUnsafeBufferPointer({ iax2_parse($0.baseAddress, $0.count, &f) }) == 0 else { return }
            let payload = f.len > 0 && f.data != nil ? Array(UnsafeBufferPointer(start: f.data, count: f.len)) : []
            if f.full == 0 {
                guard f.scall == clientCall else { return }
                voiceIn += 1
                if keyed { recording.append(payload) }
                return
            }
            if f.type == FT_IAX && f.subclass == S_NEW && behavior == .parrot2002 {
                parrotNEW(f, payload)
                return
            }
            if f.type == FT_IAX && f.subclass == S_NEW {
                news += 1
                clientCall = f.scall
                oseq = 0; iseq = 1; ts = 0
                var ie = iax2_ies()
                _ = payload.withUnsafeBufferPointer { iax2_parse_ies($0.baseAddress, $0.count, &ie) }
                caller = Caller(user: dvString(ie.username), called: dvString(ie.called_number), number: dvString(ie.calling_number),
                                name: dvString(ie.calling_name))
                let user = caller.user
                let body = Self.ies { w in
                    iax2_ie_u16(&w, UInt8(IAX2_IE_AUTHMETHODS), UInt16(IAX2_AUTH_MD5))
                    iax2_ie_str(&w, UInt8(IAX2_IE_CHALLENGE), challenge)
                    iax2_ie_str(&w, UInt8(IAX2_IE_USERNAME), user)
                }
                frame(FT_IAX, S_AUTHREQ, body, after: 1)
                return
            }
            guard f.scall == clientCall else { return }
            if Self.unsequenced(f.type, f.subclass) { return }
            guard f.oseq == iseq else {                                // duplicate: acknowledge again
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
                return
            }
            iseq &+= 1
            switch (f.type, f.subclass) {
            case (FT_IAX, S_AUTHREP):
                var ie = iax2_ies()
                _ = payload.withUnsafeBufferPointer { iax2_parse_ies($0.baseAddress, $0.count, &ie) }
                var expect = [CChar](repeating: 0, count: 33)
                iax2_md5_response(challenge, secret, &expect)
                let ok = dvString(ie.md5_result) == String(cString: expect) && accept(caller)
                if ok {
                    let fmt = Self.ies { w in iax2_ie_u32(&w, UInt8(IAX2_IE_FORMAT), IAX2_FORMAT_ULAW) }
                    frame(FT_IAX, S_ACCEPT, fmt, after: 1)
                    frame(FT_CONTROL, C_ANSWER, after: 5)
                    frame(FT_CONTROL, IAX2_SUBCLASS_NONE, after: 6)   // chan_iax2 "stop indications"
                    frame(FT_TEXT, 0, Array("!NEWKEY!".utf8) + [0], after: 8)
                } else {
                    rejects += 1
                    let cause = Self.ies { w in iax2_ie_str(&w, UInt8(IAX2_IE_CAUSE), "No authority found") }
                    frame(FT_IAX, S_REJECT, cause, after: 1)
                }
            case (FT_IAX, S_PING):
                frame(FT_IAX, S_PONG, ts: f.ts, after: 1)
            case (FT_IAX, S_LAGRQ):
                frame(FT_IAX, S_LAGRP, ts: f.ts, after: 1)
            case (FT_IAX, S_HANGUP):
                hangups += 1
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
            case (FT_CONTROL, C_KEY):
                keysOn += 1
                keyed = true
                recording = []
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
            case (FT_CONTROL, C_UNKEY):
                keysOff += 1
                keyed = false
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
                if echo && !recording.isEmpty {
                    let rec = recording
                    recording = []
                    frame(FT_CONTROL, C_KEY, after: 150)
                    var vts = (ts / 20 + 10) * 20
                    for (i, p) in rec.enumerated() {
                        if i == 0 { frame(FT_VOICE, IAX2_FORMAT_ULAW, p, ts: vts, after: 160) }
                        else { mini(p, ts: vts, after: 160 + i * 20) }
                        vts += 20
                    }
                    ts = max(ts, vts)
                    frame(FT_CONTROL, C_UNKEY, after: 180 + rec.count * 20)
                }
            case (FT_VOICE, _):
                voiceIn += 1
                if keyed { recording.append(payload) }
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
            default:
                frame(FT_IAX, S_ACK, ts: f.ts, after: 1)
            }
        }
    }
}

/// C fixed-size char field → String.
func dvString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
}
