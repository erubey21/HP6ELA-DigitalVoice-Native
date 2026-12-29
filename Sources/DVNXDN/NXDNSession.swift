// SPDX-License-Identifier: GPL-3.0-or-later
// Sesión NXDN autónoma sobre el núcleo C (Sources/CDVNXDN): enlace con un reflector NXDN como NXDNGateway (NXDNP con
// indicativo y TG cada 5 s; enlazado al recibir NXDNP o NXDND; NXDNU × 3 al salir) y voz AMBE+2 de mbelib-neo.
// La red NXDN transporta la capa 3 sin FEC de radio: los 49 bits por trama son los parámetros del vocoder
// (verificado bit a bit contra CNXDNAudio de MMDVMHost). Sin AppKit (reutilizable en iOS).
//
// Solo se aceptan llamadas de grupo al TG enlazado (igual que NXDNGateway). El ID de origen se muestra tal cual; el
// indicativo lo resuelve la app con su base de datos local (si no está registrado, no se inventa).
import CDVNXDN
import DVBackend
import DVLocalBackend
import Foundation

public struct NXDNProfile: Codable, Equatable, Sendable {
    public var callsign: String
    public var nxdnID: UInt16               // 1–65519 (16 bits)
    public var tg: UInt16                   // TG del reflector (= designador)
    public var reflectorName: String
    public var host: String
    public var port: UInt16
    public var ran: UInt8 = 1

    public init(callsign: String, nxdnID: UInt16, tg: UInt16, reflectorName: String, host: String, port: UInt16, ran: UInt8 = 1) {
        self.callsign = callsign; self.nxdnID = nxdnID; self.tg = tg; self.reflectorName = reflectorName
        self.host = host; self.port = port; self.ran = ran
    }

    /// Chiriquí Link TG 7144 (HP3ICC). Verificado en NXDN_Hosts.txt de Pi-Star (fuente DVRef) el 2026-12-10:
    /// 7144 nxdn-hp3.2ham.link 41400 (rechecked 2026-12-28). Suggested favourite: it never connects by itself.
    /// 0.9.0-rc4: no operator identity by default (empty callsign, NXDN ID 0): validate() blocks it until configured.
    public static func chiriquiLink(callsign: String = "", nxdnID: UInt16 = 0) -> NXDNProfile {
        NXDNProfile(callsign: callsign, nxdnID: nxdnID, tg: 7144, reflectorName: "Chiriquí Link", host: "nxdn-hp3.2ham.link", port: 41400)
    }

    public func validate() -> [String] {
        var p: [String] = []
        let c = callsign.trimmingCharacters(in: .whitespaces).uppercased()
        if c.isEmpty { p.append("indique el indicativo") }
        if c.count > 10 { p.append("el indicativo admite 10 caracteres") }
        if nxdnID == 0 || nxdnID > 65519 { p.append("NXDN ID fuera de 1–65519") }
        if tg == 0 { p.append("TG no válido") }
        if host.isEmpty { p.append("elija un reflector") }
        if port == 0 { p.append("puerto no válido") }
        if ran > 63 { p.append("RAN fuera de 0–63") }
        return p
    }
    public var destinationText: String { "TG \(tg)\(reflectorName.isEmpty ? "" : " · \(reflectorName)")" }
}

public final class NXDNSession: ReflectorVoiceSession, @unchecked Sendable {
    public let profile: NXDNProfile
    public let events: AsyncStream<ReflectorEvent>
    private let continuation: AsyncStream<ReflectorEvent>.Continuation
    private let queue = DispatchQueue(label: "net.hp6ela.nxdn.session", qos: .userInteractive)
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
    private static let maxSamples = (Int(NXDNV_MAX_LOST) + 1) * Int(NXDN_VOICE_PER_FRAME) * Int(NXDNV_FRAME_SAMPLES)

    public init(profile: NXDNProfile,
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
        if let link { nxdnl_free(link) }
        if let rx { nxdnv_rx_free(rx) }
        if let tx { nxdnv_tx_free(tx) }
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
            var cfg = nxdnl_config()
            nxdnl_config_init(&cfg, profile.callsign.uppercased(), profile.tg)
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let l = nxdnl_create(&cfg, { c, d, n in
                guard let c, let d else { return -1 }
                Unmanaged<NXDNSession>.fromOpaque(c).takeUnretainedValue().sendRaw(d, n)
                return 0
            }, { c, e in
                guard let c, let e else { return }
                Unmanaged<NXDNSession>.fromOpaque(c).takeUnretainedValue().handle(e.pointee)
            }, ctx) else { throw DVBackendError.invalidArgument("configuración NXDN no válida") }
            link = l
            rx = nxdnv_rx_create()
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
            nxdnl_start(l, nowMs())
        }
    }

    public func disconnect() {
        queue.sync {
            if txOn { finishTX(reason: "desconexión manual", send: true) }
            if let link { nxdnl_stop(link, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    public func networkRestored() { queue.async { [weak self] in guard let self, let l = self.link else { return }; nxdnl_network_restored(l, self.nowMs()) } }

    private func teardown() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let link { nxdnl_free(link) }
        link = nil
        if let rx { nxdnv_rx_free(rx) }
        rx = nil; call = nil
        if let tx { nxdnv_tx_free(tx) }
        tx = nil; txOn = false; running = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let link else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { nxdnl_handle(link, b, data.count, now) }
        }
    }

    private func tick() {
        guard running, let link else { return }
        let now = nowMs()
        nxdnl_tick(link, now)
        if let rx {
            var info = nxdnv_rx_info()
            if nxdnv_rx_idle(rx, UInt32(clamping: now &- lastPacketMs), 1500, &info) == 1 { closeCall(info) }
        }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s", send: true) }
    }

    private func handle(_ e: nxdnl_event) {
        if e.kind == 1 {
            let reason = String(cString: nxdnl_reason_name(e.reason))
            switch e.state.rawValue {
            case NXDNL_LINKED.rawValue:
                emit(.link(.linked(reflector: "TG \(profile.tg)")))
                var s = nxdnl_stats(); nxdnl_get_stats(link, &s)
                if s.rtt_ms > 0 { emit(.rtt(s.rtt_ms)) }
            case NXDNL_BACKOFF.rawValue:
                if txOn { finishTX(reason: "enlace perdido: \(reason)", send: false) }
                emit(.link(.retrying(afterMilliseconds: e.retry_ms, reason: reason)))
            case NXDNL_LINKING.rawValue: emit(.link(.linking))
            default: emit(.link(.idle))
            }
        } else if e.kind == 2, let p = e.packet {
            rxPacket(p)
        }
    }

    // MARK: recepción

    private func makeCall(_ i: nxdnv_rx_info) -> ReflectorCall {
        var c = ReflectorCall(source: "\(i.src)", sourceID: UInt32(i.src), destination: "\(i.grp != 0 ? "TG" : "ID") \(i.dst)", detail: "AMBE+2 · RAN \(profile.ran)")
        c.frames = i.frames; c.concealed = i.concealed; c.lost = i.lost; c.duplicates = i.duplicates
        c.errors = i.bad_lich + i.bad_sacch + i.bad_facch; c.unsupported = i.data_frames; c.terminated = i.terminated != 0
        return c
    }

    private func rxPacket(_ p: UnsafePointer<nxdnn_packet>) {
        guard let rx else { return }
        if txOn { return }
        lastPacketMs = nowMs()
        var info = nxdnv_rx_info()
        var pcm = [Int16](repeating: 0, count: Self.maxSamples)
        let n = pcm.withUnsafeMutableBufferPointer { nxdnv_rx_packet(rx, p, $0.baseAddress, &info) }
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        switch info.event.rawValue {
        case NXDNV_EV_START.rawValue:
            c.start = Date(); call = c; emit(.rxStart(c))
        case NXDNV_EV_END.rawValue:
            closeCall(info)
        default:
            call = c
        }
        if n > 0 { audioSink?(Array(pcm[0..<Int(n)])) }
    }

    private func closeCall(_ info: nxdnv_rx_info) {
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        call = nil
        emit(.rxEnd(c))
    }

    // MARK: transmisión

    public func beginTX() throws {
        try queue.sync {
            guard let link, nxdnl_get_state(link).rawValue == NXDNL_LINKED.rawValue else { throw DVBackendError.invalidArgument("sin enlace con el reflector NXDN") }
            guard !txOn else { return }
            guard txAllowedByPolicy else { throw DVBackendError.invalidArgument("solo recepción") }
            if tx == nil { tx = nxdnv_tx_create() }
            guard let tx else { throw DVBackendError.invalidArgument("sin codificador") }
            nxdnl_set_tx_allowed(link, 1)
            var out = [UInt8](repeating: 0, count: Int(NXDND_BYTES))
            out.withUnsafeMutableBufferPointer { nxdnv_tx_start(tx, profile.nxdnID, profile.tg, profile.ran, $0.baseAddress) }
            txOn = true; txStartedAt = Date()
            txStats = ReflectorTXStats()
            txStats.destination = profile.destinationText; txStats.started = txStartedAt
            txStats.headerSent = out.withUnsafeBufferPointer { sendCounted($0.baseAddress) }
            emit(.txStarted(destination: profile.destinationText))
            emit(.txProgress(txStats))
        }
    }

    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(NXDNV_FRAME_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let tx = self.tx else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }
            self.txStats.micFrames += 1
            var out = [UInt8](repeating: 0, count: Int(NXDND_BYTES))
            let ready = frame.withUnsafeBufferPointer { f in out.withUnsafeMutableBufferPointer { nxdnv_tx_pcm(tx, f.baseAddress, $0.baseAddress) } }
            self.txStats.encodedFrames = UInt64(nxdnv_tx_frames(tx))
            if ready == 1 {
                _ = out.withUnsafeBufferPointer { self.sendCounted($0.baseAddress) }
                self.emit(.txProgress(self.txStats))
            }
        }
    }

    private func sendCounted(_ p: UnsafePointer<UInt8>?) -> Bool {
        guard let link, let p else { txStats.sendErrors += 1; txStats.lastSendError = "sin sesión"; return false }
        let rc = nxdnl_send_data(link, p)
        if rc == 0 { txStats.packetsSent += 1; return true }
        txStats.sendErrors += 1
        txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : "sin enlace con el reflector"
        return false
    }

    public func endTX(reason: String = "PTT soltado") { queue.async { [weak self] in self?.finishTX(reason: reason, send: true) } }

    private func finishTX(reason: String, send: Bool) {
        guard txOn, let tx else { return }
        var out = [UInt8](repeating: 0, count: 2 * Int(NXDND_BYTES))
        let k = out.withUnsafeMutableBufferPointer { nxdnv_tx_finish(tx, $0.baseAddress) }
        if send {
            var ok = k > 0
            for i in 0..<Int(k) { ok = out.withUnsafeBufferPointer { sendCounted($0.baseAddress! + i * Int(NXDND_BYTES)) } && ok }
            txStats.terminatorSent = ok
        }
        txStats.encodedFrames = UInt64(nxdnv_tx_frames(tx))
        if let link { nxdnl_set_tx_allowed(link, 0) }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(packets: nxdnv_tx_packets(tx), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> ReflectorDiagnostics {
        queue.sync {
            guard let link else { return ReflectorDiagnostics(state: "sin sesión") }
            var s = nxdnl_stats()
            nxdnl_get_stats(link, &s)
            var d = ReflectorDiagnostics(state: String(cString: nxdnl_state_name(nxdnl_get_state(link))))
            d.polls = s.polls; d.replies = s.replies; d.dataIn = s.data_in; d.dataOut = s.data_out
            d.otherIn = s.data_other_tg; d.links = s.links; d.losses = s.losses; d.rttMilliseconds = s.rtt_ms
            return d
        }
    }
}
