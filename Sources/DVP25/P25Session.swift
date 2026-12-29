// SPDX-License-Identifier: GPL-3.0-or-later
// Autonomous P25 phase 1 session on the C core (Sources/CDVP25): link with a P25 reflector like P25Gateway (three
// polls with the callsign, one every 5 s; linked when the reflector echoes our poll or sends voice; three unlinks
// when leaving) and IMBE voice from mbelib-neo. The network carries the 88-bit IMBE parameters (no radio FEC),
// cross-checked bit for bit against MMDVMHost CP25Audio (Lab/p25). No AppKit (reusable on iOS).
//
// The P25 source is a 24-bit radio ID (the operator's DMR ID is commonly used); the destination is the reflector's
// talkgroup. The callsign is resolved by the app from its local database (never invented).
import CDVP25
import DVBackend
import DVLocalBackend
import Foundation

public struct P25Profile: Codable, Equatable, Sendable {
    public var callsign: String
    public var sourceID: UInt32             // 24 bits (1–16777215)
    public var tg: UInt32                   // reflector talkgroup (= designator)
    public var reflectorName: String
    public var host: String
    public var port: UInt16

    public init(callsign: String, sourceID: UInt32, tg: UInt32, reflectorName: String, host: String, port: UInt16) {
        self.callsign = callsign; self.sourceID = sourceID; self.tg = tg; self.reflectorName = reflectorName
        self.host = host; self.port = port
    }

    public func validate() -> [String] {
        var p: [String] = []
        let c = callsign.trimmingCharacters(in: .whitespaces).uppercased()
        if c.isEmpty { p.append("indique el indicativo") }
        if c.count > 10 { p.append("el indicativo admite 10 caracteres") }
        if sourceID == 0 || sourceID > 0xFFFFFF { p.append("ID de origen fuera de 1–16777215") }
        if tg == 0 || tg > 65535 { p.append("TG fuera de 1–65535") }
        if host.isEmpty { p.append("elija un reflector") }
        if port == 0 { p.append("puerto no válido") }
        return p
    }
    public var destinationText: String { "TG \(tg)\(reflectorName.isEmpty ? "" : " · \(reflectorName)")" }
}

public final class P25Session: ReflectorVoiceSession, @unchecked Sendable {
    public let profile: P25Profile
    public let events: AsyncStream<ReflectorEvent>
    private let continuation: AsyncStream<ReflectorEvent>.Continuation
    private let queue = DispatchQueue(label: "net.hp6ela.p25.session", qos: .userInteractive)
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let clockOrigin = DispatchTime.now().uptimeNanoseconds

    public var audioSink: (@Sendable ([Int16]) -> Void)?
    public var timeoutSeconds: TimeInterval = 180
    public var txAllowedByPolicy = false
    public var destinationText: String { profile.destinationText }

    private var link: OpaquePointer?
    private var transport: DatagramTransport?
    private var timer: DispatchSourceTimer?
    private var rx: OpaquePointer?
    private var call: ReflectorCall?
    private var lastPacketMs: UInt64 = 0
    private var tx: OpaquePointer?
    private var txOn = false
    private var txStartedAt: Date?
    private var txStats = ReflectorTXStats()
    private var running = false
    private static let maxSamples = (Int(P25V_MAX_LOST) + 1) * Int(P25V_FRAME_SAMPLES)   // = P25V_MAX_SAMPLES (compound macros are not imported into Swift)

    public init(profile: P25Profile,
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) }) {
        self.profile = profile
        self.makeTransport = makeTransport
        let s = AsyncStream.makeStream(of: ReflectorEvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let link { p25l_free(link) }
        if let rx { p25v_rx_free(rx) }
        if let tx { p25v_tx_free(tx) }
        continuation.finish()
    }

    private func nowMs() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - clockOrigin) / 1_000_000 }
    private func emit(_ e: ReflectorEvent) { continuation.yield(e) }

    // MARK: link

    public func connect() throws {
        let problems = profile.validate()
        guard problems.isEmpty else { throw DVBackendError.invalidArgument(problems.joined(separator: "; ")) }
        try queue.sync {
            teardown()
            var cfg = p25l_config()
            p25l_config_init(&cfg, profile.callsign.uppercased())
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let l = p25l_create(&cfg, { c, d, n in
                guard let c, let d else { return -1 }
                Unmanaged<P25Session>.fromOpaque(c).takeUnretainedValue().sendRaw(d, n)
                return 0
            }, { c, e in
                guard let c, let e else { return }
                Unmanaged<P25Session>.fromOpaque(c).takeUnretainedValue().handle(e.pointee)
            }, ctx) else { throw DVBackendError.invalidArgument("configuración P25 no válida") }
            link = l
            rx = p25v_rx_create()
            let t = try makeTransport(profile.host, profile.port)
            transport = t
            t.start(queue: queue, onDatagram: { [weak self] data in self?.receive(data) },
                    onFailure: { [weak self] msg in self?.emit(.failure(msg)) })
            let tm = DispatchSource.makeTimerSource(queue: queue)
            tm.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(5))
            tm.setEventHandler { [weak self] in self?.tick() }
            tm.resume()
            timer = tm
            running = true
            p25l_start(l, nowMs())
        }
    }

    public func disconnect() {
        queue.sync {
            if txOn { finishTX(reason: "desconexión manual", send: true) }
            if let link { p25l_stop(link, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    public func networkRestored() { queue.async { [weak self] in guard let self, let l = self.link else { return }; p25l_network_restored(l, self.nowMs()) } }

    private func teardown() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let link { p25l_free(link) }
        link = nil
        if let rx { p25v_rx_free(rx) }
        rx = nil; call = nil
        if let tx { p25v_tx_free(tx) }
        tx = nil; txOn = false; running = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let link else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { p25l_handle(link, b, data.count, now) }
        }
    }

    private func tick() {
        guard running, let link else { return }
        let now = nowMs()
        p25l_tick(link, now)
        if let rx {
            var info = p25v_rx_info()
            if p25v_rx_idle(rx, UInt32(clamping: now &- lastPacketMs), 1500, &info) == 1 { closeCall(info) }
        }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s", send: true) }
    }

    private func handle(_ e: p25l_event) {
        if e.kind == 1 {
            let reason = String(cString: p25l_reason_name(e.reason))
            switch e.state.rawValue {
            case P25L_LINKED.rawValue:
                emit(.link(.linked(reflector: "TG \(profile.tg)")))
                var s = p25l_stats(); p25l_get_stats(link, &s)
                if s.rtt_ms > 0 { emit(.rtt(s.rtt_ms)) }
            case P25L_BACKOFF.rawValue:
                if txOn { finishTX(reason: "enlace perdido: \(reason)", send: false) }
                emit(.link(.retrying(afterMilliseconds: e.retry_ms, reason: reason)))
            case P25L_LINKING.rawValue: emit(.link(.linking))
            default: emit(.link(.idle))
            }
        } else if e.kind == 2, let p = e.packet {
            rxPacket(p)
        }
    }

    // MARK: reception

    /// Peak of the decoded audio of the current call (0.7.0 diagnostics: tells «muted» from «decoded silence»).
    private var callPeak: Int32 = 0

    /// Call detail (0.7.0): encryption state with ALGID/KID, and the decoded peak level, so a silent call can be told
    /// apart in the diagnostics (muted as encrypted vs. decoded but quiet vs. playback problem).
    static func detailText(_ i: p25v_rx_info, peak: Int32?) -> String {
        var d = "IMBE"
        if i.encrypted != 0 {
            d += " · cifrado ALGID " + String(format: "%02X", i.algid) + (i.kid != 0 ? " KID " + String(format: "%04X", i.kid) : "") + " (no reproducido)"
        } else if i.ess_unset != 0 {
            d += " · ESS sin rellenar (ALGID 00, tratado como claro)"
        }
        if let peak, i.encrypted == 0, i.frames > 0 {
            d += peak > 0 ? String(format: " · pico %.0f dBFS", 20 * log10(Double(peak) / 32768)) : " · audio decodificado en silencio"
        }
        return d
    }

    private func makeCall(_ i: p25v_rx_info, final: Bool = false) -> ReflectorCall {
        var c = ReflectorCall(source: i.src == 0 ? "?" : "\(i.src)", sourceID: i.src == 0 ? nil : i.src,
                              destination: i.dst == 0 ? "TG \(profile.tg)" : "TG \(i.dst)",
                              detail: Self.detailText(i, peak: final ? callPeak : nil))
        c.frames = i.frames; c.concealed = i.concealed; c.lost = i.lost; c.duplicates = i.duplicates
        c.terminated = i.terminated != 0
        return c
    }

    private func rxPacket(_ p: UnsafePointer<p25n_packet>) {
        guard let rx else { return }
        if txOn { return }
        lastPacketMs = nowMs()
        var info = p25v_rx_info()
        var pcm = [Int16](repeating: 0, count: Self.maxSamples)
        let n = pcm.withUnsafeMutableBufferPointer { p25v_rx_packet(rx, p, $0.baseAddress, &info) }
        if info.event.rawValue == P25V_EV_START.rawValue { callPeak = 0 }
        for v in pcm[0..<Int(max(n, 0))] { let a = abs(Int32(v)); if a > callPeak { callPeak = a } }
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        switch info.event.rawValue {
        case P25V_EV_START.rawValue:
            c.start = Date(); call = c; emit(.rxStart(c))
        case P25V_EV_END.rawValue:
            closeCall(info)
        default:
            // The source ID arrives in the 5th record: refresh the call once it is known.
            if let old = call, old.sourceID == nil, c.sourceID != nil { emit(.rxStart(c)) }
            call = c
        }
        if n > 0 { audioSink?(Array(pcm[0..<Int(n)])) }
    }

    private func closeCall(_ info: p25v_rx_info) {
        var c = makeCall(info, final: true)
        c.start = call?.start ?? Date()
        call = nil
        emit(.rxEnd(c))
    }

    // MARK: transmission

    public func beginTX() throws {
        try queue.sync {
            guard let link, p25l_get_state(link).rawValue == P25L_LINKED.rawValue else { throw DVBackendError.invalidArgument("sin enlace con el reflector P25") }
            guard !txOn else { return }
            guard txAllowedByPolicy else { throw DVBackendError.invalidArgument("solo recepción") }
            if tx == nil { tx = p25v_tx_create() }
            guard let tx else { throw DVBackendError.invalidArgument("sin codificador") }
            p25l_set_tx_allowed(link, 1)
            p25v_tx_start(tx, profile.sourceID, profile.tg)
            txOn = true; txStartedAt = Date()
            txStats = ReflectorTXStats()
            txStats.destination = profile.destinationText; txStats.started = txStartedAt
            txStats.headerSent = true          // P25 has no separate header: the LDU1 records carry the link control
            emit(.txStarted(destination: profile.destinationText))
            emit(.txProgress(txStats))
        }
    }

    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(P25V_FRAME_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let tx = self.tx else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }
            self.txStats.micFrames += 1
            var out = [UInt8](repeating: 0, count: Int(P25_MAX_RECORD))
            let n = frame.withUnsafeBufferPointer { f in out.withUnsafeMutableBufferPointer { p25v_tx_pcm(tx, f.baseAddress, $0.baseAddress) } }
            self.txStats.encodedFrames = UInt64(p25v_tx_records(tx))
            if n > 0 {
                _ = out.withUnsafeBufferPointer { self.sendCounted($0.baseAddress, n) }
                if self.txStats.micFrames % 5 == 0 { self.emit(.txProgress(self.txStats)) }
            }
        }
    }

    private func sendCounted(_ p: UnsafePointer<UInt8>?, _ n: Int) -> Bool {
        guard let link, let p else { txStats.sendErrors += 1; txStats.lastSendError = "sin sesión"; return false }
        let rc = p25l_send_data(link, p, n)
        if rc == 0 { txStats.packetsSent += 1; return true }
        txStats.sendErrors += 1
        txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : "sin enlace con el reflector"
        return false
    }

    public func endTX(reason: String = "PTT soltado") { queue.async { [weak self] in self?.finishTX(reason: reason, send: true) } }

    private func finishTX(reason: String, send: Bool) {
        guard txOn, let tx else { return }
        var out = [UInt8](repeating: 0, count: Int(P25_END_BYTES))
        let n = out.withUnsafeMutableBufferPointer { p25v_tx_finish(tx, $0.baseAddress) }
        if send { txStats.terminatorSent = n > 0 && out.withUnsafeBufferPointer { sendCounted($0.baseAddress, n) } }
        txStats.encodedFrames = UInt64(p25v_tx_records(tx))
        if let link { p25l_set_tx_allowed(link, 0) }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(packets: p25v_tx_records(tx), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> ReflectorDiagnostics {
        queue.sync {
            guard let link else { return ReflectorDiagnostics(state: "sin sesión") }
            var s = p25l_stats()
            p25l_get_stats(link, &s)
            var d = ReflectorDiagnostics(state: String(cString: p25l_state_name(p25l_get_state(link))))
            d.polls = s.polls; d.replies = s.replies; d.dataIn = s.data_in; d.dataOut = s.data_out
            d.links = s.links; d.losses = s.losses; d.rttMilliseconds = s.rtt_ms
            return d
        }
    }
}
