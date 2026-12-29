// SPDX-License-Identifier: GPL-3.0-or-later
// Autonomous AllStarLink session (phase G): a node-less IAX2 call from this app to a node, on the C core
// (Sources/CDVIAX). Sequence on connect: address (DNS SRV for public nodes) → credentials (a fresh ASL002 token, or the
// IAX Direct secret from the Keychain) → IAX2 NEW/AUTHREQ(MD5)/ACCEPT/ANSWER. Voice is G.711 µ-law at 8 kHz in 20 ms
// frames. PTT sends RADIO_KEY, the voice, then RADIO_UNKEY (how app_rpt keys an incoming link in Rpt(…,X) mode);
// remote RX is framed by the node's RADIO_KEY/RADIO_UNKEY, or by audio and 1.5 s of silence when a node sends none.
// Connecting never transmits; TX needs the link up, policy permission and an explicit beginTX(). No AppKit.
import CDVIAX
import DVBackend
import DVLocalBackend
import Foundation

/// A finished call whose socket stays open briefly so the HANGUP reaches the node.
/// Where a failed AllStarLink connection stopped (0.7.2 diagnostics).
public enum AllStarFailureStage: String, Sendable, Equatable {
    /// api.allstarlink.org: the ASL002 token could not be obtained (password, HTTP 429, transport, Keychain).
    case apiAuthentication = "API ASL002"
    /// IAX2 call setup without an answer from the node: no reply, or a reply that stopped before ACCEPT/ANSWER.
    case iaxNegotiation = "negociación IAX2"
    /// The node refused the call: REJECT (with its cause), or HANGUP before or right after answering.
    case nodeRejection = "rechazo del nodo"
    /// An established link was lost.
    case linkLoss = "enlace perdido"
}

private final class PendingClose: @unchecked Sendable {
    let call: OpaquePointer
    let transport: DatagramTransport?
    init(call: OpaquePointer, transport: DatagramTransport?) { self.call = call; self.transport = transport }
    func close() { transport?.cancel(); iaxc_free(call) }
}

public final class IAXSession: ReflectorVoiceSession, @unchecked Sendable {
    public typealias TokenProvider = @Sendable () async throws -> String
    public typealias SecretProvider = @Sendable () throws -> String?
    public typealias Resolver = @Sendable (AllStarProfile) async -> NodeAddress

    public let profile: AllStarProfile
    public let events: AsyncStream<ReflectorEvent>
    private let continuation: AsyncStream<ReflectorEvent>.Continuation
    private let queue = DispatchQueue(label: "net.hp6ela.allstar.session", qos: .userInteractive)
    private let makeTransport: @Sendable (String, UInt16) throws -> DatagramTransport
    private let tokenProvider: TokenProvider?
    private let secretProvider: SecretProvider?
    private let resolver: Resolver
    private let clockOrigin = DispatchTime.now().uptimeNanoseconds

    public var audioSink: (@Sendable ([Int16]) -> Void)?
    public var timeoutSeconds: TimeInterval = 180
    public var txAllowedByPolicy = false
    /// Call setup limit handed to the core (NEW → ANSWER). 15 s, as before 0.7.2; tests use a shorter value.
    public var setupTimeoutMilliseconds: UInt32 = 15_000
    public var destinationText: String { profile.destinationText }

    private var call: OpaquePointer?
    private var transport: DatagramTransport?
    private var timer: DispatchSourceTimer?
    private var generation = 0
    private var wanted = false
    private var wasUp = false
    private var upAtMs: UInt64 = 0
    private var retries = 0
    private var rxCall: ReflectorCall?
    private var rxPeak: Int32 = 0
    private var rxKeyed = false
    private var lastAudioMs: UInt64 = 0
    private var txOn = false
    private var txStartedAt: Date?
    private var txStats = ReflectorTXStats()
    private var links: UInt64 = 0, losses: UInt64 = 0
    /// Diagnostics (no secrets): resolved address, last node text, last end cause.
    public private(set) var resolvedAddress: NodeAddress?
    public private(set) var lastText: String?
    public private(set) var lastEnd: String?
    /// ASL002 API stage of the last attempt ("token obtenido" or the error), never the token itself.
    public private(set) var apiStatus: String?
    /// IAX2 setup milestones of the last call (IAXC_M_*) and where the last failure stopped.
    public private(set) var lastMilestones: UInt32 = 0
    public private(set) var lastFailureStage: AllStarFailureStage?

    public static let maxRetries = 10

    public init(profile: AllStarProfile, tokenProvider: TokenProvider? = nil, secretProvider: SecretProvider? = nil,
                resolver: @escaping Resolver = { await NodeResolver.resolve($0) },
                makeTransport: @escaping @Sendable (String, UInt16) throws -> DatagramTransport = { try NWUDPTransport(host: $0, port: $1) }) {
        self.profile = profile
        self.tokenProvider = tokenProvider
        self.secretProvider = secretProvider
        self.resolver = resolver
        self.makeTransport = makeTransport
        let s = AsyncStream.makeStream(of: ReflectorEvent.self, bufferingPolicy: .bufferingNewest(512))
        events = s.stream
        continuation = s.continuation
    }

    deinit {
        timer?.cancel()
        transport?.cancel()
        if let call { iaxc_free(call) }
        continuation.finish()
    }

    private func nowMs() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - clockOrigin) / 1_000_000 }
    private func emit(_ e: ReflectorEvent) { continuation.yield(e) }

    // MARK: link

    public func connect() throws {
        let problems = profile.validate()
        guard problems.isEmpty else { throw DVBackendError.invalidArgument(problems.joined(separator: "; ")) }
        switch profile.auth {
        case .appAuth: guard tokenProvider != nil else { throw DVBackendError.invalidArgument("sin proveedor de token ASL002") }
        case .iaxDirect: guard secretProvider != nil else { throw DVBackendError.invalidArgument("sin acceso al secreto IAX") }
        }
        queue.sync {
            teardown()
            wanted = true
            wasUp = false
            retries = 0
            lastFailureStage = nil
            apiStatus = nil
            lastMilestones = 0
            startAttempt()
        }
    }

    /// Runs on `queue`. Resolves and authenticates off the queue, then places the call if still wanted.
    private func startAttempt() {
        generation += 1
        let gen = generation
        emit(.link(.linking))
        let profile = self.profile, resolver = self.resolver, tokenProvider = self.tokenProvider, secretProvider = self.secretProvider
        Task { [weak self] in
            let addr = await resolver(profile)
            var token: String?, secret: String?, problem: String?
            switch profile.auth {
            case .appAuth:
                do { token = try await tokenProvider?() } catch { problem = error.localizedDescription }
            case .iaxDirect:
                do { secret = try secretProvider?() } catch { problem = error.localizedDescription }
                if problem == nil, (secret ?? "").isEmpty { problem = "falta el secreto IAX del usuario \(profile.iaxUser) en el llavero" }
            }
            let tok = token, sec = secret, why = problem
            self?.queue.async { [weak self] in
                guard let self, self.wanted, gen == self.generation else { return }
                self.resolvedAddress = addr
                if profile.auth == .appAuth {
                    self.apiStatus = why.map { "fallo: \($0)" } ?? "token de un solo uso obtenido (no se registra)"
                }
                if let problem = why {
                    self.lastEnd = problem
                    self.lastFailureStage = profile.auth == .appAuth ? .apiAuthentication : nil
                    self.emit(.failure(profile.auth == .appAuth ? "AllStarLink · etapa \(AllStarFailureStage.apiAuthentication.rawValue): \(problem)" : problem))
                    self.wanted = false
                    self.emit(.link(.idle))
                    return
                }
                self.placeCall(addr, token: tok, secret: sec)
            }
        }
    }

    private static func setC<T>(_ field: inout T, _ s: String) {
        withUnsafeMutableBytes(of: &field) { buf in
            for i in 0..<buf.count { buf[i] = 0 }
            for (i, b) in s.utf8.prefix(buf.count - 1).enumerated() { buf[i] = b }
        }
    }
    private static func wipe<T>(_ field: inout T) { withUnsafeMutableBytes(of: &field) { buf in for i in 0..<buf.count { buf[i] = 0 } } }

    private func placeCall(_ addr: NodeAddress, token: String?, secret: String?) {
        dropCall()
        var cfg = iaxc_config()
        iaxc_config_init(&cfg)
        let call = profile.callsign.uppercased()
        switch profile.auth {
        case .appAuth:
            Self.setC(&cfg.username, AllStarProfile.publicUser)
            Self.setC(&cfg.secret, AllStarProfile.publicSecret)
            Self.setC(&cfg.called_number, profile.appAuthExtension)   // "s": see AllStarProfile (Parrot 2002 requires it)
            Self.setC(&cfg.calling_number, profile.node)        // [allstar-public]: NODENUM=${CALLERID(num)} → Rpt(NODENUM,X)
            Self.setC(&cfg.calling_name, (token ?? "") + "/" + call)   // ASL002: TOKEN/CALLSIGN, callsign in upper case
        case .iaxDirect:
            Self.setC(&cfg.username, profile.iaxUser)
            Self.setC(&cfg.secret, secret ?? "")
            Self.setC(&cfg.called_number, profile.node)         // [iaxrpt]: exten = node → Rpt(${EXTEN},X)
            Self.setC(&cfg.calling_number, "0")
            Self.setC(&cfg.calling_name, call)
        }
        cfg.local_call = UInt16.random(in: 1...0x7FFF)
        cfg.setup_timeout_ms = setupTimeoutMilliseconds
        lastMilestones = 0
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let c = iaxc_create(&cfg, { ctx, d, n in
            guard let ctx, let d else { return -1 }
            Unmanaged<IAXSession>.fromOpaque(ctx).takeUnretainedValue().sendRaw(d, n)
            return 0
        }, { ctx, e in
            guard let ctx, let e else { return }
            Unmanaged<IAXSession>.fromOpaque(ctx).takeUnretainedValue().handle(e.pointee)
        }, ctx)
        Self.wipe(&cfg.secret)                                   // the core keeps its own copy; wiped again on free
        Self.wipe(&cfg.calling_name)                             // the one-time token is consumed by this call
        guard let c else { fail("configuración IAX2 no válida"); return }
        do {
            let t = try makeTransport(addr.host, addr.port)
            transport = t
            t.start(queue: queue, onDatagram: { [weak self] data in self?.receive(data) },
                    onFailure: { [weak self] msg in self?.emit(.failure(msg)) })
        } catch {
            iaxc_free(c)
            fail(error.localizedDescription)
            return
        }
        self.call = c
        let tm = DispatchSource.makeTimerSource(queue: queue)
        tm.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(5))
        tm.setEventHandler { [weak self] in self?.tick() }
        tm.resume()
        timer = tm
        iaxc_start(c, nowMs())
    }

    private func fail(_ msg: String) {
        lastEnd = msg
        emit(.failure(msg))
        wanted = false
        emit(.link(.idle))
    }

    public func disconnect() {
        queue.sync {
            wanted = false
            generation += 1
            if txOn { finishTX(reason: "desconexión manual") }
            if let call { iaxc_hangup(call, nowMs()) }
            teardown()
            emit(.link(.idle))
        }
    }

    public func networkRestored() {}

    /// Stops timers and the transport; the call object is freed after a short grace so the HANGUP leaves.
    private func dropCall() {
        timer?.cancel(); timer = nil
        transport?.cancel(); transport = nil
        if let call { iaxc_free(call) }
        call = nil
        closeRX()
        rxKeyed = false
    }

    private func teardown() {
        if let call, iaxc_get_state(call).rawValue != IAXC_IDLE.rawValue {
            // Give the HANGUP a moment on the wire before the socket closes (retransmitted by the core if needed).
            let pending = PendingClose(call: call, transport: transport)
            self.call = nil; self.transport = nil
            timer?.cancel(); timer = nil
            queue.asyncAfter(deadline: .now() + .milliseconds(300)) { pending.close() }
        }
        dropCall()
        txOn = false
    }

    private func sendRaw(_ d: UnsafePointer<UInt8>, _ n: Int) { transport?.send(Data(bytes: d, count: n)) }

    private func receive(_ data: Data) {
        guard let call else { return }
        let now = nowMs()
        data.withUnsafeBytes { raw in
            if let b = raw.bindMemory(to: UInt8.self).baseAddress { iaxc_handle(call, b, data.count, now) }
        }
    }

    private func tick() {
        guard let call else { return }
        let now = nowMs()
        iaxc_tick(call, now)
        if rxCall != nil, !rxKeyed, now &- lastAudioMs > 1500 { closeRX() }
        if txOn, let t0 = txStartedAt, Date().timeIntervalSince(t0) >= timeoutSeconds { finishTX(reason: "TOT \(Int(timeoutSeconds)) s") }
    }

    // MARK: core events

    private func handle(_ e: iaxc_event) {
        switch e.kind.rawValue {
        case IAXC_EV_STATE.rawValue: handleState(e)
        case IAXC_EV_AUDIO.rawValue:
            guard let p = e.pcm, e.samples > 0, !txOn else { return }
            let pcm = Array(UnsafeBufferPointer(start: p, count: e.samples))
            lastAudioMs = nowMs()
            if rxCall == nil { openRX() }
            rxCall?.frames += 1
            for v in pcm { let a = abs(Int32(v)); if a > rxPeak { rxPeak = a } }
            audioSink?(pcm)
        case IAXC_EV_KEY.rawValue:
            rxKeyed = e.keyed != 0
            if rxKeyed { if rxCall == nil, !txOn { openRX() } } else { rxCall?.terminated = true; closeRX() }
        case IAXC_EV_TEXT.rawValue:
            if let t = e.text, e.text_len > 0 {
                lastText = String(decoding: UnsafeRawBufferPointer(start: t, count: e.text_len), as: UTF8.self)
            }
        default: break
        }
    }

    private func handleState(_ e: iaxc_event) {
        switch e.state.rawValue {
        case IAXC_UP.rawValue:
            wasUp = true
            upAtMs = nowMs()
            retries = 0
            links += 1
            emit(.link(.linked(reflector: profile.destinationText)))
        case IAXC_ENDED.rawValue:
            let reason = String(cString: iaxc_reason_name(e.reason))
            let detail = dvCString(e.detail)
            if txOn { finishTX(reason: "llamada terminada (\(Self.reasonText(e.reason)))") }
            closeRX()
            var st = iaxc_stats()
            if let call { iaxc_get_stats(call, &st) }
            lastMilestones = st.milestones
            let text = Self.reasonText(e.reason) + (detail.isEmpty ? "" : ": \(detail)")
            lastEnd = text
            if e.reason.rawValue == IAXC_R_USER.rawValue { return }
            let retryable = e.reason.rawValue == IAXC_R_LOST.rawValue || (e.reason.rawValue == IAXC_R_TIMEOUT.rawValue && wasUp)
            let up = wasUp
            if up { losses += 1 }
            if wanted, retryable, retries < Self.maxRetries {
                retries += 1
                let ms = UInt32(min(60_000, 5_000 << min(retries - 1, 4)))
                emit(.link(.retrying(afterMilliseconds: ms, reason: reason)))
                let gen = generation
                queue.asyncAfter(deadline: .now() + .milliseconds(Int(ms))) { [weak self] in
                    guard let self, self.wanted, gen == self.generation else { return }
                    self.startAttempt()
                }
            } else {
                wanted = false
                let early = !up || nowMs() &- upAtMs < 10_000
                let (stage, hint) = Self.classify(reason: e.reason, milestones: st.milestones, wasUp: up, early: early,
                                                  appAuth: profile.auth == .appAuth, framesIn: st.frames_in)
                lastFailureStage = stage
                emit(.failure("AllStarLink · etapa \(stage.rawValue): \(text)" + (hint.isEmpty ? "" : " — \(hint)")))
                emit(.link(.idle))
            }
        default: break       // calling / authenticating / accepted: still linking
        }
    }

    /// Readable IAX2 setup path from the core milestones, e.g. "NEW → CALLTOKEN → NEW con token → ACK del nodo".
    public static func negotiationPath(_ m: UInt32) -> String {
        var p: [String] = []
        let has = { (bit: Int) in m & UInt32(bit) != 0 }
        if has(IAXC_M_NEW_SENT) { p.append("NEW") }
        if has(IAXC_M_CALLTOKEN) { p.append("CALLTOKEN") }
        if has(IAXC_M_NEW_TOKEN) { p.append("NEW con token") }
        if has(IAXC_M_PEER_ACK) { p.append("ACK del nodo") }
        if has(IAXC_M_AUTHREQ) { p.append("AUTHREQ") }
        if has(IAXC_M_AUTHREP) { p.append("AUTHREP (MD5)") }
        if has(IAXC_M_ACCEPT) { p.append("ACCEPT") }
        if has(IAXC_M_ANSWER) { p.append("ANSWER") }
        if has(IAXC_M_REJECT) { p.append(has(IAXC_M_APATHETIC) ? "REJECT sin número de llamada" : "REJECT") }
        if has(IAXC_M_HANGUP) { p.append(has(IAXC_M_APATHETIC) ? "HANGUP sin número de llamada" : "HANGUP") }
        if has(IAXC_M_INVAL) { p.append("INVAL") }
        return p.isEmpty ? "sin tráfico" : p.joined(separator: " → ")
    }

    /// Classifies an ended call into a stage plus a hint for the operator. The hints that guess at a cause say so.
    public static func classify(reason: iaxc_reason, milestones m: UInt32, wasUp: Bool, early: Bool, appAuth: Bool,
                                framesIn: UInt64) -> (AllStarFailureStage, String) {
        let has = { (bit: Int) in m & UInt32(bit) != 0 }
        switch reason.rawValue {
        case IAXC_R_REJECTED.rawValue, IAXC_R_NO_AUTH.rawValue, IAXC_R_FORMAT.rawValue:
            return (.nodeRejection, "")
        case IAXC_R_HANGUP.rawValue:
            let hint = appAuth && early
                ? "un nodo [allstar-public] cuelga así cuando el token ASL002 no es válido, o cuando no admite aplicaciones (probable, no confirmado)"
                : ""
            return (.nodeRejection, hint)
        case IAXC_R_LOST.rawValue:
            return wasUp ? (.linkLoss, "") : (.iaxNegotiation, "")
        case IAXC_R_TIMEOUT.rawValue:
            if wasUp { return (.linkLoss, "") }
            if framesIn == 0 { return (.iaxNegotiation, "ninguna respuesta UDP del nodo (dirección, puerto 4569 o cortafuegos)") }
            if has(IAXC_M_ACCEPT) { return (.iaxNegotiation, "el nodo aceptó pero no contestó (ANSWER)") }
            if has(IAXC_M_AUTHREP) { return (.iaxNegotiation, "el nodo no respondió a la autenticación MD5") }
            if has(IAXC_M_PEER_ACK) {
                return (.iaxNegotiation, appAuth
                    ? "el nodo confirmó la llamada (ACK) y no siguió con AUTHREQ ni ACCEPT; con App Authentication suele indicar un token ASL002 descartado sin respuesta (no válido, caducado o ya usado) — probable, no confirmado"
                    : "el nodo confirmó la llamada (ACK) y no siguió con AUTHREQ ni ACCEPT")
            }
            if has(IAXC_M_NEW_TOKEN) { return (.iaxNegotiation, "el nodo envió CALLTOKEN pero no respondió al NEW con token") }
            return (.iaxNegotiation, "")
        default:
            return (.iaxNegotiation, "")
        }
    }

    static func reasonText(_ r: iaxc_reason) -> String {
        switch r.rawValue {
        case IAXC_R_USER.rawValue: return "colgado por el operador"
        case IAXC_R_REJECTED.rawValue: return "el nodo rechazó la llamada"
        case IAXC_R_HANGUP.rawValue: return "el nodo colgó"
        case IAXC_R_TIMEOUT.rawValue: return "sin respuesta del nodo"
        case IAXC_R_LOST.rawValue: return "enlace perdido"
        case IAXC_R_NO_AUTH.rawValue: return "el nodo solo ofrece autenticación sin cifrar (no admitida)"
        case IAXC_R_FORMAT.rawValue: return "el nodo no acepta µ-law"
        default: return "fin"
        }
    }

    // MARK: reception

    private func openRX() {
        rxPeak = 0
        let c = ReflectorCall(source: "Nodo \(profile.node)", destination: profile.destinationText, detail: "µ-law 8 kHz")
        rxCall = c
        emit(.rxStart(c))
    }

    private func closeRX() {
        guard var c = rxCall else { return }
        rxCall = nil
        c.detail = "µ-law 8 kHz" + (c.frames == 0 ? " · sin audio" : rxPeak > 0
            ? String(format: " · pico %.0f dBFS", 20 * log10(Double(rxPeak) / 32768)) : " · audio en silencio")
        emit(.rxEnd(c))
    }

    // MARK: transmission

    public func beginTX() throws {
        try queue.sync {
            guard let call, iaxc_get_state(call).rawValue == IAXC_UP.rawValue else { throw DVBackendError.invalidArgument("sin llamada establecida con el nodo") }
            guard !txOn else { return }
            guard txAllowedByPolicy else { throw DVBackendError.invalidArgument("solo recepción") }
            closeRX()
            iaxc_set_tx_allowed(call, 1)
            guard iaxc_key(call, 1, nowMs()) == 0 else {
                iaxc_set_tx_allowed(call, 0)
                throw DVBackendError.invalidArgument("el núcleo IAX2 no pudo enviar RADIO_KEY")
            }
            txOn = true; txStartedAt = Date()
            txStats = ReflectorTXStats()
            txStats.destination = profile.destinationText; txStats.started = txStartedAt
            txStats.headerSent = true                        // RADIO_KEY
            emit(.txStarted(destination: profile.destinationText))
            emit(.txProgress(txStats))
        }
    }

    public func submitPCM(_ frame: [Int16]) {
        let sizeOK = frame.count == Int(IAX2_VOICE_SAMPLES)
        queue.async { [weak self] in
            guard let self, self.txOn, let call = self.call else { return }
            guard sizeOK else { self.txStats.rejectedFrames += 1; return }
            self.txStats.micFrames += 1
            self.txStats.encodedFrames += 1
            let rc = frame.withUnsafeBufferPointer { iaxc_send_pcm(call, $0.baseAddress, self.nowMs()) }
            if rc == 0 { self.txStats.packetsSent += 1 } else {
                self.txStats.sendErrors += 1
                self.txStats.lastSendError = rc == -2 ? "TX no habilitada en el núcleo" : rc == -3 ? "sin RADIO_KEY" : "sin llamada"
            }
            if self.txStats.micFrames % 5 == 0 { self.emit(.txProgress(self.txStats)) }
        }
    }

    public func endTX(reason: String = "PTT soltado") { queue.async { [weak self] in self?.finishTX(reason: reason) } }

    private func finishTX(reason: String) {
        guard txOn else { return }
        if let call {
            txStats.terminatorSent = iaxc_key(call, 0, nowMs()) == 0      // RADIO_UNKEY
            iaxc_set_tx_allowed(call, 0)
        }
        txOn = false; txStartedAt = nil
        txStats.ended = Date()
        emit(.txProgress(txStats))
        emit(.txEnded(packets: UInt32(clamping: txStats.packetsSent), reason: reason))
    }

    public var isTransmitting: Bool { queue.sync { txOn } }

    public func diagnostics() -> ReflectorDiagnostics {
        queue.sync {
            guard let call else { return ReflectorDiagnostics(state: lastEnd.map { "sin llamada (\($0))" } ?? "sin llamada") }
            var s = iaxc_stats()
            iaxc_get_stats(call, &s)
            var d = ReflectorDiagnostics(state: String(cString: iaxc_state_name(iaxc_get_state(call))))
            d.polls = s.frames_out; d.replies = s.frames_in; d.dataIn = s.voice_in; d.dataOut = s.voice_out
            d.otherIn = s.keys_in + s.texts_in; d.links = links; d.losses = losses; d.rttMilliseconds = s.rtt_ms
            return d
        }
    }

    /// Extra lines for the diagnostics report (never secrets or tokens).
    public func diagnosticLines() -> [String] {
        queue.sync {
            var l: [String] = []
            l.append("AllStarLink: \(profile.auth.title) · nodo \(profile.node)" + (profile.auth == .iaxDirect ? " · usuario IAX \(profile.iaxUser)" : ""))
            if let a = resolvedAddress { l.append("Dirección: \(a.host):\(a.port)" + (a.viaSRV ? " (DNS SRV)" : profile.usesNodeDNS ? " (sin SRV: nombre del nodo y puerto 4569)" : " (manual)")) }
            if profile.auth == .appAuth {
                l.append("Etapa API ASL002: " + (apiStatus ?? "sin solicitud todavía"))
                l.append("Número llamado (extensión): " + (profile.appAuthExtension.isEmpty ? "omitido" : profile.appAuthExtension))
            }
            var milestones = lastMilestones
            if let call {
                var s = iaxc_stats()
                iaxc_get_stats(call, &s)
                milestones = s.milestones
                l.append("IAX2: llamada \(s.remote_call) · tramas recibidas/enviadas \(s.frames_in)/\(s.frames_out) · retransmisiones \(s.retransmits) · VNAK \(s.vnaks_in) · CALLTOKEN \(s.calltokens) · ajenas \(s.foreign_in) · PING/PONG \(s.pings_in)/\(s.pongs_in) · KEY \(s.keys_in) · texto \(s.texts_in)")
            }
            l.append("Negociación IAX2: " + Self.negotiationPath(milestones))
            if let stage = lastFailureStage { l.append("Etapa del último fallo: \(stage.rawValue)") }
            if let t = lastText { l.append("Último texto del nodo: \(t)") }
            if let e = lastEnd { l.append("Último fin: \(e)") }
            return l
        }
    }
}
