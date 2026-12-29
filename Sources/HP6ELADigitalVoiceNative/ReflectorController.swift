// SPDX-License-Identifier: GPL-3.0-or-later
// Modos YSF (DN y, desde 0.6.0, VW), NXDN y P25 en la app (fases E y F). Un controlador por modo, con el mismo comportamiento de transceptor que DMR
// en 0.5.0: PTT disponible con enlace y destino (salvo «Solo recepción»), sin AUTORIZO-TX ni armado manual.
// Protecciones automáticas que se mantienen: TX habilitada en el núcleo C solo durante la transmisión y con enlace;
// TOT configurable (180 s); fin de TX ante pérdida de enlace, suspensión, cambio de modo, cambio de destino o DG-ID y
// cierre; la conexión, la reconexión y el arranque nunca transmiten; un solo modo de red activo (exclusión mutua de TX).
// Sin puentes entre protocolos: el audio de un modo nunca se reenvía a otro.
// 0.7.0 (fase G): FCS (salas FCSnnnmm con los mismos motores de voz YSF DN/VW) y AllStarLink (IAX2, µ-law), con las
// mismas protecciones. AllStarLink pide un token ASL002 nuevo (o lee el secreto IAX del llavero) en cada conexión.
import DVActivity
import DVAllStar
import DVCredentials
import DVAudioEngine
import DVBackend
import DVAppState
import DVDirectory
import DVDSTAR
import DVNXDN
import DVP25
import DVYSF
import Foundation
import Observation

enum ReflectorMode: String, CaseIterable {
    case ysf = "YSF", nxdn = "NXDN", p25 = "P25", fcs = "FCS", allstar = "ASL", dstar = "D-STAR"
    /// Directory of the mode. D-STAR depends on the protocol chosen: use ReflectorController.hostProtocol.
    var hostProtocol: HostProtocol {
        switch self { case .ysf: return .ysf; case .nxdn: return .nxdn; case .p25: return .p25; case .fcs: return .fcs; case .allstar: return .allstar; case .dstar: return .dextra }
    }
    var title: String {
        switch self { case .ysf: return "YSF"; case .nxdn: return "NXDN"; case .p25: return "P25"; case .fcs: return "FCS"; case .allstar: return "AllStarLink"; case .dstar: return "D-STAR" }
    }
    /// Modes whose voice is the YSF engine (DN/VW selectable for TX).
    var isYSFFamily: Bool { self == .ysf || self == .fcs }
}

@Observable @MainActor
final class ReflectorController {
    let mode: ReflectorMode
    @ObservationIgnored weak var app: AppModel?

    var link: ReflectorLinkState = .idle
    var rxCall: ReflectorCall?
    var lastCall: ReflectorCall?
    var rttMs: UInt32?
    var ready = false                    // micrófono preparado (automático); no implica transmitir
    var txActive = false
    var txSince: Date?
    var txStats: ReflectorTXStats?
    var txLastResult: String?
    var pttRefusal: String?
    var lastError: String?
    var reconnects = 0
    var connectedEntry: HostEntry?

    @ObservationIgnored private var session: ReflectorVoiceSession?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var rxRow: Int64?
    /// 0.8.0: llegada de paquetes (jitter) y nivel del audio recibido, medidos en la cola de la sesión.
    @ObservationIgnored let rxStats = RXStatsRecorder()
    @ObservationIgnored private var txRow: Int64?
    @ObservationIgnored private(set) var wantConnected = false
    @ObservationIgnored private var resumeAfterWake = false
    @ObservationIgnored private var pttHeld = false
    /// 0.5.3: TOT pre-warning and release-after-cut-off rule.
    var txSupervisor = TXSupervisor()
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var lastRefusalLog: (text: String, at: Date)?

    init(mode: ReflectorMode) { self.mode = mode }

    var isLinked: Bool { link.isLinked }

    /// D-STAR protocol chosen (phase I).
    var dstarProtocol: DStarProtocol { DStarProtocol(rawValue: app?.settings.dstarProtocol ?? "dextra") ?? .dextra }
    /// Directory used by this controller (D-STAR: the list of the chosen protocol).
    var hostProtocol: HostProtocol {
        guard mode == .dstar else { return mode.hostProtocol }
        switch dstarProtocol { case .dextra: return .dextra; case .dplus: return .dplus; case .dcs: return .dcs }
    }

    /// Changes the D-STAR protocol; a reflector of another family is cleared (XLX works with the three).
    func setDStarProtocol(_ p: DStarProtocol) {
        guard let app, mode == .dstar, p != dstarProtocol else { return }
        if link != .idle { disconnect() }
        app.settings.dstarProtocol = p.rawValue
        let r = app.settings.dstarReflector
        if !r.isEmpty, !hostProtocol.dstarPrefixes.contains(String(r.prefix(3))) { app.settings.dstarReflector = "" }
    }

    func setDStarModule(_ m: String) {
        guard let app, mode == .dstar, m != app.settings.dstarModule else { return }
        let relink = wantConnected
        if txActive || pttHeld { releasePTT(reason: "cambio de módulo") }
        app.settings.dstarModule = m
        if relink { disconnect(); connect(reason: "cambio de módulo") }
    }

    // MARK: destino

    /// Entrada del directorio elegida (o el favorito sugerido si el directorio aún no la tiene).
    var selectedEntry: HostEntry? {
        guard let app else { return nil }
        switch mode {
        case .ysf:
            let id = app.settings.ysfReflectorID
            return app.hosts.find(.ysf, designator: id) ?? AppModel.suggestedYSF.first { $0.designator == id }
        case .nxdn:
            let id = String(app.settings.nxdnTG)
            return app.hosts.find(.nxdn, designator: id) ?? AppModel.suggestedNXDN.first { $0.designator == id }
        case .p25:
            let id = String(app.settings.p25TG)
            return app.hosts.find(.p25, designator: id) ?? AppModel.suggestedP25.first { $0.designator == id }
        case .fcs:
            let id = app.settings.fcsRoom
            guard !id.isEmpty else { return nil }
            return app.hosts.find(.fcs, designator: id) ?? AppModel.suggestedFCS.first { $0.designator == id }
        case .allstar:
            let id = app.settings.allstarNode
            return app.hosts.find(.allstar, designator: id) ?? AppModel.suggestedASL.first { $0.designator == id }
        case .dstar:
            let id = app.settings.dstarReflector
            guard !id.isEmpty else { return nil }
            return app.hosts.find(hostProtocol, designator: id) ?? AppModel.suggestedDStar.first { $0.proto == hostProtocol && $0.designator == id }
        }
    }

    var currentDesignator: String {
        guard let app else { return "" }
        switch mode {
        case .ysf: return app.settings.ysfReflectorID
        case .nxdn: return String(app.settings.nxdnTG)
        case .p25: return String(app.settings.p25TG)
        case .fcs: return app.settings.fcsRoom
        case .allstar: return app.settings.allstarNode
        case .dstar: return app.settings.dstarReflector
        }
    }

    var favoriteIDs: [String] {
        guard let app else { return [] }
        switch mode {
        case .ysf: return app.settings.ysfFavorites
        case .nxdn: return app.settings.nxdnFavorites.map(String.init)
        case .p25: return app.settings.p25Favorites.map(String.init)
        case .fcs: return app.settings.fcsFavorites
        case .allstar: return app.settings.allstarFavorites
        case .dstar:
            let prefix = dstarProtocol.rawValue + ":"
            return app.settings.dstarFavorites.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
    }

    var suggested: [HostEntry] {
        switch mode {
        case .ysf: return AppModel.suggestedYSF
        case .nxdn: return AppModel.suggestedNXDN
        case .p25: return AppModel.suggestedP25
        case .fcs: return AppModel.suggestedFCS
        case .allstar: return AppModel.suggestedASL
        case .dstar: return AppModel.suggestedDStar.filter { $0.proto == hostProtocol }   // Chiriquí-Link (HP3ICC)
        }
    }

    func toggleFavorite(_ designator: String) {
        guard let app else { return }
        switch mode {
        case .ysf: app.settings.ysfFavorites.toggleMember(designator)
        case .fcs: app.settings.fcsFavorites.toggleMember(designator)
        case .allstar: app.settings.allstarFavorites.toggleMember(designator)
        case .nxdn: if let v = Int(designator) { app.settings.nxdnFavorites.toggleMember(v) }
        case .p25: if let v = Int(designator) { app.settings.p25Favorites.toggleMember(v) }
        case .dstar: app.settings.dstarFavorites.toggleMember(dstarProtocol.rawValue + ":" + designator)
        }
    }

    var autoConnect: Bool {
        get {
            guard let s = app?.settings else { return false }
            switch mode {
            case .ysf: return s.ysfAutoConnect; case .nxdn: return s.nxdnAutoConnect; case .p25: return s.p25AutoConnect
            case .fcs: return s.fcsAutoConnect; case .allstar: return s.allstarAutoConnect; case .dstar: return s.dstarAutoConnect
            }
        }
        set {
            guard let app else { return }
            switch mode {
            case .ysf: app.settings.ysfAutoConnect = newValue; case .nxdn: app.settings.nxdnAutoConnect = newValue
            case .p25: app.settings.p25AutoConnect = newValue; case .fcs: app.settings.fcsAutoConnect = newValue
            case .allstar: app.settings.allstarAutoConnect = newValue
            case .dstar: app.settings.dstarAutoConnect = newValue
            }
        }
    }

    /// YSF family TX mode (DN false / VW true) for this controller.
    var txVW: Bool {
        guard let s = app?.settings else { return false }
        return mode == .fcs ? s.fcsTXVW : s.ysfTXVW
    }

    var destinationLabel: String {
        guard let app else { return "—" }
        switch mode {
        case .ysf:
            let e = selectedEntry
            return "\(app.settings.ysfReflectorID)\(e.map { " \($0.name)" } ?? "") · DG-ID \(String(format: "%02d", app.settings.ysfTXDGID)) · \(app.settings.ysfTXVW ? "VW" : "DN")"
        case .nxdn:
            return "TG \(app.settings.nxdnTG) · NXDN ID \(app.settings.nxdnID)"
        case .p25:
            return "TG \(app.settings.p25TG) · ID \(app.settings.effectiveP25ID)"
        case .fcs:
            let r = app.settings.fcsRoom
            guard r.count == 8 else { return "sin sala FCS" }
            return "\(r.prefix(6))-\(r.suffix(2))\(selectedEntry.map { " \($0.name)" } ?? "") · \(app.settings.fcsTXVW ? "VW" : "DN")"
        case .allstar:
            let auth = AllStarAuthMode(rawValue: app.settings.allstarAuth) ?? .appAuth
            return "Nodo \(app.settings.allstarNode)\(selectedEntry.map { $0.name.isEmpty ? "" : " \($0.name)" } ?? "") · \(auth == .appAuth ? "ASL002" : "IAX directo")"
        case .dstar:
            let r = app.settings.dstarReflector
            guard !r.isEmpty else { return "sin reflector D-STAR" }
            return "\(r) \(app.settings.dstarModule) · \(dstarProtocol.title) · RPT1 \(app.stationCallsign) \(app.settings.dstarLocalModule)"
        }
    }

    // MARK: enlace

    func connect(reason: String? = nil) {
        guard let app else { return }
        guard let e = selectedEntry, !e.host.isEmpty, e.port > 0 else {
            lastError = mode == .fcs ? "Elija una sala FCS del directorio." : mode == .allstar ? "Elija un nodo AllStarLink del directorio."
                : mode == .dstar ? "Elija un reflector \(dstarProtocol.title) del directorio (actualícelo si está vacío)." : "Elija un reflector \(mode.title) del directorio."
            return
        }
        let call = app.stationCallsign
        teardown()
        let s: ReflectorVoiceSession
        switch mode {
        case .ysf:
            var p = YSFProfile(callsign: call, reflectorID: e.designator, reflectorName: e.name, host: e.host, port: e.port,
                               txDGID: app.settings.ysfTXDGID, rxDGID: app.settings.ysfRXDGID)
            p.connectDGID = app.settings.ysfConnectDGID > 0 ? app.settings.ysfConnectDGID : nil
            if let problem = p.validate().first { lastError = problem; return }
            let y = YSFSession(profile: p)
            y.txVW = app.settings.ysfTXVW
            s = y
        case .nxdn:
            guard let tg = UInt16(exactly: app.settings.nxdnTG), let id = UInt16(exactly: app.settings.nxdnID) else { lastError = "TG o NXDN ID fuera de rango."; return }
            let p = NXDNProfile(callsign: call, nxdnID: id, tg: tg, reflectorName: e.name, host: e.host, port: e.port)
            if let problem = p.validate().first { lastError = problem; return }
            s = NXDNSession(profile: p)
        case .p25:
            let id = app.settings.effectiveP25ID
            guard (1...0xFFFFFF).contains(id), (1...65535).contains(app.settings.p25TG) else { lastError = "TG o ID P25 fuera de rango (indique un DMR ID o un ID P25)."; return }
            let p = P25Profile(callsign: call, sourceID: UInt32(id), tg: UInt32(app.settings.p25TG), reflectorName: e.name, host: e.host, port: e.port)
            if let problem = p.validate().first { lastError = problem; return }
            s = P25Session(profile: p)
        case .fcs:
            var p = YSFProfile(callsign: call, reflectorID: e.designator, reflectorName: e.name, host: e.host, port: e.port)
            p.fcsRoom = e.designator
            if let problem = p.validate().first { lastError = problem; return }
            let y = YSFSession(profile: p)
            y.txVW = app.settings.fcsTXVW
            s = y
        case .allstar:
            let auth = AllStarAuthMode(rawValue: app.settings.allstarAuth) ?? .appAuth
            let p = AllStarProfile(callsign: auth == .appAuth ? app.settings.allstarAccountCallsign : call, node: e.designator,
                                   nodeName: e.name.isEmpty ? e.info : e.name, host: e.host, port: e.port, auth: auth,
                                   iaxUser: app.settings.allstarIAXUser)
            if let problem = p.validate().first { lastError = problem; return }
            // 0.7.1: providers with explicit @Sendable types, built outside the main actor (AllStarCredentialProviders);
            // the Keychain read is the only part supplied here.
            let service = AppModel.storage.keychainAllStar   // 0.9.0-rc5: per-edition keychain service
            let tokenProvider: IAXSession.TokenProvider?
            let secretProvider: IAXSession.SecretProvider?
            switch auth {
            case .appAuth:
                let account = p.portalAccount
                let read: AllStarCredentialProviders.SecretReader = { try Keychain.password(service: service, account: account) }
                tokenProvider = AllStarCredentialProviders.appAuthToken(readPassword: read, username: p.callsign,
                                                                         client: app.appAuthClient, clientID: AppAuthClient.clientID())
                secretProvider = nil
            case .iaxDirect:
                let account = p.iaxAccount
                let read: AllStarCredentialProviders.SecretReader = { try Keychain.password(service: service, account: account) }
                tokenProvider = nil
                secretProvider = AllStarCredentialProviders.iaxSecret(readSecret: read)
            }
            s = IAXSession(profile: p, tokenProvider: tokenProvider, secretProvider: secretProvider)
        case .dstar:
            let p = DStarProfile(callsign: call, suffix: app.settings.dstarSuffix, localModule: app.settings.dstarLocalModule, proto: dstarProtocol,
                                 reflector: e.designator, module: app.settings.dstarModule, host: e.host, port: e.port,
                                 text: app.settings.dstarMessage, dplusRegistration: app.settings.dstarDPlusRegistration)
            if let problem = p.validate().first { lastError = problem; return }
            s = DStarSession(profile: p)
        }
        s.txAllowedByPolicy = !app.settings.receiveOnly
        s.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        let player = app.player, routing = app.routing
        let stats = rxStats
        s.audioSink = { [weak self] pcm in
            stats.note(pcm)
            guard let lv = player.enqueue(pcm) else { return }
            if routing.tickRX(every: 3) { Task { @MainActor in self?.app?.rxLevelDB = lv.rmsDB } }
        }
        session = s
        routing.reflectorSession = s
        player.start(deviceUID: app.settings.outputUID)
        let stream = s.events
        eventTask = Task { [weak self] in for await ev in stream { self?.handle(ev) } }
        do { try s.connect() } catch { lastError = error.localizedDescription; teardown(); return }
        connectedEntry = e
        wantConnected = true
        lastError = nil
        let why = reason.map { " · \($0)" } ?? ""
        app.logEvent(.link, status: "Conectando a \(mode.title) \(e.label) (\(e.host):\(e.port)) como \(call)\(why)",
                     destination: e.designator, proto: mode.rawValue)
    }

    func disconnect() {
        wantConnected = false
        releasePTT(reason: "desconexión")
        guard let s = session else { link = .idle; return }
        app?.logEvent(.unlink, status: "Desconexión manual \(mode.title) (sin reconexión automática)", destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
        s.disconnect()
        teardown()
        link = .idle
    }

    private func teardown() {
        eventTask?.cancel(); eventTask = nil
        app?.routing.reflectorTX = false
        app?.routing.reflectorSession = nil
        session = nil
        rxCall = nil; txActive = false; txSince = nil
    }

    func networkChanged(satisfied: Bool) { if satisfied, wantConnected { session?.networkRestored() } }

    func onSleep() {
        resumeAfterWake = wantConnected
        unprepare()
        if session != nil {
            session?.disconnect(); teardown(); link = .idle
            app?.logEvent(.unlink, status: "Suspensión del Mac: TX terminada y enlace \(mode.title) cerrado", proto: mode.rawValue)
        }
    }

    func onWake() { if resumeAfterWake { resumeAfterWake = false; connect(reason: "reactivación del Mac") } }

    func shutdown() { unprepare(); session?.disconnect(); teardown() }

    // MARK: preparación automática (nunca transmite)

    func syncTXReadiness() {
        guard let app else { return }
        session?.txAllowedByPolicy = !app.settings.receiveOnly
        session?.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        let want = isLinked && !app.settings.receiveOnly && app.settings.activeMode == mode.rawValue
        if want && !ready && !preparing {
            preparing = true
            Task {
                app.micPermission = await MicCapture.requestPermission()
                preparing = false
                guard app.micPermission else { lastError = "Sin permiso de micrófono."; return }
                guard isLinked, !app.settings.receiveOnly, app.settings.activeMode == mode.rawValue, !ready else { return }
                ready = true
                app.startMic()
            }
        } else if !want && ready {
            unprepare()
        }
    }

    func unprepare() {
        releasePTT(reason: "TX no disponible")
        if ready {
            ready = false
            if !(app?.anyModeNeedsMic ?? false) { app?.stopMic() }
        }
    }

    func endTXForSafety(reason: String) { releasePTT(reason: reason) }

    // MARK: eventos

    private func handle(_ e: ReflectorEvent) {
        guard let app else { return }
        switch e {
        case .link(let st):
            let was = link
            link = st
            switch st {
            case .linked(let name):
                if case .retrying = was { reconnects += 1 }
                if let ce = connectedEntry { app.hosts.markVerified(ce) }
                app.logEvent(.link, status: "Enlazado con \(mode.title) \(connectedEntry?.label ?? "") (respuesta: \(name))",
                             destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
            case .retrying(let ms, let reason):
                if was.isLinked || txActive { releasePTT(reason: "enlace perdido") }
                if was.isLinked {
                    app.logEvent(.error, status: "Enlace \(mode.title) perdido (\(reason)); reintento en \(ms / 1000) s",
                                 destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
                }
            case .idle, .linking: break
            }
            syncTXReadiness()
        case .rtt(let ms):
            rttMs = ms
        case .failure(let msg):
            lastError = msg
        case .rxStart(let c):
            // A second rxStart for the call in progress (P25 source ID, D-STAR late header/text) updates its row.
            if let id = rxRow, let cur = rxCall, cur.start == c.start {
                rxCall = c
                app.activityLog.update(id) { e in
                    e.callsign = app.displayName(for: c, mode: self.mode)
                    e.destination = c.destination
                    e.name = c.dstar.map { $0.suffix } ?? app.radioName(for: c, mode: self.mode)
                    if let id = c.sourceID { e.digitalID = "\(id)" }
                }
                return
            }
            rxCall = c
            var ev = ActivityEvent(start: c.start, direction: .rx, proto: mode.rawValue, backend: "autónomo",
                                   callsign: app.displayName(for: c, mode: mode), name: c.dstar.map { $0.suffix } ?? app.radioName(for: c, mode: mode),
                                   digitalID: c.sourceID.map { "\($0)" } ?? "",
                                   destination: c.destination, talkgroup: mode == .nxdn ? c.destination : "",
                                   module: c.dgid.map { "DG-ID \(String(format: "%02d", $0))" } ?? (mode == .dstar ? app.settings.dstarModule : ""),
                                   kind: .voice, status: c.filtered ? "silenciada (DG-ID de RX)" : "en curso")
            ev.origin = .network
            ev.via = connectedEntry?.label ?? connectedEntry?.designator ?? ""
            rxRow = app.activityLog.begin(ev)
        case .rxEnd(let c):
            lastCall = c; rxCall = nil
            app.rxLevelDB = -120
            if let id = rxRow {
                var parts = [c.terminated ? "fin con terminador" : "fin por silencio de red", "\(c.concealed) tramas ocultadas"]
                if c.errors > 0 { parts.append("\(c.errors) tramas con control no válido") }
                if c.unsupported > 0 { parts.append("\(c.unsupported) tramas no soportadas (VW/datos)") }
                if c.filtered { parts.append("silenciada por DG-ID de RX") }
                if mode == .dstar {
                    if c.outOfOrder > 0 { parts.append("\(c.outOfOrder) paquetes tardíos descartados") }
                    if c.badFrames > 0 { parts.append("\(c.badFrames) tramas AMBE irreparables") }
                    if let f = c.dstar {
                        if f.lateEntry { parts.append(f.headerFromSlowData ? "entrada tardía (cabecera de los datos lentos)" : "entrada tardía") }
                        if !f.text.isEmpty { parts.append("texto «\(f.text)»") }
                        if !f.urcall.isEmpty || !f.rpt1.isEmpty { parts.append("UR \(f.urcall) · RPT1 \(f.rpt1) · RPT2 \(f.rpt2)") }
                    }
                }
                let m = metrics(for: c, stats: rxStats.take())
                app.activityLog.finish(id) { e in
                    e.apply(m)
                    e.status = parts.joined(separator: " · ")
                }
                rxRow = nil
            }
        case .txStarted(let dest):
            txActive = true; txSince = Date()
            txSupervisor.txBegan(at: Date())
            var ev = ActivityEvent(start: Date(), direction: .tx, proto: mode.rawValue, backend: "autónomo",
                                   callsign: app.stationCallsign, digitalID: mode == .nxdn ? "\(app.settings.nxdnID)" : mode == .p25 ? "\(app.settings.effectiveP25ID)" : "",
                                   destination: dest, kind: .ownTX, status: "en curso")
            ev.origin = .local
            ev.via = connectedEntry?.label ?? connectedEntry?.designator ?? ""
            txRow = app.activityLog.begin(ev)
        case .txProgress(let st):
            txStats = st
        case .txEnded(_, let reason):
            txActive = false; txSince = nil; txLastResult = reason
            txSupervisor.txEnded(byTOT: TXSupervisor.isTOTReason(reason), pttStillHeld: pttHeld)
            app.routing.reflectorTX = false
            app.player.duck = false
            let st = txStats ?? ReflectorTXStats()
            let problems = st.localProblems
            let detail = "\(reason) · \(st.summary)" + (problems.isEmpty ? "" : " · PROBLEMAS: " + problems.joined(separator: "; "))
            if let id = txRow { app.activityLog.finish(id) { $0.status = detail }; txRow = nil }
            app.logEvent(problems.isEmpty ? .signalling : .error, status: "Fin de TX \(mode.title): \(detail)",
                         destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
        }
    }

    /// 0.8.0: métricas de una recepción según lo que el protocolo permite medir (nil = N/D).
    private func metrics(for c: ReflectorCall, stats: RXStreamStats) -> RXMetrics {
        var m = RXMetrics(proto: mode.rawValue)
        let caps = m.capabilities
        m.frames = UInt64(c.frames)
        if caps.loss { m.lostPackets = UInt64(c.lost) }
        if caps.duplicates { m.duplicates = UInt64(c.duplicates) }
        if caps.concealment { m.concealed = UInt64(c.concealed) }
        if caps.jitter, !c.filtered { m.jitterMs = stats.jitter; m.levelDBFS = stats.levelDBFS; m.peakDBFS = stats.peakDBFS }
        let rtt = mode == .allstar ? session?.diagnostics().rttMilliseconds : rttMs
        if caps.rtt, let r = rtt, r > 0 { m.rttMs = Double(r) }
        if caps.outOfSequence, mode == .dstar { m.outOfSequence = UInt64(c.outOfOrder) }
        // D-STAR: BER estimated from the corrected AMBE FEC errors over the 48 protected bits per frame (MMDVMHost basis).
        if caps.ber, mode == .dstar { m.ber = RXMetrics.berFromFEC(errors: UInt64(c.fecErrors), frames: UInt64(c.frames), protectedBitsPerFrame: 48) }
        m.duration = c.duration > 0 ? c.duration : stats.mediaSeconds
        return m
    }

    // MARK: transmisión

    var txBlockers: [String] {
        guard let app else { return ["sin aplicación"] }
        var b: [String] = []
        if let r = txSupervisor.blocker { b.append(r) }
        if app.settings.receiveOnly { b.append("Solo recepción activado (Ajustes → Transmisión)") }
        if !isLinked { b.append("enlace \(mode.title) no establecido") }
        else if !ready && !app.settings.receiveOnly { b.append("preparando el micrófono…") }
        if mode == .ysf && !YSFProfile.isValidDGID(app.settings.ysfTXDGID) { b.append("DG-ID de TX fuera de 00–99") }
        if mode == .nxdn && (app.settings.nxdnTG <= 0 || app.settings.nxdnID <= 0) { b.append("sin TG o NXDN ID") }
        if mode == .p25 && (app.settings.p25TG <= 0 || app.settings.effectiveP25ID <= 0) { b.append("sin TG o ID P25 (indique un DMR ID o un ID P25)") }
        if mode == .fcs && app.settings.fcsRoom.count != 8 { b.append("sin sala FCS") }
        if mode == .dstar && app.settings.dstarReflector.isEmpty { b.append("sin reflector D-STAR") }
        // 0.9.0-rc4: no TX without the operator data the mode needs (the public edition starts with none).
        b += OperatorIdentity.missing(mode: mode.rawValue, callsign: app.stationCallsign, nxdnID: app.settings.nxdnID,
                                      p25ID: Int(app.settings.effectiveP25ID))
        if !app.micPermission { b.append("sin permiso de micrófono") }
        if rxCall != nil { b.append("recepción en curso") }
        return b
    }

    func pttDown(source: String = "ratón") {
        guard let app else { return }
        guard ready else { refusePTT(txBlockers.first ?? "PTT no disponible", source: source); return }
        guard !pttHeld else { return }
        guard let s = session else { refusePTT("sin sesión \(mode.title): conecte primero", source: source); return }
        let blockers = txBlockers
        guard blockers.isEmpty else { refusePTT(blockers.joined(separator: " · "), source: source); return }
        pttHeld = true
        pttRefusal = nil
        s.txAllowedByPolicy = !app.settings.receiveOnly
        s.timeoutSeconds = TimeInterval(app.settings.totSeconds)
        if mode == .ysf, let y = s as? YSFSession { y.txDGID = app.settings.ysfTXDGID; y.rxDGID = app.settings.ysfRXDGID }
        do {
            try s.beginTX()
            app.player.duck = true
            app.routing.reflectorTX = true
        } catch {
            pttHeld = false
            txLastResult = error.localizedDescription
            pttRefusal = "PTT (\(source)) bloqueado: \(error.localizedDescription)"
            app.logEvent(.error, status: "TX \(mode.title) denegada: \(error.localizedDescription)", destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
        }
    }

    func pttUp() { txSupervisor.pttReleased(); releasePTT(reason: "PTT soltado") }

    func pollTOTWarning(maxSeconds: Int, now: Date) -> Bool { txSupervisor.pollWarning(maxSeconds: maxSeconds, now: now) }

    func noteKeyNotReady() { refusePTT(txBlockers.first ?? "PTT no disponible", source: "teclado") }

    private func refusePTT(_ why: String, source: String) {
        pttRefusal = "PTT (\(source)) bloqueado: \(why)"
        txLastResult = pttRefusal
        if let l = lastRefusalLog, l.text == why, Date().timeIntervalSince(l.at) < 5 { return }
        lastRefusalLog = (why, Date())
        app?.logEvent(.error, status: pttRefusal ?? why, destination: connectedEntry?.designator ?? "", proto: mode.rawValue)
    }

    private func releasePTT(reason: String) {
        pttHeld = false
        guard let app else { return }
        if app.routing.reflectorTX || txActive {
            app.routing.reflectorTX = false
            session?.endTX(reason: reason)
        }
    }

    /// YSF: el DG-ID de TX se aplica sin reconectar; cambiarlo termina la TX en curso (no transmite al nuevo DG-ID
    /// hasta que el operador vuelva a pulsar el PTT).
    func setYSFDGID(tx: Int? = nil, rx: Int? = nil) {
        guard let app, mode == .ysf else { return }
        if let tx, YSFProfile.isValidDGID(tx), tx != app.settings.ysfTXDGID {
            if txActive || pttHeld { releasePTT(reason: "cambio de DG-ID de TX") }
            app.settings.ysfTXDGID = tx
            app.settings.ysfDGIDByReflector[app.settings.ysfReflectorID] = tx
            (session as? YSFSession)?.txDGID = tx
            app.logEvent(.signalling, status: "DG-ID de TX: \(String(format: "%02d", tx)) (reflector \(app.settings.ysfReflectorID)). En reflectores multisala (pYSFReflector3) la primera TX con un DG-ID nuevo solo cambia de sala y no se retransmite.", proto: "YSF")
        }
        if let rx, YSFProfile.isValidDGID(rx), rx != app.settings.ysfRXDGID {
            app.settings.ysfRXDGID = rx
            (session as? YSFSession)?.rxDGID = rx
        }
    }

    /// Phase F: YSF transmit mode DN (AMBE+2) or VW (IMBE). Applied at the next PTT press; changing it ends a TX in progress.
    func setYSFTXVW(_ vw: Bool) {
        guard let app, mode.isYSFFamily, vw != txVW else { return }
        if txActive || pttHeld { releasePTT(reason: "cambio de modo DN/VW") }
        if mode == .fcs { app.settings.fcsTXVW = vw } else { app.settings.ysfTXVW = vw }
        (session as? YSFSession)?.txVW = vw
        app.logEvent(.signalling, status: "Modo de TX \(mode.title): \(vw ? "VW (voz FR, IMBE)" : "DN (AMBE+2)")", proto: mode.rawValue)
    }

    /// Cambia de reflector (YSF) o de TG (NXDN, P25). Termina la TX en curso; si había enlace, reconecta al nuevo destino
    /// (enlazar no transmite).
    func selectDestination(_ designator: String) {
        guard let app else { return }
        let relink = wantConnected
        if txActive || pttHeld { releasePTT(reason: "cambio de destino") }
        switch mode {
        case .ysf:
            guard designator != app.settings.ysfReflectorID else { return }
            app.settings.ysfReflectorID = designator
            app.settings.ysfTXDGID = app.settings.ysfDGIDByReflector[designator] ?? 0   // DG-ID guardado por reflector
        case .nxdn:
            guard let tg = Int(designator), tg != app.settings.nxdnTG else { return }
            app.settings.nxdnTG = tg
        case .p25:
            guard let tg = Int(designator), (1...65535).contains(tg), tg != app.settings.p25TG else { return }
            app.settings.p25TG = tg
        case .fcs:
            guard designator != app.settings.fcsRoom else { return }
            app.settings.fcsRoom = designator
        case .allstar:
            guard designator != app.settings.allstarNode, AllStarProfile.isValidNode(designator) else { return }
            app.settings.allstarNode = designator
        case .dstar:
            guard designator != app.settings.dstarReflector, hostProtocol.dstarPrefixes.contains(String(designator.prefix(3))) else { return }
            app.settings.dstarReflector = designator
        }
        if relink { disconnect(); connect(reason: "cambio de destino") }
    }

    func diagnosticsText() -> String {
        guard let app else { return "" }
        var l: [String] = ["HP6ELA Digital Voice Native \(AppModel.version) — diagnóstico \(mode.title) \(Date().formatted())"]
        let e = selectedEntry
        l.append("Reflector \(e?.label ?? "—") · \(e.map { "\($0.host):\($0.port)" } ?? "—") · fuente \(e?.source ?? "—")\(e?.insecureOnly == true ? " (HTTP)" : "")")
        switch mode {
        case .nxdn: l.append("Estación \(app.stationCallsign) · NXDN ID \(app.settings.nxdnID) · TG \(app.settings.nxdnTG)")
        case .p25: l.append("Estación \(app.stationCallsign) · ID P25 \(app.settings.effectiveP25ID)\(app.settings.p25ID == 0 ? " (DMR ID)" : "") · TG \(app.settings.p25TG) · vocoder IMBE local")
        case .fcs: l.append("Estación \(app.stationCallsign) · sala \(app.settings.fcsRoom.isEmpty ? "—" : app.settings.fcsRoom) · TX \(app.settings.fcsTXVW ? "VW (IMBE)" : "DN (AMBE+2)") · RX DN/VW automático · red FCS (UDP 62500)")
        case .allstar:
            l.append("Estación \(app.stationCallsign) · cuenta AllStarLink \(app.settings.allstarAccountCallsign.isEmpty ? "—" : app.settings.allstarAccountCallsign) · µ-law 8 kHz · PTT por RADIO_KEY/UNKEY")
            if let i = session as? IAXSession { l.append(contentsOf: i.diagnosticLines()) }
        case .dstar:
            l.append("Estación \(app.stationCallsign) · AMBE 2400 local (mbelib-neo) · sin DVSwitch ni servidor AMBE")
            if let d = session as? DStarSession { l.append(d.diagnosticsExtra()) }
        case .ysf: l.append("Estación \(app.stationCallsign) · DG-ID TX \(String(format: "%02d", app.settings.ysfTXDGID)) · RX \(app.settings.ysfRXDGID == 0 ? "abierto" : String(format: "%02d", app.settings.ysfRXDGID)) · TX \(app.settings.ysfTXVW ? "VW (IMBE)" : "DN (AMBE+2)") · RX DN/VW automático · sala al conectar \(app.settings.ysfConnectDGID == 0 ? "no" : String(format: "%02d (YSFO)", app.settings.ysfConnectDGID))")
        }
        l.append("Enlace: \(app.activeModeStatus) · RTT \(rttMs.map { "\($0) ms" } ?? "—") · reconexiones \(reconnects)")
        if let d = session?.diagnostics() {
            l.append("Núcleo: estado \(d.state) · sondeos/respuestas \(d.polls)/\(d.replies) · datos in/out \(d.dataIn)/\(d.dataOut) · otros \(d.otherIn) · pérdidas de enlace \(d.losses)")
        }
        l.append("Solo recepción \(app.settings.receiveOnly ? "SÍ" : "no") · TOT \(app.settings.totSeconds) s · micrófono preparado \(ready ? "sí" : "no") · TX activa \(txActive ? "sí" : "no") · permiso de micrófono \(app.micPermission ? "sí" : "no")")
        l.append(String(format: "Micrófono: %.1f dBFS (pico %.1f)", app.micLevelDB, app.micPeakDB))
        l.append("Bloqueos actuales: \(txBlockers.isEmpty ? "ninguno" : txBlockers.joined(separator: " · "))")
        if let r = pttRefusal { l.append("Último PTT rechazado: \(r)") }
        if let st = txStats {
            l.append(String(format: "Última TX: %@ · %.1f s · ", st.destination, st.seconds) + st.summary)
            if !st.localProblems.isEmpty { l.append("Problemas locales: " + st.localProblems.joined(separator: "; ")) }
        }
        if let c = lastCall {
            l.append("Última RX: \(app.displayName(for: c, mode: mode)) → \(c.destination)\(c.dgid.map { " · DG-ID \(String(format: "%02d", $0))" } ?? "") · \(c.frames) tramas · \(c.concealed) ocultadas · \(c.lost) perdidas · \(c.duplicates) duplicadas · \(c.errors) errores")
        }
        if let r = txLastResult { l.append("Último resultado TX: \(r)") }
        return l.joined(separator: "\n")
    }
}

extension Array where Element: Equatable {
    /// Adds the element if absent, removes it if present (favourites).
    mutating func toggleMember(_ x: Element) {
        if let i = firstIndex(of: x) { remove(at: i) } else { append(x) }
    }
}
