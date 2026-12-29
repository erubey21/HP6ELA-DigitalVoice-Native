// SPDX-License-Identifier: GPL-3.0-or-later
// Modo DMR en la app (fase D): perfil, contraseña en el llavero, sesión autónoma, recepción, TX con tres barreras y
// Gateway Activity. La ruta M17 validada no se toca: este controlador solo comparte el reproductor, el micrófono, el
// historial y los ajustes con AppModel.
//
// TX (0.5.0, como un transceptor): PTT disponible con sesión conectada y destino configurado, salvo «Solo recepción».
// Sin AUTORIZO-TX ni armado manual. Protecciones automáticas que se mantienen: núcleo C con TX habilitada solo durante
// una transmisión y en RUNNING; TOT configurable (180 s); fin de TX ante pérdida de enlace, suspensión, cambio de modo o
// cierre; destino fijo durante una TX; la conexión, la reconexión y el arranque nunca transmiten (solo preparan el
// micrófono); la TX exige pulsar el PTT.
import DVAppState
import DVActivity
import DVAudioEngine
import DVCredentials
import DVDMR
import DVLocalBackend
import Foundation
import Observation

@Observable @MainActor
final class DMRController {
    @ObservationIgnored weak var app: AppModel?

    var link: DMRLinkState = .idle
    /// 0.8.0: estado independiente de TS1 y TS2 (recepción en curso, última y TX propia por ranura).
    var board = DMRSlotBoard()
    /// Recepción más reciente de cualquier ranura (vistas compactas de una línea).
    var rxCall: DMRCall? { board.latestRX }
    var lastCall: DMRCall? { board.latestLast }
    var rttMs: UInt32?
    var optionsNote: String?
    /// 0.5.0: indicador AUTOMÁTICO «micrófono preparado» (lo pone syncTXReadiness con enlace conectado, modo DMR activo y
    /// sin «Solo recepción»). No hay armado manual ni AUTORIZO-TX: ningún botón ni acción del usuario lo cambia.
    var armed = false
    var txActive = false
    var txSince: Date?
    var txLastResult: String?
    var lastError: String?
    var hasPassword = false
    var reconnects = 0
    // 0.4.3: diagnóstico de TX visible
    var txStats: DMRTXStats?               // contadores de la TX en curso o de la última
    var pttRefusal: String?                // motivo exacto del último PTT rechazado
    var echo = ParrotEchoWatch()           // eco del Parrot tras una TX a TG 9990–9999
    var echoNote: String?                  // conclusión de la última comprobación del eco
    @ObservationIgnored private var lastRefusalLog: (text: String, at: Date)?

    @ObservationIgnored private var session: DMRSession?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var rxRows: [Int: Int64] = [:]
    @ObservationIgnored private var rxRowStreams: [Int: UInt32] = [:]
    @ObservationIgnored private var txRow: Int64?
    @ObservationIgnored private var txTarget: (tg: UInt32, privateCall: Bool)?
    @ObservationIgnored private(set) var wantConnected = false
    @ObservationIgnored private var resumeAfterWake = false
    @ObservationIgnored private var pttHeld = false
    /// 0.5.3: TOT pre-warning and release-after-cut-off rule.
    var txSupervisor = TXSupervisor()

    var profile: DMRProfile { app?.settings.dmrProfile ?? DMRProfile.adn7141() }
    var isConnected: Bool { link == .connected }

    // MARK: credenciales

    func refreshPasswordState() {
        let p = profile
        let h = Keychain.hasPassword(service: AppModel.storage.keychainDMR, account: p.keychainAccount)
        if h != hasPassword { hasPassword = h }   // 0.4.2: sin escrituras observables idénticas (se llama desde onAppear)
    }

    /// Copia en memoria de la contraseña leída del llavero, solo mientras la app está abierta (nunca en disco, ajustes ni
    /// registros). Evita consultar el llavero en cada reconexión.
    @ObservationIgnored private var passwordCache: (account: String, value: String)?

    func savePassword(_ pw: String) -> String? {
        passwordCache = nil
        let p = profile
        guard !pw.isEmpty else { return "Contraseña vacía." }
        if p.optionsMode == .selfService && pw.utf8.count < 6 { return "SelfService exige al menos 6 caracteres." }
        do { try Keychain.setPassword(pw, service: AppModel.storage.keychainDMR, account: p.keychainAccount) }
        catch { return error.localizedDescription }
        refreshPasswordState()
        app?.logEvent(.auth, status: "Contraseña del master guardada en el llavero (\(p.host), ID \(p.repeaterID))",
                      destination: p.host, proto: "DMR")
        return nil
    }

    func deletePassword() {
        passwordCache = nil
        let p = profile
        try? Keychain.delete(service: AppModel.storage.keychainDMR, account: p.keychainAccount)
        refreshPasswordState()
    }

    // MARK: enlace

    func connect(reason: String? = nil) {
        guard let app else { return }
        let p = profile
        let pw: String?
        if let c = passwordCache, c.account == p.keychainAccount {
            pw = c.value                      // 0.5.0: el llavero se consulta una vez por ejecución
        } else {
            do { pw = try Keychain.password(service: AppModel.storage.keychainDMR, account: p.keychainAccount) }
            catch { lastError = "Llavero: \(error.localizedDescription)"; return }
            if let pw { passwordCache = (p.keychainAccount, pw) }
        }
        guard let pw else { lastError = "Guarde primero la contraseña del master en el llavero."; return }
        let problems = p.validate(passwordLength: pw.utf8.count)
        guard problems.isEmpty else { lastError = problems.joined(separator: "; "); return }
        teardown()
        let s = DMRSession(profile: p)
        s.txPolicy = policy()
        s.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        let player = app.player, routing = app.routing
        s.audioSink = { [weak self] pcm in
            guard let lv = player.enqueue(pcm) else { return }
            if routing.tickRX(every: 3) { Task { @MainActor in self?.app?.rxLevelDB = lv.rmsDB } }
        }
        session = s
        routing.dmrSession = s
        player.start(deviceUID: app.settings.outputUID)
        let stream = s.events
        eventTask = Task { [weak self] in for await e in stream { self?.handle(e) } }
        do { try s.connect(password: pw) }
        catch { lastError = error.localizedDescription; teardown(); return }
        wantConnected = true
        lastError = nil
        let why = reason.map { " · \($0)" } ?? ""
        app.logEvent(.link, status: "Conectando a \(p.host):\(p.port) como \(p.callsign) ID \(p.repeaterID) (\(p.optionsMode.title))\(why)",
                     destination: p.host, proto: "DMR")
    }

    func disconnect() {
        wantConnected = false
        releasePTT(reason: "desconexión")
        guard let s = session else { link = .idle; return }
        app?.logEvent(.unlink, status: "Desconexión manual DMR (sin reconexión automática)", destination: profile.host, proto: "DMR")
        s.disconnect()
        teardown()
        link = .idle
    }

    private func teardown() {
        eventTask?.cancel(); eventTask = nil
        app?.routing.dmrTX = false
        app?.routing.dmrSession = nil
        session = nil
        board.reset(); txActive = false
        rxRowStreams.removeAll()
    }

    func networkChanged(satisfied: Bool) { if satisfied, wantConnected { session?.networkRestored() } }

    func onSleep() {
        resumeAfterWake = wantConnected
        disarm()
        if session != nil {
            session?.disconnect(); teardown(); link = .idle
            app?.logEvent(.unlink, status: "Suspensión del Mac: TX desarmada y enlace DMR cerrado", proto: "DMR")
        }
    }

    func onWake() {
        if resumeAfterWake { resumeAfterWake = false; connect(reason: "reactivación del Mac") }
    }

    func shutdown() {
        disarm()
        session?.disconnect()
        teardown()
    }

    private func policy() -> DMRTXPolicy {
        let ok = !(app?.settings.receiveOnly ?? true)
        return DMRTXPolicy(allowLabHosts: ok, authorizedPublicTX: ok)
    }

    /// 0.5.0: preparación automática (micrófono abierto) mientras hay conexión, modo DMR activo y no «Solo recepción».
    /// Nunca transmite.
    func syncTXReadiness() {
        guard let app else { return }
        let want = link == .connected && !app.settings.receiveOnly && app.settings.activeMode == "DMR"
        if want && !armed && !arming {
            arming = true
            Task {
                app.micPermission = await MicCapture.requestPermission()
                arming = false
                guard app.micPermission else { lastError = "Sin permiso de micrófono."; return }
                guard link == .connected, !app.settings.receiveOnly, app.settings.activeMode == "DMR", !armed else { return }
                armed = true
                app.startMic()
            }
        } else if !want && armed {
            disarm()
        }
    }
    @ObservationIgnored private var arming = false

    /// Termina una TX en curso por una causa automática (solo recepción, cambio de modo…).
    func endTXForSafety(reason: String) { releasePTT(reason: reason) }

    // MARK: eventos

    private func describe(_ c: DMRCall) -> String {
        "\(c.privateCall ? "privada a" : "TG") \(c.dst) · TS\(c.slot)"
    }

    private func handle(_ e: DMREvent) {
        guard let app else { return }
        switch e {
        case .link(let st):
            let was = link
            link = st
            switch st {
            case .connected:
                if case .retrying = was { reconnects += 1 }
                syncTXReadiness()          // prepara el micrófono; no transmite
                app.logEvent(.link, status: "Conectado a \(profile.host) (\(profile.optionsMode.title))", destination: profile.host, proto: "DMR")
            case .retrying(let ms, let reason):
                if was == .connected || txActive { releasePTT(reason: "enlace perdido") }
                if was == .connected { app.logEvent(.error, status: "Enlace DMR perdido (\(reason)); reintento en \(ms / 1000) s", destination: profile.host, proto: "DMR") }
            case .refused(let reason):
                disarm()                   // nada que transmitir sin sesión
                wantConnected = false
                app.logEvent(.auth, status: "Rechazado por el master: \(reason)", destination: profile.host, proto: "DMR")
            case .idle, .connecting: break
            }
            if st != .connected && armed { disarm() }
        case .optionsSent(let mode, let len):
            optionsNote = mode == .selfService
                ? "Enviado PASS (SelfService). Los TG estáticos los gestiona 7141.adn.systems; no se consultan ni se sobrescriben."
                : "Enviadas opciones locales (\(len) caracteres). En ADN esto desactiva la contraseña del autoservicio."
            app.logEvent(.signalling, status: mode == .selfService ? "Opciones: SelfService (PASS, contenido oculto)" : "Opciones locales enviadas (\(len) caracteres)",
                         destination: profile.host, proto: "DMR")
        case .rtt(let ms):
            rttMs = ms
        case .beaconRequest:
            break
        case .failure(let msg):
            lastError = msg
        case .rxStart(let c):
            board.rxStarted(c)
            if echo.rxStarted(c) {
                echoNote = echo.description
                app.logEvent(.signalling, status: "Eco del Parrot: comienza (ID \(c.src) → TG \(c.dst) · TS\(c.slot))", destination: profile.host, proto: "DMR")
            }
            let who = app.radioID.lookup(c.src, kind: .dmr)
            var ev = ActivityEvent(start: c.start, direction: .rx, proto: "DMR", backend: "autónomo",
                                   callsign: who?.callsign ?? "", name: who?.name ?? "", digitalID: "\(c.src)", destination: describe(c),
                                   talkgroup: "\(c.dst)", timeslot: "TS\(c.slot)", kind: .voice,
                                   status: c.audible ? "en curso" : "en curso (sin audio: suena la otra ranura)")
            ev.origin = .network
            ev.via = "\(profile.network.title) · \(profile.host)"
            ev.rssiDBm = c.reportedRSSI
            rxRows[c.slot] = app.activityLog.begin(ev)
            rxRowStreams[c.slot] = c.stream
        case .rxUpdate(let c):
            board.rxUpdated(c)
            // Métricas en vivo solo en memoria (la fila se guarda al terminar).
            if let id = rxRows[c.slot], rxRowStreams[c.slot] == c.stream {
                let m = c.metrics(rttMs: rttMs)
                let who = (app.activityLog.event(id)?.callsign ?? "").isEmpty ? app.radioID.lookup(c.src, kind: .dmr) : nil
                app.activityLog.update(id, notify: who != nil) { e in
                    e.apply(m)
                    e.digitalID = "\(c.src)"; e.destination = describe(c); e.talkgroup = "\(c.dst)"
                    if let who { e.callsign = who.callsign; e.name = who.name }
                }
            }
        case .rxEnd(let c):
            board.rxEnded(c)
            if echo.rxEnded(c) {
                echoNote = echo.description
                app.logEvent(.signalling, status: echoNote ?? "Eco del Parrot recibido", destination: profile.host, proto: "DMR")
            }
            if rxRowStreams[c.slot] == c.stream, let id = rxRows.removeValue(forKey: c.slot) {
                rxRowStreams[c.slot] = nil
                let how = c.terminated ? "fin con terminador" : "fin por silencio de red"
                let m = c.metrics(rttMs: rttMs)
                app.activityLog.finish(id) { e in
                    e.apply(m)
                    e.digitalID = "\(c.src)"; e.destination = describe(c); e.talkgroup = "\(c.dst)"
                    e.status = "\(how) · LC: \(c.lcSource) · \(c.concealed) tramas ocultadas" + (c.audible ? "" : " · sin audio (sonaba la otra ranura)")
                }
            }
        case .txStarted(let tg, let priv, let slot):
            txActive = true; txSince = Date()
            txSupervisor.txBegan(at: Date())
            board.txStarted(slot: slot, tg: tg, privateCall: priv)
            var ev = ActivityEvent(start: Date(), direction: .tx, proto: "DMR", backend: "autónomo",
                                   callsign: profile.callsign.uppercased(), name: app.radioID.lookup(profile.dmrID, kind: .dmr)?.name ?? "",
                                   digitalID: "\(profile.dmrID)",
                                   destination: "\(priv ? "privada a" : "TG") \(tg) · TS\(slot)", talkgroup: "\(tg)",
                                   timeslot: "TS\(slot)", kind: .ownTX, status: "en curso")
            ev.origin = .local
            ev.via = "\(profile.network.title) · \(profile.host)"
            txRow = app.activityLog.begin(ev)
        case .txProgress(let st):
            txStats = st
        case .txEnded(let bursts, let reason):
            txActive = false; txSince = nil; txLastResult = reason
            board.txEnded()
            txSupervisor.txEnded(byTOT: TXSupervisor.isTOTReason(reason), pttStillHeld: pttHeld)
            txTarget = nil
            app.routing.dmrTX = false
            app.player.duck = false
            let st = txStats ?? DMRTXStats()
            let problems = st.localProblems
            let detail = "\(reason) · \(st.summary)" + (problems.isEmpty ? "" : " · PROBLEMAS: " + problems.joined(separator: "; "))
            if let id = txRow {
                app.activityLog.finish(id) { e in e.status = detail; e.frames = Int(bursts) * 3 }
                txRow = nil
            }
            app.logEvent(problems.isEmpty ? .signalling : .error, status: "Fin de TX DMR: \(detail)", destination: profile.host, proto: "DMR")
            startEchoWatch(after: st)
        }
    }

    // MARK: transmisión

    var tg: UInt32 { app?.settings.dmrTG ?? 714 }

    var txBlockers: [String] {
        var b: [String] = []
        if let r = txSupervisor.blocker { b.append(r) }
        if app?.settings.receiveOnly ?? false { b.append("Solo recepción activado (Ajustes → Transmisión)") }
        if link != .connected { b.append("enlace DMR no conectado") }
        else if !armed && !(app?.settings.receiveOnly ?? false) { b.append("preparando el micrófono…") }
        if tg == 0 { b.append("sin destino (TG o ID)") }
        b += OperatorIdentity.missing(mode: "DMR", callsign: profile.callsign, dmrID: profile.dmrID)   // 0.9.0-rc4
        if !(app?.micPermission ?? false) { b.append("sin permiso de micrófono") }
        // 0.8.0: una sola TX y ninguna mientras alguna ranura recibe (misma política, ahora por ranura).
        if !txActive, let why = board.txBlocker(slot: profile.slot) { b.append(why) }
        return b
    }

    func disarm() {
        releasePTT(reason: "TX no disponible")
        if armed {
            armed = false
            if !(app?.armed ?? false) && !(app?.micTestActive ?? false) { app?.stopMic() }
        }
    }

    /// PTT pulsado (ratón o teclado). 0.4.3: nunca se ignora en silencio; cada rechazo muestra y registra el motivo.
    func pttDown(source: String = "ratón") {
        guard let app else { return }
        guard armed else { refusePTT(txBlockers.first ?? "PTT no disponible", source: source); return }
        guard !pttHeld else { return }
        guard let s = session else { refusePTT("sin sesión DMR: conecte primero", source: source); return }
        let blockers = txBlockers
        guard blockers.isEmpty else { refusePTT(blockers.joined(separator: " · "), source: source); return }
        pttHeld = true
        pttRefusal = nil
        echo.reset(); echoNote = nil
        // 0.5.0: el destino se fija al pulsar el PTT y no cambia durante la transmisión.
        let target: (tg: UInt32, privateCall: Bool) = (tg: tg, privateCall: app.settings.dmrPrivateCall)
        txTarget = target
        s.txPolicy = policy()
        s.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        do {
            try s.beginTX(tg: target.tg, privateCall: target.privateCall)
            app.player.duck = true
            app.routing.dmrTX = true
        } catch {
            pttHeld = false
            txLastResult = error.localizedDescription
            pttRefusal = "PTT (\(source)) bloqueado: \(error.localizedDescription)"
            app.logEvent(.error, status: "TX DMR denegada: \(error.localizedDescription)", destination: profile.host, proto: "DMR")
        }
    }

    func pttUp() { txSupervisor.pttReleased(); releasePTT(reason: "PTT soltado") }

    func pollTOTWarning(maxSeconds: Int, now: Date) -> Bool { txSupervisor.pollWarning(maxSeconds: maxSeconds, now: now) }

    func noteKeyNotArmed() { refusePTT(txBlockers.first ?? "PTT no disponible", source: "teclado") }

    private func refusePTT(_ why: String, source: String) {
        pttRefusal = "PTT (\(source)) bloqueado: \(why)"
        txLastResult = pttRefusal
        // Un registro por motivo cada 5 s (sin inundar el historial si se insiste con la tecla).
        if let l = lastRefusalLog, l.text == why, Date().timeIntervalSince(l.at) < 5 { return }
        lastRefusalLog = (why, Date())
        app?.logEvent(.error, status: pttRefusal ?? why, destination: profile.host, proto: "DMR")
    }

    private func startEchoWatch(after st: DMRTXStats) {
        let dmrdIn = session?.diagnostics().dmrdIn ?? 0
        echo.txEnded(tg: st.tg, privateCall: st.privateCall, at: Date(), dmrdIn: dmrdIn)
        echoNote = echo.description
        guard case .waiting = echo.state else { return }
        let wait = echo.timeout + 0.5
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self else { return }
            let now = self.session?.diagnostics().dmrdIn ?? dmrdIn
            if self.echo.check(now: Date(), dmrdIn: now) {
                var note = self.echo.description ?? "Sin eco del Parrot"
                let local = st.localProblems
                note += local.isEmpty ? ". La cadena local funcionó (\(st.dmrdSent) DMRD enviados): compruebe en el panel de 7141 que la TX llegó (ID \(self.profile.dmrID), TG \(st.tg), TS\(st.slot))."
                                      : ". Problemas locales: " + local.joined(separator: "; ")
                self.echoNote = note
                self.app?.logEvent(.error, status: note, destination: self.profile.host, proto: "DMR")
            }
        }
    }

    /// Texto para copiar y enviar (sin contraseñas ni PASS).
    func diagnosticsText() -> String {
        let p = profile
        var l: [String] = ["HP6ELA Digital Voice Native \(AppModel.version) — diagnóstico DMR \(Date().formatted())"]
        l.append("Master \(p.host):\(p.port) · \(p.callsign) · DMR ID \(p.dmrID) · repetidor \(p.repeaterID) · TS\(p.slot) · CC\(p.colorCode) · \(p.optionsMode.title)")
        l.append("Enlace: \(app?.activeModeStatus ?? "—") · RTT \(rttMs.map { "\($0) ms" } ?? "—") · reconexiones \(reconnects)")
        if let d = session?.diagnostics() {
            l.append("Núcleo: estado \(d.state) · datagramas in/out \(d.datagramsIn)/\(d.datagramsOut) · DMRD in/out \(d.dmrdIn)/\(d.dmrdOut) · NAK \(d.naks) · pings/pongs \(d.pings)/\(d.pongs)")
        }
        let priv = app?.settings.dmrPrivateCall == true
        l.append("Destino: \(priv ? "privada a" : "TG") \(tg) · armada \(armed ? "sí" : "no") · TX activa \(txActive ? "sí" : "no")")
        l.append("Solo recepción \(app?.settings.receiveOnly == true ? "SÍ" : "no") · TOT \(app?.settings.totSeconds ?? 180) s · permiso de micrófono \(app?.micPermission == true ? "sí" : "no")")
        l.append(String(format: "Micrófono: %.1f dBFS (pico %.1f)", app?.micLevelDB ?? -120, app?.micPeakDB ?? -120))
        l.append("Bloqueos actuales: \(txBlockers.isEmpty ? "ninguno" : txBlockers.joined(separator: " · "))")
        if let r = pttRefusal { l.append("Último PTT rechazado: \(r)") }
        if let st = txStats {
            l.append(String(format: "Última TX: TG %u · TS%ld · %.1f s · ", st.tg, st.slot, st.seconds) + st.summary)
            if !st.localProblems.isEmpty { l.append("Problemas locales: " + st.localProblems.joined(separator: "; ")) }
        }
        if let e = echoNote { l.append("Eco: \(e)") }
        if let c = lastCall { l.append("Última RX: ID \(c.src) → \(c.privateCall ? "privada" : "TG") \(c.dst) · TS\(c.slot) · \(c.frames) tramas · LC \(c.lcSource)") }
        if let r = txLastResult { l.append("Último resultado TX: \(r)") }
        return l.joined(separator: "\n")
    }

    private func releasePTT(reason: String) {
        pttHeld = false
        guard let app else { return }
        if app.routing.dmrTX || txActive {
            app.routing.dmrTX = false
            session?.endTX(reason: reason)
        }
    }

    /// Envía una llamada breve a un TG de servicio (TG 4000: desvincula los TG dinámicos). Acción deliberada: exige TX
    /// armada y las mismas barreras; nunca se ejecuta sola al reconectar.
    func sendServiceCall(tg serviceTG: UInt32) {
        guard let app else { txLastResult = "sin aplicación"; return }
        guard armed, let s = session, txBlockers.isEmpty else { txLastResult = txBlockers.first ?? "sin sesión"; return }
        s.txPolicy = policy()
        s.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        do {
            try s.beginTX(tg: serviceTG, privateCall: false)
            let silence = [Int16](repeating: 0, count: 160)
            for _ in 0..<6 { s.submitPCM(silence) }
            s.endTX(reason: "llamada de servicio a TG \(serviceTG)")
        } catch { txLastResult = error.localizedDescription }
    }

    /// Cambia el destino (TG, Parrot 9990, llamada privada) sin transmitir. 0.5.0: no exige autorizar ni preparar de
    /// nuevo nada; solo se rechaza durante una TX (el destino de la TX en curso es fijo).
    func setTarget(tg newTG: UInt32, privateCall: Bool) {
        guard let app else { return }
        guard !txActive, !pttHeld else { txLastResult = "No se cambia el destino durante una transmisión."; return }
        app.settings.dmrTG = newTG
        app.settings.dmrPrivateCall = privateCall
        txLastResult = "Destino: \(privateCall ? "privada a" : "TG") \(newTG) · TS\(profile.slot)"
    }
}
