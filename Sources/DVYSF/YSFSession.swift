// SPDX-License-Identifier: GPL-3.0-or-later
// Sesión YSF DN autónoma sobre el núcleo C (Sources/CDVYSF): enlace con el reflector (YSFP/YSFU, sondeo cada 5 s,
// pérdida a los 30 s, reconexión con espera creciente) y voz DN (VD modo 2) ↔ PCM con AMBE+2 de mbelib-neo.
// Sin DVSwitch, YSFGateway, MMDVMHost, Docker ni VPS. Cola serie propia. Sin AppKit (reutilizable en iOS).
//
// DG-ID: es el campo SQ del FICH (7 bits; YSFFICH::setDGId/getDGId de MMDVMHost). Se transmite el DG-ID del perfil
// (00–99). En recepción el reflector entrega todo; el «DG-ID de RX» es un silenciador local: 00 = abierto (todo),
// otro valor = solo las llamadas con ese DG-ID (como un equipo Yaesu). No es un talkgroup.
// Phase F: VW (voice FR, IMBE 7200x4400) is decoded with its own IMBE context; the call mode (DN/VW) is detected
// from the FICH DT and reported in ReflectorCall.detail. TX mode (DN or VW) is chosen per transmission (txVW).
// Phase G: the same session speaks FCS when the profile names an FCS room (fcsRoom): the C link switches to the FCS
// framing (PING/INFO/130-byte DATA/CLOSE, see ysf.h) and the validated DN/VW voice engines are reused unchanged.
import CDVYSF
import DVBackend
import DVLocalBackend
import Foundation

public struct YSFProfile: Codable, Equatable, Sendable {
    public var callsign: String
    public var reflectorID: String          // designador de 5 cifras (p. ej. 24542)
    public var reflectorName: String
    public var host: String
    public var port: UInt16
    public var txDGID: Int = 0              // 0–99
    public var rxDGID: Int = 0              // 0 = abierto; 1–99 = solo ese DG-ID
    /// Optional start room sent as YSFO options (YSFGateway «Options=nn»), honoured by pYSFReflector3 (HP3ICC/IU5JAE)
    /// and ignored by other reflectors. nil/0 = never sent. Signalling only: it never transmits voice.
    public var connectDGID: Int? = nil
    /// Phase G: FCS room ("FCS00290"). When set the session uses the FCS network (host = fcsnnn.xreflector.net:62500).
    public var fcsRoom: String? = nil
    public var isFCS: Bool { fcsRoom != nil }

    public init(callsign: String, reflectorID: String, reflectorName: String, host: String, port: UInt16, txDGID: Int = 0, rxDGID: Int = 0) {
        self.callsign = callsign; self.reflectorID = reflectorID; self.reflectorName = reflectorName
        self.host = host; self.port = port; self.txDGID = txDGID; self.rxDGID = rxDGID
    }

    /// Chiriquí Link (HP3ICC). Dirección verificada en YSF_Hosts.txt de Pi-Star (fuente DVRef) el 2026-12-10:
    /// 24542;PA-Chiriqui-Link;Chiriqui-Link;190.140.37.105;42000. Favorito sugerido: no se conecta solo.
    public static func chiriquiLink(callsign: String = "") -> YSFProfile {
        YSFProfile(callsign: callsign, reflectorID: "24542", reflectorName: "PA-Chiriqui-Link", host: "190.140.37.105", port: 42000)
    }

    public static func isValidDGID(_ v: Int) -> Bool { (0...99).contains(v) }
    /// YSFO options text: two-digit room for pYSFReflector3, or nil when not configured.
    public var optionsText: String? {
        guard let c = connectDGID, (1...99).contains(c) else { return nil }
        return String(format: "%02d", c)
    }

    public func validate() -> [String] {
        var p: [String] = []
        let c = callsign.trimmingCharacters(in: .whitespaces).uppercased()
        if c.isEmpty { p.append("indique el indicativo") }
        if c.count > 10 { p.append("el indicativo YSF admite 10 caracteres") }
        if !c.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "/" }) { p.append("indicativo con caracteres no válidos") }
        if host.isEmpty { p.append("elija un reflector") }
        if port == 0 { p.append("puerto no válido") }
        if !Self.isValidDGID(txDGID) { p.append("DG-ID de TX fuera de 00–99") }
        if let c = connectDGID, !Self.isValidDGID(c) { p.append("sala al conectar fuera de 00–99") }
        if let r = fcsRoom {
            let u = r.uppercased()
            if !(u.count == 8 && u.hasPrefix("FCS") && u.dropFirst(3).allSatisfy({ $0.isASCII && $0.isNumber })) { p.append("sala FCS no válida (FCSnnnmm)") }
            if c.count > 6 { p.append("FCS admite indicativos de 6 caracteres como máximo") }
        }
        if !Self.isValidDGID(rxDGID) { p.append("DG-ID de RX fuera de 00–99") }
        return p
    }
    public var destinationText: String {
        if let r = fcsRoom?.uppercased(), r.count == 8 {
            return "\(r.prefix(6))-\(r.suffix(2)) \(reflectorName) · DG-ID \(String(format: "%02d", txDGID))"
        }
        return "\(reflectorID) \(reflectorName) · DG-ID \(String(format: "%02d", txDGID))"
    }
}

public final class YSFSession: ReflectorVoiceSession, @unchecked Sendable {
    public let profile: YSFProfile
    public let events: AsyncStream<ReflectorEvent>
    private let continuation: AsyncStream<ReflectorEvent>.Continuation
    private let queue = DispatchQueue(label: "net.hp6ela.ysf.session", qos: .userInteractive)
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let clockOrigin = DispatchTime.now().uptimeNanoseconds

    public var audioSink: (@Sendable ([Int16]) -> Void)?
    public var timeoutSeconds: TimeInterval = 180
    public var txAllowedByPolicy = false
    /// DG-ID de TX (00–99) y silenciador de RX (00 = abierto). Modificables sin reconectar; se leen en la cola.
    /// Cambiar el DG-ID de TX termina la transmisión en curso (lo hace el controlador de la app).
    public var txDGID: Int
    public var rxDGID: Int
    /// Phase F: transmit Voice FR («VW», IMBE) instead of DN (AMBE+2). Applied at the next PTT press.
    public var txVW = false
    public var destinationText: String {
        "\(profile.reflectorID) \(profile.reflectorName) · DG-ID \(String(format: "%02d", txDGID))"
    }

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
    private static let maxSamples = (Int(YSFV_MAX_LOST) + 1) * Int(YSF_VCH_PER_FRAME) * Int(YSFV_FRAME_SAMPLES)

    public init(profile: YSFProfile,
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) }) {
        self.profile = profile
        self.makeTransport = makeTransport
        self.txDGID = profile.txDGID
        self.rxDGID = profile.rxDGID
        let s = AsyncStream.makeStream(of: ReflectorEvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let link { ysfl_free(link) }
        if let rx { ysfv_rx_free(rx) }
        if let tx { ysfv_tx_free(tx) }
        continuation.finish()
    }

    private func nowMs() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - clockOrigin) / 1_000_000 }
    private func emit(_ e: ReflectorEvent) { continuation.yield(e) }

    // MARK: enlace

    public func connect() throws {
        let problems = profile.validate()
        guard problems.isEmpty else { throw DVBackendError.invalidArgument(problems.joined(separator: "; ")) }
        try queue.sync {
            teardown()
            var cfg = ysfl_config()
            if let room = profile.fcsRoom {
                guard ysfl_config_init_fcs(&cfg, profile.callsign.uppercased(), room.uppercased()) == 1 else {
                    throw DVBackendError.invalidArgument("sala FCS no válida")
                }
            } else {
                ysfl_config_init(&cfg, profile.callsign.uppercased())
            }
            if !profile.isFCS, let opt = profile.optionsText {
                let bytes = Array(opt.utf8.prefix(Int(YSF_OPTIONS_LEN)))
                withUnsafeMutableBytes(of: &cfg.options) { buf in
                    for (i, b) in bytes.enumerated() where i < buf.count - 1 { buf[i] = b }
                }
            }
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let l = ysfl_create(&cfg, { c, d, n in
                guard let c, let d else { return -1 }
                Unmanaged<YSFSession>.fromOpaque(c).takeUnretainedValue().sendRaw(d, n)
                return 0
            }, { c, e in
                guard let c, let e else { return }
                Unmanaged<YSFSession>.fromOpaque(c).takeUnretainedValue().handle(e.pointee)
            }, ctx) else { throw DVBackendError.invalidArgument("configuración YSF no válida") }
            link = l
            rx = ysfv_rx_create()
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
            ysfl_start(l, nowMs())
        }
    }

    /// Desconexión manual: YSFU (tres veces, como YSFGateway) y sin reconexión automática.
    public func disconnect() {
        queue.sync {
            if txOn { finishTX(reason: "desconexión manual", send: true) }
            if let link { ysfl_stop(link, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    public func networkRestored() { queue.async { [weak self] in guard let self, let l = self.link else { return }; ysfl_network_restored(l, self.nowMs()) } }

    private func teardown() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let link { ysfl_free(link) }
        link = nil
        if let rx { ysfv_rx_free(rx) }
        rx = nil; call = nil
        if let tx { ysfv_tx_free(tx) }
        tx = nil; txOn = false; running = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let link else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { ysfl_handle(link, b, data.count, now) }
        }
    }

    private func tick() {
        guard running, let link else { return }
        let now = nowMs()
        ysfl_tick(link, now)
        if let rx {
            var info = ysfv_rx_info()
            let since = UInt32(clamping: now &- lastPacketMs)
            if ysfv_rx_idle(rx, since, 1500, &info) == 1 { closeCall(info) }
        }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s", send: true) }
    }

    private func handle(_ e: ysfl_event) {
        if e.kind == 1 {
            let reason = String(cString: ysfl_reason_name(e.reason))
            switch e.state.rawValue {
            case YSFL_LINKED.rawValue:
                let name = dvCString(e.reflector).trimmingCharacters(in: .whitespaces)
                emit(.link(.linked(reflector: name.isEmpty ? profile.reflectorName : name)))
                var s = ysfl_stats(); ysfl_get_stats(link, &s)
                if s.rtt_ms > 0 { emit(.rtt(s.rtt_ms)) }
            case YSFL_BACKOFF.rawValue:
                if txOn { finishTX(reason: "enlace perdido: \(reason)", send: false) }
                emit(.link(.retrying(afterMilliseconds: e.retry_ms, reason: reason)))
            case YSFL_LINKING.rawValue: emit(.link(.linking))
            default: emit(.link(.idle))
            }
        } else if e.kind == 2, let p = e.packet {
            rxPacket(p)
        }
    }

    // MARK: recepción

    private func makeCall(_ i: ysfv_rx_info) -> ReflectorCall {
        let src = dvCString(i.src), dst = dvCString(i.dst), gw = dvCString(i.gateway)
        let mode: String = i.dt == 2 ? "DN (VD2)" : i.dt == 0 ? "DN (VD1)" : i.dt == 1 ? "datos FR" : i.dt == 3 ? "VW (FR)" : "—"
        var c = ReflectorCall(source: src.isEmpty ? "?" : src, destination: dst.isEmpty ? "ALL" : dst,
                              detail: "\(mode)\(gw.isEmpty || gw == src ? "" : " · vía \(gw)")", dgid: i.dgid >= 0 ? Int(i.dgid) : nil)
        c.frames = i.frames; c.concealed = i.concealed; c.lost = i.lost; c.duplicates = i.duplicates
        c.errors = i.fich_invalid; c.corrected = i.fixed_triplets; c.unsupported = i.unsupported; c.terminated = i.terminated != 0
        return c
    }

    private func squelched(_ c: ReflectorCall) -> Bool {
        let want = rxDGID
        guard want != 0 else { return false }
        guard let d = c.dgid else { return false }        // aún sin FICH válido: no se decide
        return d != want
    }

    private func rxPacket(_ p: UnsafePointer<ysfn_packet>) {
        guard let rx else { return }
        if txOn { return }                                 // simplex: no se escucha mientras se transmite
        lastPacketMs = nowMs()
        var info = ysfv_rx_info()
        var pcm = [Int16](repeating: 0, count: Self.maxSamples)
        let n = pcm.withUnsafeMutableBufferPointer { ysfv_rx_packet(rx, p, $0.baseAddress, &info) }
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        let quiet = squelched(c)
        c.filtered = quiet
        switch Int(info.event) {
        case Int(YSFV_EV_START):
            c.start = Date(); call = c; emit(.rxStart(c))
        case Int(YSFV_EV_END):
            closeCall(info)
        default:
            call = c
        }
        if n > 0, !quiet { audioSink?(Array(pcm[0..<Int(n)])) }
    }

    private func closeCall(_ info: ysfv_rx_info) {
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        c.filtered = squelched(c)
        call = nil
        emit(.rxEnd(c))
    }

    // MARK: transmisión

    public func beginTX() throws {
        try queue.sync {
            guard let link, ysfl_get_state(link).rawValue == YSFL_LINKED.rawValue else { throw DVBackendError.invalidArgument("sin enlace con el reflector YSF") }
            guard !txOn else { return }
            guard txAllowedByPolicy else { throw DVBackendError.invalidArgument("solo recepción") }
            let dg = txDGID
            guard YSFProfile.isValidDGID(dg) else { throw DVBackendError.invalidArgument("DG-ID de TX fuera de 00–99") }
            if tx == nil { tx = ysfv_tx_create() }
            guard let tx else { throw DVBackendError.invalidArgument("sin codificador") }
            ysfl_set_tx_allowed(link, 1)
            ysfv_tx_set_vw(tx, txVW ? 1 : 0)
            var out = [UInt8](repeating: 0, count: Int(YSFD_BYTES))
            let call = profile.callsign.uppercased()
            out.withUnsafeMutableBufferPointer { ysfv_tx_start(tx, call, call, "ALL", UInt8(dg), $0.baseAddress) }
            txOn = true; txStartedAt = Date()
            txStats = ReflectorTXStats()
            let dest = "\(profile.reflectorID) \(profile.reflectorName) · DG-ID \(String(format: "%02d", dg)) · \(txVW ? "VW" : "DN")"
            txStats.destination = dest; txStats.started = txStartedAt
            txStats.headerSent = out.withUnsafeBufferPointer { sendCounted($0.baseAddress) }
            emit(.txStarted(destination: dest))
            emit(.txProgress(txStats))
        }
    }

    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(YSFV_FRAME_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let tx = self.tx else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }
            self.txStats.micFrames += 1
            var out = [UInt8](repeating: 0, count: Int(YSFD_BYTES))
            let ready = frame.withUnsafeBufferPointer { f in out.withUnsafeMutableBufferPointer { ysfv_tx_pcm(tx, f.baseAddress, $0.baseAddress) } }
            self.txStats.encodedFrames = UInt64(ysfv_tx_frames(tx))
            if ready == 1 {
                _ = out.withUnsafeBufferPointer { self.sendCounted($0.baseAddress) }
                self.emit(.txProgress(self.txStats))
            }
        }
    }

    private func sendCounted(_ p: UnsafePointer<UInt8>?) -> Bool {
        guard let link, let p else { txStats.sendErrors += 1; txStats.lastSendError = "sin sesión"; return false }
        let rc = ysfl_send_data(link, p)
        if rc == 0 { txStats.packetsSent += 1; return true }
        txStats.sendErrors += 1
        txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : "sin enlace con el reflector"
        return false
    }

    public func endTX(reason: String = "PTT soltado") { queue.async { [weak self] in self?.finishTX(reason: reason, send: true) } }

    private func finishTX(reason: String, send: Bool) {
        guard txOn, let tx else { return }
        var out = [UInt8](repeating: 0, count: 2 * Int(YSFD_BYTES))
        let k = out.withUnsafeMutableBufferPointer { ysfv_tx_finish(tx, $0.baseAddress) }
        if send {
            var ok = k > 0
            for i in 0..<Int(k) { ok = out.withUnsafeBufferPointer { sendCounted($0.baseAddress! + i * Int(YSFD_BYTES)) } && ok }
            txStats.terminatorSent = ok
        }
        txStats.encodedFrames = UInt64(ysfv_tx_frames(tx))
        if let link { ysfl_set_tx_allowed(link, 0) }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(packets: ysfv_tx_packets(tx), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> ReflectorDiagnostics {
        queue.sync {
            guard let link else { return ReflectorDiagnostics(state: "sin sesión") }
            var s = ysfl_stats()
            ysfl_get_stats(link, &s)
            var d = ReflectorDiagnostics(state: String(cString: ysfl_state_name(ysfl_get_state(link))))
            d.polls = s.polls; d.replies = s.replies; d.dataIn = s.data_in; d.dataOut = s.data_out
            d.otherIn = s.other_in; d.links = s.links; d.losses = s.losses; d.rttMilliseconds = s.rtt_ms
            return d
        }
    }
}
