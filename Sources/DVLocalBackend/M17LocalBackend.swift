// SPDX-License-Identifier: GPL-3.0-or-later
// Backend autónomo M17: núcleo C CDVProto (sesión de reflector) + Codec 2 (CDVCodec) + UDP Network.framework.
// Todo el estado se serializa en `queue`; el núcleo C no es reentrante.
import Foundation
import Security
import DVBackend
import CDVProto
import CDVCodec

/// Política de TX local. Por defecto no se transmite: hace falta habilitarla expresamente.
public struct M17TXPolicy: Equatable, Sendable {
    /// Laboratorio: permite TX solo hacia direcciones de bucle local o privadas (127/8, 10/8, 172.16/12, 192.168/16, ::1, fc00::/7).
    public var allowLabHosts: Bool
    /// Red pública: requiere autorización expresa del operador (tercer nivel de habilitación).
    public var authorizedPublicTX: Bool
    public var codec: Int   // 3200 o 1600
    /// 0.5.0: TOT en segundos (30–600; 180 por defecto). Se aplica al abrir la sesión.
    public var totSeconds: Int
    public init(allowLabHosts: Bool = false, authorizedPublicTX: Bool = false, codec: Int = 3200, totSeconds: Int = 180) {
        self.allowLabHosts = allowLabHosts; self.authorizedPublicTX = authorizedPublicTX; self.codec = codec
        self.totSeconds = min(max(totSeconds, 30), 600)
    }
    public static func isLabHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" { return true }
        if h.contains(":") {   // solo literales IPv6: ::1 y ULA fc00::/7 (fcxx:/fdxx:)
            let first = h.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return h == "::1" || (first.count == 4 && (first.hasPrefix("fc") || first.hasPrefix("fd")))
        }
        let p = h.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 127 || p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }
    public func decision(host: String) -> String? {
        if M17TXPolicy.isLabHost(host) { return allowLabHosts ? nil : "TX de laboratorio no habilitada" }
        return authorizedPublicTX ? nil : "TX hacia reflectores públicos no autorizada por el operador"
    }
}

public final class M17LocalBackend: DVBackend, @unchecked Sendable {
    public let kind: DVBackendKind = .autonomous
    public let proto: DVProtocol = .m17
    public let events: AsyncStream<DVBackendEvent>
    private let continuation: AsyncStream<DVBackendEvent>.Continuation

    private let queue = DispatchQueue(label: "hp6ela.m17.backend", qos: .userInteractive)
    private let nowMs: @Sendable () -> UInt64
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let autoTick: Bool
    /// Configúrese antes de connect(); se lee en `queue`.
    public var txPolicy: M17TXPolicy
    /// Destino directo del audio RX decodificado (PCM 8 kHz, 320 muestras cada 40 ms), llamado en la cola del
    /// backend. Si es nil, el audio se entrega como eventos `.rxAudio` (pruebas). Configúrese antes de connect().
    public var audioSink: (@Sendable (UInt16, [Int16]) -> Void)?

    private let session = UnsafeMutablePointer<m17s>.allocate(capacity: 1)
    private var sessionReady = false
    private var transport: DatagramTransport?
    private var timer: DispatchSourceTimer?
    private var target: DVTarget?
    private var tickCount: UInt64 = 0

    // RX
    private var decoder: OpaquePointer?
    private var jitter = JitterBuffer<[UInt8]>(targetDepth: 3, maxDepth: 25)
    private var rxSID: UInt16 = 0
    // TX
    private var encoder: OpaquePointer?
    private var pcmAccum: [Int16] = []
    private var txQueue: [[UInt8]] = []
    private var txEnding = false
    private var lastTXSend: UInt64 = 0
    public static let txQueueMax = 5        // 200 ms: se descartan las tramas más antiguas si el micrófono se adelanta

    public init(txPolicy: M17TXPolicy = M17TXPolicy(),
                nowMs: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds / 1_000_000 },
                autoTick: Bool = true,
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) }) {
        self.txPolicy = txPolicy; self.nowMs = nowMs; self.autoTick = autoTick; self.makeTransport = makeTransport
        let s = AsyncStream.makeStream(of: DVBackendEvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let d = decoder { m17v_destroy(d) }
        if let e = encoder { m17v_destroy(e) }
        session.deallocate()
        continuation.finish()
    }

    // MARK: DVBackend

    public func connect(_ target: DVTarget, callsign: String) async throws {
        try await onQueue {
            guard let mod = target.module.asciiValue, (65...90).contains(mod) else { throw DVBackendError.invalidArgument("módulo") }
            if self.sessionReady, self.session.pointee.state != M17S_IDLE, self.session.pointee.state != M17S_REFUSED {
                throw DVBackendError.invalidArgument("ya hay una sesión M17 abierta")
            }
            var cfg = m17s_config(); m17s_default_config(&cfg)
            cfg.tot_ms = .init(self.txPolicy.totSeconds * 1000)
            var cb = m17s_callbacks()
            cb.ctx = Unmanaged.passUnretained(self).toOpaque()
            cb.send = { ctx, buf, len in
                guard let ctx, let buf else { return }
                Unmanaged<M17LocalBackend>.fromOpaque(ctx).takeUnretainedValue().transport?.send(Data(bytes: buf, count: len))
            }
            cb.event = { ctx, ev in
                guard let ctx, let ev else { return }
                Unmanaged<M17LocalBackend>.fromOpaque(ctx).takeUnretainedValue().handle(ev.pointee)
            }
            let st = m17s_init(self.session, &cfg, &cb, callsign.uppercased(), CChar(mod), target.listenOnly ? 1 : 0)
            guard st == M17S_OK else { throw DVBackendError.invalidArgument("indicativo no codificable en M17") }
            self.sessionReady = true
            self.transport?.cancel()
            try self.attachTransport(for: target)
            m17s_connect(self.session, self.nowMs())
            self.startTimer()
        }
    }

    /// Fuera de cualquier cierre: las capturas débiles no chocan con la captura fuerte del cierre de `onQueue`.
    private func attachTransport(for target: DVTarget) throws {
        let t = try makeTransport(target.host, target.port)
        transport = t
        self.target = target
        t.start(queue: queue, onDatagram: { [weak self] data in self?.input(data) },
                onFailure: { [weak self] msg in self?.continuation.yield(.warning(msg)) })
    }

    public func disconnect() async {
        await onQueueVoid {
            guard self.sessionReady else { return }
            self.dropTX()
            m17s_disconnect(self.session, self.nowMs())
        }
    }

    public func beginTX() async throws {
        try await onQueue {
            guard let target = self.target, self.sessionReady else { throw DVBackendError.notLinked }
            if let why = self.txPolicy.decision(host: target.host) { throw DVBackendError.txNotAuthorized(why) }
            guard self.encoder == nil else { throw DVBackendError.txBusy }
            let rate = self.txPolicy.codec == 1600 ? M17V_1600 : M17V_3200
            var sid: UInt16 = 0
            while sid == 0 { _ = SecRandomCopyBytes(kSecRandomDefault, 2, &sid) }
            let payload = rate == M17V_1600 ? M17_PAYLOAD_C2_1600 : M17_PAYLOAD_C2_3200
            self.continuation.yield(.tx(.requested))
            let st = m17s_tx_begin(self.session, self.nowMs(), target.transmitDestination, payload, sid, 0)
            switch st {
            case M17S_OK: break
            case M17S_ERR_LISTEN_ONLY: throw DVBackendError.listenOnly
            case M17S_ERR_TX_BUSY: throw DVBackendError.txBusy
            case M17S_ERR_RX_BUSY: throw DVBackendError.channelBusy
            case M17S_ERR_STATE: throw DVBackendError.notLinked
            default: throw DVBackendError.invalidArgument("destino \(target.transmitDestination)")
            }
            guard let enc = m17v_create(rate) else { _ = m17s_tx_end(self.session, self.nowMs(), nil); throw DVBackendError.unavailable("Codec 2") }
            self.encoder = enc; self.pcmAccum.removeAll(keepingCapacity: true); self.txQueue.removeAll(); self.txEnding = false
            self.lastTXSend = 0
        }
    }

    public func sendPCM(_ samples: [Int16]) async {
        await onQueueVoid { self.appendPCM(samples) }
    }

    /// Solo en `queue`.
    private func appendPCM(_ samples: [Int16]) {
        guard let enc = encoder, !txEnding else { return }
        pcmAccum.append(contentsOf: samples)
        while pcmAccum.count >= Int(M17V_SAMPLES) {
            var pay = [UInt8](repeating: 0, count: Int(M17V_PAYLOAD))
            let frame = Array(pcmAccum.prefix(Int(M17V_SAMPLES)))
            pcmAccum.removeFirst(Int(M17V_SAMPLES))
            frame.withUnsafeBufferPointer { p in pay.withUnsafeMutableBufferPointer { o in _ = m17v_encode(enc, p.baseAddress, o.baseAddress) } }
            txQueue.append(pay)
            if txQueue.count > M17LocalBackend.txQueueMax { txQueue.removeFirst() }
        }
    }

    /// Variante sin espera para el hilo de captura del micrófono (20 ms): encola en la cola del backend.
    public func submitPCM(_ samples: [Int16]) {
        queue.async { [weak self] in self?.appendPCM(samples) }
    }

    /// Diagnóstico: datagramas descartados por el analizador y estado del núcleo.
    public func diagnostics() async -> (badDatagrams: UInt32, state: String) {
        await withCheckedContinuation { k in
            queue.async {
                guard self.sessionReady else { k.resume(returning: (0, "inactivo")); return }
                k.resume(returning: (self.session.pointee.bad_datagrams, String(cString: m17s_state_text(self.session.pointee.state))))
            }
        }
    }

    public func endTX() async {
        await onQueueVoid { if self.encoder != nil { self.txEnding = true } }
    }

    public func suspend() async {
        await onQueueVoid {
            guard self.sessionReady else { return }
            self.dropTX()
            m17s_disconnect(self.session, self.nowMs())
        }
    }

    // MARK: pruebas

    /// Avance manual del reloj (con `autoTick: false`).
    public func tickForTesting() async { await onQueueVoid { self.tick() } }
    public func inputForTesting(_ data: Data) async { await onQueueVoid { self.input(data) } }

    // MARK: interno (en `queue`)

    private func onQueue<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { k in queue.async { k.resume(with: Result { try body() }) } }
    }
    private func onQueueVoid(_ body: @escaping () -> Void) async {
        await withCheckedContinuation { k in queue.async { body(); k.resume() } }
    }

    private func startTimer() {
        guard autoTick, timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func input(_ data: Data) {
        guard sessionReady else { return }
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { m17s_input(session, nowMs(), b, data.count) }
        }
    }

    private func tick() {
        guard sessionReady else { return }
        let now = nowMs()
        tickCount &+= 1
        m17s_tick(session, now)
        // TX con ritmo de 40 ms gobernado por este reloj, no por la interfaz.
        if encoder != nil, now &- lastTXSend >= 40 || lastTXSend == 0 {
            if let pay = txQueue.first {
                txQueue.removeFirst()
                let st = pay.withUnsafeBufferPointer { m17s_tx_frame(session, now, $0.baseAddress) }
                lastTXSend = now
                if st != M17S_OK { dropTX() }
            } else if txEnding {
                var tail = [UInt8](repeating: 0, count: Int(M17V_PAYLOAD))
                if let enc = encoder {
                    var pcm = pcmAccum + [Int16](repeating: 0, count: max(0, Int(M17V_SAMPLES) - pcmAccum.count))
                    pcm = Array(pcm.prefix(Int(M17V_SAMPLES)))
                    pcm.withUnsafeBufferPointer { p in tail.withUnsafeMutableBufferPointer { o in _ = m17v_encode(enc, p.baseAddress, o.baseAddress) } }
                }
                _ = tail.withUnsafeBufferPointer { m17s_tx_end(session, now, $0.baseAddress) }
                dropTX()
            }
        }
        // RX: una trama de 40 ms cada dos ticks.
        if tickCount % 2 == 0, let out = jitter.pop() {
            switch out {
            case .frame(let pay): decodeAndYield(pay)
            case .missing: deliver([Int16](repeating: 0, count: Int(M17V_SAMPLES)))
            }
        }
    }

    private func dropTX() {
        if let e = encoder { m17v_destroy(e) }
        encoder = nil; txQueue.removeAll(); pcmAccum.removeAll(); txEnding = false
    }

    private func decodeAndYield(_ pay: [UInt8]) {
        guard let d = decoder else { return }
        var pcm = [Int16](repeating: 0, count: Int(M17V_SAMPLES))
        pay.withUnsafeBufferPointer { p in pcm.withUnsafeMutableBufferPointer { o in _ = m17v_decode(d, p.baseAddress, o.baseAddress) } }
        deliver(pcm)
    }

    private func deliver(_ pcm: [Int16]) {
        if let sink = audioSink { sink(rxSID, pcm) } else { continuation.yield(.rxAudio(streamID: rxSID, samples: pcm)) }
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Llamado de forma síncrona por el núcleo C (desde `queue`). No llama de vuelta a m17s_*.
    private func handle(_ e: m17s_event) {
        switch e.kind {
        case M17E_STATE:
            let reason = String(cString: m17s_reason_text(e.reason))
            let ls: DVLinkState
            switch e.state {
            case M17S_CONNECTING: ls = .connecting
            case M17S_LINKED: ls = .linked
            case M17S_BACKOFF: ls = .retrying(afterMilliseconds: session.pointee.backoff_ms, reason: reason)
            case M17S_REFUSED: ls = .refused(reason: reason)
            case M17S_DISCONNECTING: ls = .disconnecting
            default: ls = .idle
            }
            continuation.yield(.link(ls))
            if e.state == M17S_IDLE { timer?.cancel(); timer = nil; transport?.cancel(); transport = nil }
        case M17E_RX_START:
            if let d = decoder { m17v_destroy(d); decoder = nil }
            _ = jitter.flush()
            rxSID = e.sid
            let enc = e.type.encrypted != 0
            let is1600 = e.type.payload == M17_PAYLOAD_C2_1600
            let isVoice = is1600 || e.type.payload == M17_PAYLOAD_C2_3200
            if isVoice && !enc { decoder = m17v_create(is1600 ? M17V_1600 : M17V_3200) }
            continuation.yield(.rxStart(DVRXStreamInfo(streamID: e.sid, source: Self.text(e.src), destination: Self.text(e.dst),
                                                       codec: is1600 ? "Codec2 1600" : (isVoice ? "Codec2 3200" : "datos"), encrypted: enc)))
            if enc { continuation.yield(.warning("Flujo cifrado o aleatorizado: no se reproduce.")) }
        case M17E_RX_VOICE:
            guard decoder != nil, let p = e.payload else { return }
            jitter.push(seq: Int(e.fn), Array(UnsafeBufferPointer(start: p, count: Int(M17_PAYLOAD_LEN))))
        case M17E_RX_END:
            for pay in jitter.flush() { decodeAndYield(pay) }
            if let d = decoder { m17v_destroy(d); decoder = nil }
            continuation.yield(.rxEnd(streamID: e.sid, stats: DVRXStreamStats(frames: e.frames, lost: e.lost, duplicates: e.duplicates,
                                                                               late: e.late, endedByFlag: e.rx_end == M17RX_END_FLAG)))
        case M17E_TX_START:
            continuation.yield(.tx(.localActive(streamID: e.sid)))
        case M17E_TX_END:
            let r: DVTXEndReason
            switch e.tx_end {
            case M17TX_END_TOT: r = .timeout
            case M17TX_END_LINK: r = .linkLost
            case M17TX_END_DISCONNECT: r = .disconnected
            default: r = .released
            }
            dropTX()   // solo estado Swift; no vuelve a llamar al núcleo C
            continuation.yield(.tx(.ended(r)))
        case M17E_KEEPALIVE:
            continuation.yield(.keepalive)
        default:
            break
        }
    }
}
