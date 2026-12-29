// SPDX-License-Identifier: GPL-3.0-or-later
// Autonomous D-STAR session (phase I) on the C core (Sources/CDVDSTAR): DExtra (XRF, 30001), DPlus (REF, 20001) and
// DCS (30051) links with the formats of ircDDBGateway, AMBE 2400 through the phase C engine. No DVSwitch, no external
// AMBE server, no AppKit (reusable on iOS). Interoperability checked in Lab/dstar against a real xlxd (byte-identical
// AMBE across the three protocols) and the vocoder against frames of a DVSI chip; real networks are tested by the
// operator.
//
// Linking never transmits. DPlus to a REF reflector first registers the callsign with auth.dstargateway.org (TCP, no
// password), as ircDDBGateway does; XLX reflectors reached over DPlus do not need it.
import CDVDSTAR
import DVBackend
import DVLocalBackend
import Foundation

public enum DStarProtocol: String, Codable, CaseIterable, Sendable {
    case dextra, dplus, dcs
    public var title: String { self == .dextra ? "DExtra" : self == .dplus ? "DPlus" : "DCS" }
    /// Reflector families reached by each protocol (as the Pi-Star host lists group them).
    public var prefixes: [String] { self == .dextra ? ["XRF", "XLX"] : self == .dplus ? ["REF", "XLX"] : ["DCS", "XLX"] }
    public var defaultPort: UInt16 { self == .dextra ? 30001 : self == .dplus ? 20001 : 30051 }
    var c: dstar_proto { self == .dextra ? DSTAR_DEXTRA : self == .dplus ? DSTAR_DPLUS : DSTAR_DCS }
}

public struct DStarProfile: Codable, Equatable, Sendable {
    public var callsign: String
    public var suffix: String               // 0–4 characters
    public var localModule: String          // own module letter in RPT1 (A–Z)
    public var proto: DStarProtocol
    public var reflector: String            // XRF757, REF001, DCS006, XLX299
    public var module: String               // reflector module (A–Z)
    public var host: String
    public var port: UInt16
    public var text: String                 // slow data message (up to 20 characters, optional)
    public var dplusRegistration: Bool      // DPlus to REF: register the callsign before linking

    public init(callsign: String, suffix: String = "", localModule: String = "B", proto: DStarProtocol, reflector: String,
                module: String, host: String, port: UInt16, text: String = "", dplusRegistration: Bool = true) {
        self.callsign = callsign; self.suffix = suffix; self.localModule = localModule; self.proto = proto
        self.reflector = reflector; self.module = module; self.host = host; self.port = port; self.text = text
        self.dplusRegistration = dplusRegistration
    }

    var call: String { callsign.trimmingCharacters(in: .whitespaces).uppercased() }

    public func validate() -> [String] {
        var p: [String] = []
        if call.isEmpty { p.append("indique el indicativo") }
        else if dstar_valid_callsign(call) == 0 { p.append("el indicativo D-STAR debe tener 3–7 letras y cifras") }
        if suffix.count > 4 || !suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }) { p.append("el sufijo admite 4 letras o cifras") }
        if localModule.count != 1 || dstar_valid_module(CChar(bitPattern: localModule.uppercased().utf8.first ?? 0)) == 0 { p.append("módulo local A–Z") }
        if dstar_valid_reflector(reflector.uppercased()) == 0 { p.append("elija un reflector (XRF, REF, DCS o XLX con 3 caracteres)") }
        else if !proto.prefixes.contains(String(reflector.uppercased().prefix(3))) { p.append("\(proto.title) enlaza con \(proto.prefixes.joined(separator: " o ")), no con \(reflector.uppercased().prefix(3))") }
        if module.count != 1 || dstar_valid_module(CChar(bitPattern: module.uppercased().utf8.first ?? 0)) == 0 { p.append("elija el módulo del reflector (A–Z)") }
        if host.isEmpty { p.append("el reflector no tiene dirección") }
        if port == 0 { p.append("puerto no válido") }
        if text.count > 20 { p.append("el mensaje admite 20 caracteres") }
        return p
    }
    public var destinationText: String { "\(reflector.uppercased()) \(module.uppercased()) · \(proto.title)" }
    public var needsDPlusRegistration: Bool { proto == .dplus && dplusRegistration && reflector.uppercased().hasPrefix("REF") }
}

public final class DStarSession: ReflectorVoiceSession, @unchecked Sendable {
    public let profile: DStarProfile
    public let events: AsyncStream<ReflectorEvent>
    private let continuation: AsyncStream<ReflectorEvent>.Continuation
    private let queue = DispatchQueue(label: "net.hp6ela.dstar.session", qos: .userInteractive)
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let register: @Sendable (String, @escaping @Sendable (Result<DPlusRegistration, Error>) -> Void) -> Void
    private let clockOrigin = DispatchTime.now().uptimeNanoseconds

    public var audioSink: (@Sendable ([Int16]) -> Void)?
    public var timeoutSeconds: TimeInterval = 180
    public var txAllowedByPolicy = false
    public var destinationText: String { profile.destinationText }
    /// Result of the last DPlus registration (for the diagnostics).
    public private(set) var registration: String = "—"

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
    private var generation = 0
    private static let maxSamples = (Int(DSV_MAX_LOST) + 1) * Int(DSV_FRAME_SAMPLES)
    private static let packetCap = Int(DSTAR_MAX_PACKET)

    public init(profile: DStarProfile,
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) },
                register: @escaping @Sendable (String, @escaping @Sendable (Result<DPlusRegistration, Error>) -> Void) -> Void = { DPlusAuthenticator.register(callsign: $0, completion: $1) }) {
        self.profile = profile
        self.makeTransport = makeTransport
        self.register = register
        let s = AsyncStream.makeStream(of: ReflectorEvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let link { dsl_free(link) }
        if let rx { dsv_rx_free(rx) }
        if let tx { dsv_tx_free(tx) }
        continuation.finish()
    }

    private func nowMs() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - clockOrigin) / 1_000_000 }
    private func emit(_ e: ReflectorEvent) { continuation.yield(e) }
    private static func ch(_ s: String) -> CChar { CChar(bitPattern: s.uppercased().utf8.first ?? 0x20) }

    // MARK: link

    public func connect() throws {
        let problems = profile.validate()
        guard problems.isEmpty else { throw DVBackendError.invalidArgument(problems.joined(separator: "; ")) }
        try queue.sync {
            teardown()
            generation += 1
            var cfg = dsl_config()
            guard dsl_config_init(&cfg, profile.proto.c, profile.call, Self.ch(profile.localModule), profile.reflector.uppercased(),
                                  Self.ch(profile.module)) == 1 else { throw DVBackendError.invalidArgument("configuración D-STAR no válida") }
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let l = dsl_create(&cfg, { c, d, n in
                guard let c, let d else { return -1 }
                Unmanaged<DStarSession>.fromOpaque(c).takeUnretainedValue().sendRaw(d, n)
                return 0
            }, { c, e in
                guard let c, let e else { return }
                Unmanaged<DStarSession>.fromOpaque(c).takeUnretainedValue().handle(e.pointee)
            }, ctx) else { throw DVBackendError.invalidArgument("configuración D-STAR no válida") }
            link = l
            rx = dsv_rx_create()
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
            if profile.needsDPlusRegistration {
                emit(.link(.linking))
                registration = "en curso"
                let gen = generation
                register(profile.call) { [weak self] result in
                    self?.queue.async {
                        guard let self, self.generation == gen, self.running, let l = self.link else { return }
                        switch result {
                        case .success(let r):
                            self.registration = "registrado (\(r.activeReflectors) REF activos en la respuesta)"
                        case .failure(let e):
                            // REF will probably refuse the login; its answer (or silence) is reported by the link.
                            self.registration = "falló: \(e.localizedDescription)"
                            self.emit(.failure("Registro DPlus en auth.dstargateway.org no completado: \(e.localizedDescription). Se intenta enlazar igualmente."))
                        }
                        dsl_start(l, self.nowMs())
                    }
                }
            } else {
                dsl_start(l, nowMs())
            }
        }
    }

    public func disconnect() {
        queue.sync {
            if txOn { finishTX(reason: "desconexión manual", send: true) }
            if let link { dsl_stop(link, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    public func networkRestored() { queue.async { [weak self] in guard let self, let l = self.link else { return }; dsl_network_restored(l, self.nowMs()) } }

    private func teardown() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let link { dsl_free(link) }
        link = nil
        if let rx { dsv_rx_free(rx) }
        rx = nil; call = nil
        if let tx { dsv_tx_free(tx) }
        tx = nil; txOn = false; running = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let link else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { dsl_handle(link, b, data.count, now) }
        }
    }

    private func tick() {
        guard running, let link else { return }
        let now = nowMs()
        dsl_tick(link, now)
        if let rx {
            var info = dsv_rx_info()
            if dsv_rx_idle(rx, UInt32(clamping: now &- lastPacketMs), 1500, &info) == 1 { closeCall(info) }
        }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s", send: true) }
    }

    private func handle(_ e: dsl_event) {
        if e.kind == 1 {
            let reason = String(cString: dsl_reason_name(e.reason))
            switch e.state.rawValue {
            case DSL_LINKED.rawValue:
                emit(.link(.linked(reflector: "\(profile.reflector.uppercased()) \(profile.module.uppercased())")))
            case DSL_BACKOFF.rawValue:
                if txOn { finishTX(reason: "enlace perdido: \(reason)", send: false) }
                emit(.link(.retrying(afterMilliseconds: e.retry_ms, reason: reason)))
            case DSL_LINKING.rawValue: emit(.link(.linking))
            default:
                if e.reason.rawValue == DSL_R_REFUSED.rawValue {
                    emit(.failure("\(profile.reflector.uppercased()) rechazó el enlace (\(profile.proto.title))"
                                  + (profile.proto == .dplus ? ": el indicativo debe estar registrado en el sistema D-STAR (registro DPlus: \(registration))." : ".")))
                }
                emit(.link(.idle))
            }
        } else if e.kind == 2, let p = e.packet {
            rxPacket(p)
        }
    }

    // MARK: reception

    static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    static func fields(_ i: dsv_rx_info) -> DStarCallFields {
        let h = i.header
        return DStarCallFields(mycall: trimmed(dvCString(h.my)), suffix: trimmed(dvCString(h.suffix)), urcall: trimmed(dvCString(h.ur)),
                               rpt1: trimmed(dvCString(h.rpt1)), rpt2: trimmed(dvCString(h.rpt2)), text: trimmed(dvCString(i.text)),
                               gps: trimmed(dvCString(i.gps)), lateEntry: i.late_entry != 0, headerFromSlowData: i.header_from_slow_data != 0,
                               crcOK: h.crc_ok != 0, hasHeader: i.has_header != 0)
    }

    private func makeCall(_ i: dsv_rx_info) -> ReflectorCall {
        let f = Self.fields(i)
        let src = f.hasHeader ? (f.mycall.isEmpty ? "?" : f.mycall) : "?"
        var detail = "AMBE 2400"
        if f.lateEntry { detail += f.hasHeader ? (f.headerFromSlowData ? " · entrada tardía (cabecera de los datos lentos)" : " · entrada tardía") : " · entrada tardía (sin cabecera aún)" }
        if !f.text.isEmpty { detail += " · «\(f.text)»" }
        var c = ReflectorCall(source: src, destination: f.hasHeader && !f.rpt2.isEmpty ? f.rpt2 : "\(profile.reflector.uppercased()) \(profile.module.uppercased())",
                              detail: detail)
        c.frames = i.frames; c.concealed = i.concealed; c.lost = i.lost; c.duplicates = i.duplicates
        c.outOfOrder = i.out_of_order; c.fecErrors = i.fec_errors; c.badFrames = i.bad_frames
        c.errors = i.header_crc_errors
        c.terminated = i.terminated != 0
        c.dstar = f
        return c
    }

    private func rxPacket(_ p: UnsafePointer<dsn_packet>) {
        guard let rx else { return }
        if txOn { return }
        lastPacketMs = nowMs()
        var info = dsv_rx_info(), ended = dsv_rx_info()
        var pcm = [Int16](repeating: 0, count: Self.maxSamples)
        let n = pcm.withUnsafeMutableBufferPointer { dsv_rx_packet(rx, p, $0.baseAddress, &info, &ended) }
        if ended.event.rawValue == DSV_EV_END.rawValue { closeCall(ended) }
        switch info.event.rawValue {
        case DSV_EV_START.rawValue:
            var c = makeCall(info); c.start = Date(); call = c; emit(.rxStart(c))
        case DSV_EV_END.rawValue:
            closeCall(info)
        case DSV_EV_UPDATE.rawValue:
            // header learned late (slow data): refresh the call shown
            var c = makeCall(info); c.start = call?.start ?? Date(); call = c; emit(.rxStart(c))
        default:
            if var c = call { let start = c.start; c = makeCall(info); c.start = start; call = c }
        }
        if n > 0 { audioSink?(Array(pcm[0..<Int(n)])) }
    }

    private func closeCall(_ info: dsv_rx_info) {
        var c = makeCall(info)
        c.start = call?.start ?? Date()
        call = nil
        emit(.rxEnd(c))
    }

    // MARK: transmission

    public func beginTX() throws {
        try queue.sync {
            guard let link, dsl_get_state(link).rawValue == DSL_LINKED.rawValue else { throw DVBackendError.invalidArgument("sin enlace con el reflector D-STAR") }
            guard !txOn else { return }
            guard txAllowedByPolicy else { throw DVBackendError.invalidArgument("solo recepción") }
            guard rx.map({ dsv_rx_active($0) == 0 }) ?? true else { throw DVBackendError.invalidArgument("hay una recepción en curso") }
            if tx == nil { tx = dsv_tx_create() }
            guard let tx else { throw DVBackendError.invalidArgument("sin codificador AMBE") }
            var h = dstar_header()
            dstar_header_make(&h, profile.call, profile.suffix.uppercased(), Self.ch(profile.localModule), profile.reflector.uppercased(), Self.ch(profile.module))
            var sid = [UInt8](repeating: 0, count: 2)
            repeat { sid = [UInt8.random(in: 0...255), UInt8.random(in: 0...255)] } while sid == [0, 0]
            dsl_set_tx_allowed(link, 1)
            dsv_tx_start(tx, profile.proto.c, sid, &h, profile.text)
            txOn = true; txStartedAt = Date()
            txStats = ReflectorTXStats()
            txStats.destination = profile.destinationText; txStats.started = txStartedAt
            var out = [UInt8](repeating: 0, count: Self.packetCap)
            let n = out.withUnsafeMutableBufferPointer { dsv_tx_header(tx, $0.baseAddress, Self.packetCap) }
            // DCS carries the header in every voice packet
            txStats.headerSent = n == 0 ? true : out.withUnsafeBufferPointer { sendCounted($0.baseAddress, n) }
            emit(.txStarted(destination: profile.destinationText))
            emit(.txProgress(txStats))
        }
    }

    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(DSV_FRAME_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let tx = self.tx else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }
            self.txStats.micFrames += 1
            var out = [UInt8](repeating: 0, count: Self.packetCap)
            let n = frame.withUnsafeBufferPointer { f in out.withUnsafeMutableBufferPointer { dsv_tx_pcm(tx, f.baseAddress, $0.baseAddress, Self.packetCap) } }
            self.txStats.encodedFrames = UInt64(dsv_tx_frames(tx))
            if n > 0 {
                _ = out.withUnsafeBufferPointer { self.sendCounted($0.baseAddress, n) }
                if self.txStats.micFrames % 5 == 0 { self.emit(.txProgress(self.txStats)) }
            } else {
                self.txStats.rejectedFrames += 1
            }
        }
    }

    private func sendCounted(_ p: UnsafePointer<UInt8>?, _ n: Int) -> Bool {
        guard let link, let p else { txStats.sendErrors += 1; txStats.lastSendError = "sin sesión"; return false }
        let rc = dsl_send_data(link, p, n)
        if rc == 0 { txStats.packetsSent += 1; return true }
        txStats.sendErrors += 1
        txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : "sin enlace con el reflector"
        return false
    }

    public func endTX(reason: String = "PTT soltado") { queue.async { [weak self] in self?.finishTX(reason: reason, send: true) } }

    private func finishTX(reason: String, send: Bool) {
        guard txOn, let tx else { return }
        var out = [UInt8](repeating: 0, count: Self.packetCap)
        let n = out.withUnsafeMutableBufferPointer { dsv_tx_finish(tx, $0.baseAddress, Self.packetCap) }
        if send { txStats.terminatorSent = n > 0 && out.withUnsafeBufferPointer { sendCounted($0.baseAddress, n) } }
        txStats.encodedFrames = UInt64(dsv_tx_frames(tx))
        if let link { dsl_set_tx_allowed(link, 0) }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(packets: dsv_tx_frames(tx), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> ReflectorDiagnostics {
        queue.sync {
            guard let link else { return ReflectorDiagnostics(state: "sin sesión") }
            var s = dsl_stats()
            dsl_get_stats(link, &s)
            var d = ReflectorDiagnostics(state: String(cString: dsl_state_name(dsl_get_state(link))))
            d.polls = s.keepalives_out; d.replies = s.keepalives_in; d.dataIn = s.data_in; d.dataOut = s.data_out
            d.otherIn = s.other_in + s.other_module; d.links = s.links; d.losses = s.losses; d.rttMilliseconds = s.link_rtt_ms
            return d
        }
    }

    /// Extra lines for the copied diagnostics (no credentials: the callsign is public).
    public func diagnosticsExtra() -> String {
        queue.sync {
            var s = dsl_stats()
            if let link { dsl_get_stats(link, &s) }
            return "protocolo \(profile.proto.title) · reflector \(profile.reflector.uppercased()) \(profile.module.uppercased()) · \(profile.host):\(profile.port)\n"
                + "RPT1 \(profile.call) \(profile.localModule.uppercased()) · sufijo «\(profile.suffix)» · mensaje «\(profile.text)»\n"
                + "registro DPlus: \(profile.needsDPlusRegistration ? registration : "no aplica")\n"
                + "aceptación del enlace \(s.link_rtt_ms) ms · rechazos \(s.refused) · paquetes de otro módulo \(s.other_module)"
        }
    }
}
