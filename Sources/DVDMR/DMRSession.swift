// SPDX-License-Identifier: GPL-3.0-or-later
// Sesión DMR autónoma (Homebrew/MMDVM) sobre el núcleo C: dmrhb (inicio de sesión, opciones, keepalive, reconexión) y
// dmrv (voz DMRD ↔ PCM con AMBE+2 de mbelib-neo). Sin DVSwitch, Analog_Bridge, MMDVM_Bridge, Docker, VPS ni hardware AMBE.
// Todo ocurre en una cola serie propia. Sin AppKit (reutilizable en iOS).
//
// Seguridad: la contraseña se entrega en connect() (la lee la app del llavero) y solo vive en la memoria del núcleo C,
// que la borra al destruir la sesión. La TX exige la política (laboratorio o autorización pública expresa) y solo se
// habilita en el núcleo durante una transmisión. Una reconexión nunca reactiva el PTT ni transmite.
import CDVDMR
import DVBackend
import DVLocalBackend
import Foundation

public enum DMRLinkState: Equatable, Sendable {
    case idle
    case connecting(step: String)
    case connected
    case retrying(afterMilliseconds: UInt32, reason: String)
    case refused(reason: String)
}

public struct DMRCall: Equatable, Sendable {
    public var src: UInt32, dst: UInt32, slot: Int, privateCall: Bool, stream: UInt32
    public var lcSource: String
    public var start: Date
    public var frames: UInt32 = 0, concealed: UInt32 = 0, lost: UInt32 = 0, duplicates: UInt32 = 0, late: UInt32 = 0, fecErrors: UInt32 = 0
    public var terminated = false
    /// 0.8.0: llegada de los paquetes de voz (jitter) y nivel del audio de esta ranura, medidos en la cola de la sesión.
    public var stats = RXStreamStats()
    /// 0.8.0: RSSI que escribió el equipo de origen en los DMRD (bytes 53–54 de MMDVM), en dBm; nil si no lo informa.
    /// No es una medida de este Mac.
    public var reportedRSSI: Int?
    /// 0.8.0: el audio de esta ranura se está reproduciendo (con dos ranuras activas a la vez solo se oye una).
    public var audible = true
    public var duration: TimeInterval { Double(frames + concealed) * 0.02 }

    public init(src: UInt32, dst: UInt32, slot: Int, privateCall: Bool, stream: UInt32, lcSource: String, start: Date) {
        self.src = src; self.dst = dst; self.slot = slot; self.privateCall = privateCall; self.stream = stream
        self.lcSource = lcSource; self.start = start
    }

    /// Bits protegidos por la FEC en cada trama AMBE+2 (Golay 24,12 + Golay 23,12): base de la BER estimada.
    public static let protectedBitsPerFrame = 47

    /// Métricas de la comunicación (nil donde no hay dato). `rttMs`: último PING/PONG del enlace.
    public func metrics(rttMs: UInt32? = nil) -> RXMetrics {
        var m = RXMetrics(proto: "DMR")
        m.frames = UInt64(frames); m.lostPackets = UInt64(lost); m.duplicates = UInt64(duplicates)
        m.outOfSequence = UInt64(late); m.concealed = UInt64(concealed)
        m.jitterMs = stats.jitter
        m.levelDBFS = stats.levelDBFS; m.peakDBFS = stats.peakDBFS
        m.duration = duration
        m.ber = RXMetrics.berFromFEC(errors: UInt64(fecErrors), frames: UInt64(frames), protectedBitsPerFrame: Self.protectedBitsPerFrame)
        m.rssiDBm = reportedRSSI
        m.rttMs = rttMs.flatMap { $0 > 0 ? Double($0) : nil }
        return m
    }
}

public enum DMREvent: Sendable {
    case link(DMRLinkState)
    case optionsSent(mode: DMROptionsMode, length: Int)
    case rtt(UInt32)
    case rxStart(DMRCall), rxUpdate(DMRCall), rxEnd(DMRCall)
    case txStarted(tg: UInt32, privateCall: Bool, slot: Int)
    case txEnded(bursts: UInt32, reason: String)
    /// 0.4.3: contadores de la TX en curso (una vez por ráfaga y al terminar, antes de txEnded).
    case txProgress(DMRTXStats)
    case beaconRequest
    case failure(String)
}

public struct DMRTXPolicy: Equatable, Sendable {
    public var allowLabHosts = false
    public var authorizedPublicTX = false
    public init(allowLabHosts: Bool = false, authorizedPublicTX: Bool = false) {
        self.allowLabHosts = allowLabHosts; self.authorizedPublicTX = authorizedPublicTX
    }
    /// nil = permitida; si no, el motivo del bloqueo.
    public func decision(host: String) -> String? {
        if M17TXPolicy.isLabHost(host) { return allowLabHosts ? nil : "TX de laboratorio no habilitada" }
        return authorizedPublicTX ? nil : "TX hacia masters públicos no autorizada por el operador"
    }
}

public struct DMRDiagnostics: Sendable {
    public var state: String
    public var datagramsIn: UInt64 = 0, datagramsOut: UInt64 = 0, dmrdIn: UInt64 = 0, dmrdOut: UInt64 = 0
    public var badDatagrams: UInt64 = 0, logins: UInt64 = 0, naks: UInt64 = 0, pings: UInt64 = 0, pongs: UInt64 = 0
    public var lastRTTMilliseconds: UInt32 = 0
}

public final class DMRSession: @unchecked Sendable {
    public let profile: DMRProfile
    public let events: AsyncStream<DMREvent>
    private let continuation: AsyncStream<DMREvent>.Continuation
    private let queue = DispatchQueue(label: "hp6ela.dmr.session", qos: .userInteractive)
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let clockOrigin = DispatchTime.now().uptimeNanoseconds

    /// Audio RX decodificado (8 kHz, múltiplos de 160 muestras), llamado en la cola de la sesión.
    public var audioSink: (@Sendable ([Int16]) -> Void)?
    /// Configúrese antes de beginTX(); se lee en la cola de la sesión.
    public var txPolicy = DMRTXPolicy()
    /// Tiempo máximo de una transmisión (TOT) en segundos.
    public var timeoutSeconds: TimeInterval = 180
    /// 0.8.0: ranura cuyo audio se reproduce si las dos reciben a la vez. nil = automática (la primera que empieza
    /// conserva el audio hasta terminar). Las dos ranuras se siguen y se registran siempre por separado.
    public var audioSlotPreference: Int?

    private var hb: OpaquePointer?
    private var transport: DatagramTransport?
    private var timer: DispatchSourceTimer?
    private var rx: [Int: OpaquePointer] = [:]
    private var calls: [Int: DMRCall] = [:]
    private var audioSlot: Int?                   // ranura que tiene el audio (0.8.0)
    private var lastUpdateNs: [Int: UInt64] = [:]  // última rxUpdate periódica por ranura
    private var tx: OpaquePointer?
    private var txOn = false
    private var txStartedAt: Date?
    private var txStats = DMRTXStats()
    private var running = false

    public init(profile: DMRProfile,
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) }) {
        self.profile = profile
        self.makeTransport = makeTransport
        let s = AsyncStream.makeStream(of: DMREvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let hb { dmrhb_destroy(hb) }
        for (_, r) in rx { dmrv_rx_free(r) }
        if let tx { dmrv_tx_free(tx) }
        continuation.finish()
    }

    private func nowMs() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - clockOrigin) / 1_000_000 }
    private func emit(_ e: DMREvent) { continuation.yield(e) }

    // MARK: conexión

    /// Valida el perfil y arranca el inicio de sesión. La contraseña se copia al núcleo y no se conserva en Swift.
    public func connect(password: String) throws {
        let problems = profile.validate(passwordLength: password.utf8.count)
        guard problems.isEmpty else { throw DVBackendError.invalidArgument(problems.joined(separator: "; ")) }
        try queue.sync {
            teardown()
            let mode: Int32 = profile.optionsMode == .selfService ? 1 : profile.optionsMode == .local ? 2 : 0
            let slots = CChar(bitPattern: profile.options.radioMode.slotsChar.asciiValue ?? 52)
            var cfg = dmrhb_config()
            let callsign: String = profile.callsign.uppercased()
            let localOptions: String = profile.optionsMode == .local ? profile.options.optionsString : ""
            let rc = dmrhb_config_init(&cfg, callsign, profile.repeaterID, profile.colorCode, slots, mode, localOptions, "HP6ELA-DV-Native")
            guard rc == 0 else { throw DVBackendError.invalidArgument("configuración DMR no válida") }
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let h = dmrhb_create(&cfg, { c, d, n in
                guard let c, let d else { return -1 }
                Unmanaged<DMRSession>.fromOpaque(c).takeUnretainedValue().sendRaw(d, n)
                return 0
            }, { c, e in
                guard let c, let e else { return }
                Unmanaged<DMRSession>.fromOpaque(c).takeUnretainedValue().handle(e.pointee)
            }, ctx) else { throw DVBackendError.invalidArgument("configuración DMR no válida") }
            hb = h
            let ok = password.withCString { p in dmrhb_set_password(h, p, strlen(p)) }
            guard ok == 0 else { teardown(); throw DVBackendError.invalidArgument("contraseña no válida") }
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
            _ = dmrhb_start(h, nowMs())
        }
    }

    /// Desconexión manual: RPTCL y sin reconexión automática hasta un nuevo connect().
    public func disconnect() {
        queue.sync {
            if txOn { finishTX(reason: "desconexión manual", send: true) }
            if let hb { dmrhb_stop(hb, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    /// La red volvió (cambio de interfaz, reactivación): acorta la espera de reintento.
    public func networkRestored() { queue.async { [weak self] in guard let self, let hb = self.hb else { return }; dmrhb_network_restored(hb, self.nowMs()) } }

    private func teardown() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let hb { dmrhb_destroy(hb) }
        hb = nil
        for (_, r) in rx { dmrv_rx_free(r) }
        rx.removeAll(); calls.removeAll(); audioSlot = nil; lastUpdateNs.removeAll()
        if let tx { dmrv_tx_free(tx) }
        tx = nil; txOn = false; running = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let hb else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { dmrhb_handle_datagram(hb, b, data.count, now) }
        }
    }

    private func tick() {
        guard running, let hb else { return }
        dmrhb_tick(hb, nowMs())
        for (slot, r) in rx {
            var info = dmrv_rx_info()
            if dmrv_rx_idle(r, 20, &info) == 1 { closeCall(slot: slot, info: info) }
        }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s", send: true) }
    }

    private func stepName(_ st: dmrhb_state) -> String { String(cString: dmrhb_state_name(st)) }

    private func handle(_ e: dmrhb_event) {
        switch e.kind.rawValue {
        case DMRHB_EV_STATE.rawValue:
            let reason = String(cString: dmrhb_reason_name(e.reason))
            switch e.state.rawValue {
            case DMRHB_RUNNING.rawValue: emit(.link(.connected))
            case DMRHB_BACKOFF.rawValue:
                if txOn { finishTX(reason: "enlace perdido: \(reason)", send: false) }
                emit(.link(.retrying(afterMilliseconds: e.retry_ms, reason: reason)))
            case DMRHB_REFUSED.rawValue:
                if txOn { finishTX(reason: "enlace rechazado", send: false) }
                emit(.link(.refused(reason: reason)))
            case DMRHB_IDLE.rawValue: emit(.link(.idle))
            default: emit(.link(.connecting(step: stepName(e.state))))
            }
        case DMRHB_EV_OPTIONS_SENT.rawValue:
            emit(.optionsSent(mode: e.opt_mode.rawValue == 1 ? .selfService : .local, length: Int(e.options_len)))
        case DMRHB_EV_PONG.rawValue:
            emit(.rtt(e.rtt_ms))
        case DMRHB_EV_BEACON_REQUEST.rawValue:
            emit(.beaconRequest)
        case DMRHB_EV_DMRD.rawValue:
            if let p = e.dmrd { rxPacket(p) }
        default: break
        }
    }

    // MARK: recepción

    private static func call(from i: dmrv_rx_info) -> DMRCall {
        let src: String
        switch i.lc_source {
        case Int32(DMRV_LC_HEADER): src = "cabecera"
        case Int32(DMRV_LC_EMBEDDED): src = "LC embebido"
        case Int32(DMRV_LC_TERMINATOR): src = "terminador"
        default: src = "DMRD"
        }
        var c = DMRCall(src: i.src, dst: i.dst, slot: Int(i.slot), privateCall: i.private_call != 0, stream: i.stream, lcSource: src, start: Date())
        c.frames = i.frames; c.concealed = i.concealed; c.lost = i.lost; c.duplicates = i.duplicates; c.late = i.late
        c.fecErrors = i.fec_errors; c.terminated = i.terminated != 0
        return c
    }

    /// Estado del flujo según el núcleo, conservando lo que solo sabe Swift (inicio, estadística, RSSI, audio).
    private func merged(slot: Int, info: dmrv_rx_info) -> DMRCall {
        var c = Self.call(from: info)
        if let old = calls[slot], old.stream == c.stream {
            c.start = old.start; c.stats = old.stats; c.reportedRSSI = old.reportedRSSI; c.audible = old.audible
        }
        return c
    }

    /// Ranura que debe sonar ahora: la preferida si recibe; si no, la que ya tenía el audio; si no, esta.
    private func takesAudio(_ slot: Int) -> Bool {
        if let pref = audioSlotPreference, pref != slot, calls[pref] != nil { return false }
        if let owner = audioSlot, owner != slot, calls[owner] != nil, audioSlotPreference != slot { return false }
        audioSlot = slot
        return true
    }

    private func rxPacket(_ p: UnsafePointer<dmrd_packet>) {
        let slot = Int(p.pointee.slot)
        if txOn { return }                              // simplex: no se escucha mientras se transmite
        let arrival = DispatchTime.now().uptimeNanoseconds
        let r: OpaquePointer
        if let have = rx[slot] { r = have } else { guard let n = dmrv_rx_create() else { return }; rx[slot] = n; r = n }
        var info = dmrv_rx_info()
        var pcm = [Int16](repeating: 0, count: Int(DMRV_MAX_FRAMES) * Int(DMRV_FRAME_SAMPLES))
        let frames = pcm.withUnsafeMutableBufferPointer { dmrv_rx_packet(r, p, $0.baseAddress, &info) }
        let samples = Int(frames) * Int(DMRV_FRAME_SAMPLES)
        let rssi = RXMetrics.reportedRSSI(byte: Int(p.pointee.rssi))
        switch info.event {
        case Int32(DMRV_EV_START):
            if let old = calls[slot], old.stream != info.stream {
                // Nuevo flujo sin terminador del anterior (otro operador entra en la ranura): el anterior termina aquí,
                // para que su fila del historial no quede «en curso» (antes se sobrescribía sin rxEnd).
                calls[slot] = nil
                if audioSlot == slot { audioSlot = nil }
                emit(.rxEnd(old))
            }
            var c = Self.call(from: info)
            c.reportedRSSI = rssi
            calls[slot] = c
            c.audible = takesAudio(slot)
            calls[slot] = c
            lastUpdateNs[slot] = arrival
            emit(.rxStart(c))
        case Int32(DMRV_EV_END):
            if samples > 0, var c = calls[slot] {           // audio del último paquete antes de cerrar
                pcm.withUnsafeBufferPointer { c.stats.notePacket(samples: samples, arrivalNanoseconds: arrival, pcm: UnsafeBufferPointer(rebasing: $0[0..<samples])) }
                calls[slot] = c
            }
            closeCall(slot: slot, info: info)
        default:
            if info.stream != 0, calls[slot] != nil || info.event == Int32(DMRV_EV_UPDATE) {
                var c = merged(slot: slot, info: info)
                if let rssi { c.reportedRSSI = rssi }
                calls[slot] = c
            }
        }
        if info.event != Int32(DMRV_EV_END), var c = calls[slot] {
            if samples > 0 {
                pcm.withUnsafeBufferPointer { c.stats.notePacket(samples: samples, arrivalNanoseconds: arrival, pcm: UnsafeBufferPointer(rebasing: $0[0..<samples])) }
            }
            let audible = takesAudio(slot)
            c.audible = audible
            calls[slot] = c
            // rxUpdate: cuando el núcleo cambia el LC y, para la duración y las métricas en vivo, cada 500 ms por ranura.
            let periodic = arrival &- (lastUpdateNs[slot] ?? 0) >= 500_000_000
            if info.event == Int32(DMRV_EV_UPDATE) || periodic {
                lastUpdateNs[slot] = arrival
                emit(.rxUpdate(c))
            }
            if samples > 0, audible { audioSink?(Array(pcm[0..<samples])) }
        } else if info.event == Int32(DMRV_EV_END), samples > 0, audioSlot == nil || audioSlot == slot {
            audioSink?(Array(pcm[0..<samples]))
        }
    }

    private func closeCall(slot: Int, info: dmrv_rx_info) {
        var c = merged(slot: slot, info: info)
        if calls[slot] == nil { c.start = Date() }
        calls[slot] = nil
        lastUpdateNs[slot] = nil
        if audioSlot == slot { audioSlot = nil }
        emit(.rxEnd(c))
    }

    // MARK: transmisión

    /// Abre una transmisión hacia `tg` (o un ID en llamada privada) en la ranura del perfil.
    public func beginTX(tg: UInt32, privateCall: Bool = false) throws {
        try queue.sync {
            guard let hb, dmrhb_get_state(hb).rawValue == DMRHB_RUNNING.rawValue else { throw DVBackendError.invalidArgument("el enlace DMR no está conectado") }
            guard !txOn else { return }
            if let why = txPolicy.decision(host: profile.host) { throw DVBackendError.invalidArgument(why) }
            guard tg > 0, tg <= 16_777_215 else { throw DVBackendError.invalidArgument("destino no válido") }
            if tx == nil { tx = dmrv_tx_create() }
            guard let tx else { throw DVBackendError.invalidArgument("sin codificador") }
            dmrhb_set_tx_allowed(hb, 1)
            var out = [UInt8](repeating: 0, count: Int(DMRD_BYTES))
            let stream = UInt32.random(in: 1...UInt32.max)
            let n = out.withUnsafeMutableBufferPointer {
                dmrv_tx_start(tx, profile.dmrID, tg, privateCall ? 1 : 0, Int32(profile.slot), profile.colorCode, profile.repeaterID, stream, $0.baseAddress)
            }
            txOn = true; txStartedAt = Date()
            txStats = DMRTXStats()
            txStats.tg = tg; txStats.privateCall = privateCall; txStats.slot = profile.slot; txStats.started = txStartedAt
            if n > 0 { txStats.headerSent = out.withUnsafeBufferPointer { sendCounted($0.baseAddress, n) } }
            emit(.txStarted(tg: tg, privateCall: privateCall, slot: profile.slot))
            emit(.txProgress(txStats))
        }
    }

    /// Una trama de 160 muestras a 8 kHz (desde el micrófono). Se envía una ráfaga cada tres tramas.
    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(DMRV_FRAME_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let tx = self.tx else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }       // 0.4.3: ya no se descarta en silencio
            self.txStats.micFrames += 1
            var out = [UInt8](repeating: 0, count: Int(DMRD_BYTES))
            let n = frame.withUnsafeBufferPointer { f in out.withUnsafeMutableBufferPointer { dmrv_tx_pcm(tx, f.baseAddress, $0.baseAddress) } }
            self.txStats.encodedFrames += 1
            if n > 0 {
                self.txStats.voiceBursts += 1
                _ = out.withUnsafeBufferPointer { self.sendCounted($0.baseAddress, n) }
                self.emit(.txProgress(self.txStats))
            }
        }
    }

    /// Envía un DMRD por el núcleo y cuenta el resultado (cola de la sesión). Antes se ignoraba el código de retorno.
    private func sendCounted(_ p: UnsafePointer<UInt8>?, _ n: Int) -> Bool {
        guard let hb, let p else { txStats.sendErrors += 1; txStats.lastSendError = "sin sesión"; return false }
        let rc = dmrhb_send_dmrd(hb, p, n)
        if rc == 0 { txStats.dmrdSent += 1; return true }
        txStats.sendErrors += 1
        txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : "el enlace no está conectado (estado \(stepName(dmrhb_get_state(hb))))"
        return false
    }

    public func endTX(reason: String = "PTT liberado") {
        queue.async { [weak self] in self?.finishTX(reason: reason, send: true) }
    }

    private func finishTX(reason: String, send: Bool) {
        guard txOn, let tx else { return }
        var out = [UInt8](repeating: 0, count: 2 * Int(DMRD_BYTES))
        let k = out.withUnsafeMutableBufferPointer { dmrv_tx_finish(tx, $0.baseAddress) }
        if send {
            var allOK = k > 0
            for i in 0..<Int(k) {
                let ok = out.withUnsafeBufferPointer { sendCounted($0.baseAddress! + i * Int(DMRD_BYTES), Int(DMRD_BYTES)) }
                allOK = allOK && ok
            }
            if k == 2 { txStats.voiceBursts += 1 }          // la ráfaga incompleta se completa con silencio
            txStats.terminatorSent = allOK
        }
        if let hb { dmrhb_set_tx_allowed(hb, 0) }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(bursts: dmrv_tx_bursts(tx), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> DMRDiagnostics {
        queue.sync {
            guard let hb else { return DMRDiagnostics(state: "sin sesión") }
            var s = dmrhb_stats()
            dmrhb_get_stats(hb, &s)
            var d = DMRDiagnostics(state: stepName(dmrhb_get_state(hb)))
            d.datagramsIn = s.datagrams_in; d.datagramsOut = s.datagrams_out; d.dmrdIn = s.dmrd_in; d.dmrdOut = s.dmrd_out
            d.badDatagrams = s.bad_datagrams; d.logins = s.logins; d.naks = s.naks; d.pings = s.pings; d.pongs = s.pongs
            d.lastRTTMilliseconds = s.last_rtt_ms
            return d
        }
    }
}
