// SPDX-License-Identifier: GPL-3.0-or-later
// Estado de la aplicación nativa (fase B). Todo en el hilo principal salvo el audio, que va directo entre el
// backend, el reproductor y el micrófono sin pasar por SwiftUI.
import AppKit
import DVActivity
import DVAppState
import DVAllStar
import DVAudioEngine
import DVBackend
import DVCredentials
import DVDMR
import DVDirectory
import DVLocalBackend
import DVVocoder
import Foundation
import Network
import Observation
import os

/// Banderas que el hilo de captura y la cola del backend consultan sin tocar el hilo principal.
final class AudioRouting: @unchecked Sendable {
    private struct S { var txActive = false; var monitoring = false; var rxFrames = 0; var backend: M17LocalBackend?
                       var dmrTX = false; var dmrSession: DMRSession?
                       var reflectorTX = false; var reflectorSession: ReflectorVoiceSession? }
    private let s = OSAllocatedUnfairLock(uncheckedState: S())
    /// Backend actual, accesible desde el hilo de captura sin pasar por el hilo principal.
    var backend: M17LocalBackend? { get { s.withLockUnchecked { $0.backend } } set { s.withLockUnchecked { $0.backend = newValue } } }
    var txActive: Bool { get { s.withLockUnchecked { $0.txActive } } set { s.withLockUnchecked { $0.txActive = newValue } } }
    var monitoring: Bool { get { s.withLockUnchecked { $0.monitoring } } set { s.withLockUnchecked { $0.monitoring = newValue } } }
    /// DMR (0.4.0): sesión activa y TX en curso, leídas por el hilo de captura.
    var dmrSession: DMRSession? { get { s.withLockUnchecked { $0.dmrSession } } set { s.withLockUnchecked { $0.dmrSession = newValue } } }
    var dmrTX: Bool { get { s.withLockUnchecked { $0.dmrTX } } set { s.withLockUnchecked { $0.dmrTX = newValue } } }
    /// YSF / NXDN (0.5.0): sesión del modo de reflector activo y TX en curso (un solo modo de red a la vez).
    var reflectorSession: ReflectorVoiceSession? { get { s.withLockUnchecked { $0.reflectorSession } } set { s.withLockUnchecked { $0.reflectorSession = newValue } } }
    var reflectorTX: Bool { get { s.withLockUnchecked { $0.reflectorTX } } set { s.withLockUnchecked { $0.reflectorTX = newValue } } }
    /// true una de cada `n` llamadas: limita la frecuencia de actualización de los medidores.
    func tickRX(every n: Int) -> Bool { s.withLockUnchecked { $0.rxFrames += 1; return $0.rxFrames % n == 0 } }
}

struct RXNow: Equatable {
    var streamID: UInt16
    var source: String
    var destination: String
    var codec: String
    var encrypted: Bool
    var started: Date
}

enum TXPhaseUI: Equatable {
    case idle, armedIdle, requested, active(since: Date), ended(String)
    var label: String {
        switch self {
        case .idle: return "TX desarmada"
        case .armedIdle: return "Armada — mantenga el PTT"
        case .requested: return "PTT solicitado…"
        case .active: return "TX LOCAL ACTIVA"
        case .ended(let r): return "TX finalizada (\(r))"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    /// Versión del paquete (Info.plist, generado desde el archivo VERSION por Scripts/build_app.sh).
    static let version: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        .flatMap { $0.hasPrefix("__") ? nil : $0 } ?? "desarrollo"
    static var isSmokeTest: Bool { CommandLine.arguments.contains("--smoke-test") }
    /// 0.9.0-rc5: storage names of this edition (public or private); see StorageIdentity.
    static let storage = StorageIdentity.current
    private let log = Logger(subsystem: AppModel.storage.logSubsystem, category: "app")

    // Preferencias
    var settings = AppSettings.load() { didSet { if settings != oldValue { settings.save(); applySettingsSideEffects(oldValue) } } }
    /// 0.4.2: estado propio del icono de la barra de menús. El binding de MenuBarExtra NO escribe en `settings`
    /// (eso provocaba el bucle de 0.4.1: véase DVAppState/MenuBarInsertion.swift). Solo los cambios reales se guardan.
    let menuBar = MenuBarInsertion(AppSettings.load().menuBarExtra)
    /// 0.9.0-rc4: first-launch identity window (also reopened from the app menu). Never shown in the smoke test.
    var onboardingVisible = false

    // Enlace
    var link: DVLinkState = .idle
    var lastKeepalive: Date?
    var lastWarning: String?
    var wantConnected = false
    var connectedTarget: DVTarget?

    // RX
    var muted = false { didSet { if muted != oldValue { player.muted = muted } } }
    var rxNow: RXNow?
    var rxLevelDB: Double = -120
    var lastHeard: [String] = []

    // TX
    var armed = false
    var txPhase: TXPhaseUI = .idle
    var totStart: Date?
    var micLevelDB: Double = -120
    var micPeakDB: Double = -120
    var micClip = false
    var micPermission = false
    var micTestActive = false
    var pttHeld = false

    // Dispositivos
    var inputs: [AudioDevice] = []
    var outputs: [AudioDevice] = []

    // Directorio y actividad
    var reflectors: [M17Reflector] = []
    var directoryStatus = M17DirectoryStore.Status()
    var directoryBusy = false
    var activity: [ActivityEvent] = []
    var activityQuery = "" { didSet { reloadActivity() } }
    var activityKinds: Set<ActivityEvent.Kind> = [] { didSet { reloadActivity() } }
    var activitySection: ActivitySection = .communications { didSet { reloadActivity() } }
    // 0.8.0: filtros de Last Heard por protocolo, ranura y destino (en memoria, sin SQL).
    var activityProtocols: Set<String> = [] { didSet { reloadActivity() } }
    var activitySlot = "" { didSet { reloadActivity() } }
    var activityDestination = "" { didSet { reloadActivity() } }

    // Diagnóstico de vocoders (fase C)
    var vocoderBench: [VocoderBenchmark] = []
    var vocoderBenchBusy = false
    var linkDrops = 0
    var storageError: String?

    // Infraestructura (no observada)
    let player = AudioPlayer()
    let mic = MicCapture()
    let routing = AudioRouting()
    /// Modo DMR (fase D): controlador propio; comparte reproductor, micrófono, historial y ajustes.
    let dmr = DMRController()
    /// Modos YSF DN y NXDN (fase E).
    let ysf = ReflectorController(mode: .ysf)
    let nxdn = ReflectorController(mode: .nxdn)
    let p25 = ReflectorController(mode: .p25)
    /// 0.7.0 (phase G): FCS rooms (YSF voice engines over the FCS network) and AllStarLink nodes (IAX2).
    let fcs = ReflectorController(mode: .fcs)
    let asl = ReflectorController(mode: .allstar)
    /// 0.9.0 (phase I): D-STAR over DExtra, DPlus or DCS.
    let dstar = ReflectorController(mode: .dstar)
    /// Every reflector-style controller, for the actions that apply to all of them.
    var reflectorControllers: [ReflectorController] { [ysf, nxdn, p25, fcs, asl, dstar] }
    /// ASL002 token client: one per app, so the 1 request/s per client-id rule holds across connections.
    let appAuthClient = AppAuthClient()
    /// Directorios multiprotocolo (YSF y NXDN operativos) e identificación por ID (RadioID, caché local).
    let hosts: HostDirectoryStore
    let radioID: RadioIDStore
    var hostsRevision = 0                // se incrementa al recargar: las vistas releen el almacén
    var hostsBusy = false
    var radioIDStatus = RadioIDStore.Status()
    @ObservationIgnored private var autoUpdateTimer: Timer?
    @ObservationIgnored var backend: M17LocalBackend?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var debouncer = PTTDebouncer(minHold: 0.15)
    @ObservationIgnored private var pttPoll: Timer?
    @ObservationIgnored private var rxActivityID: Int64?
    @ObservationIgnored private var txActivityID: Int64?
    @ObservationIgnored private var txFrames = 0
    let directory: M17DirectoryStore
    let store: ActivityStore?
    /// 0.8.0: Last Heard en memoria; escribe en `store` fuera del hilo principal.
    let activityLog: ActivityLog
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var coalescer = ActivityCoalescer(window: 600)
    @ObservationIgnored private var flaps = LinkFlapDetector(threshold: 3, window: 300)
    @ObservationIgnored private var pathGate = PathReconnectGate(minDown: 2, minInterval: 10)

    private static func seedURLs() -> [HostProtocol: URL] {
        var d: [HostProtocol: URL] = [:]
        if let u = Bundle.main.url(forResource: "YSFHosts.seed", withExtension: "txt") { d[.ysf] = u }
        if let u = Bundle.main.url(forResource: "NXDNHosts.seed", withExtension: "txt") { d[.nxdn] = u }
        if let u = Bundle.main.url(forResource: "FCSHosts.seed", withExtension: "txt") { d[.fcs] = u }
        return d
    }

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return storage.supportDirectory(base: base)
    }

    init() {
        let dir = Self.supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directory = M17DirectoryStore(directory: dir.appendingPathComponent("directorios"),
                                      seedURL: Bundle.main.url(forResource: "M17Hosts.seed", withExtension: "txt"))
        var st: ActivityStore?
        var openError: String?
        do { st = try ActivityStore(path: dir.appendingPathComponent("actividad.sqlite").path) }
        catch { openError = "No se pudo abrir el historial: \(error)" }
        store = st
        storageError = openError
        // `settings` is not readable yet (not every stored property is set): read the saved value directly.
        activityLog = ActivityLog(store: st, cacheLimit: min(max(1000, AppSettings.load().maxActivityRows), 20_000))
        hosts = HostDirectoryStore(directory: dir.appendingPathComponent("directorios"),
                                   seeds: Self.seedURLs())
        radioID = RadioIDStore(directory: dir.appendingPathComponent("radioid"))
        player.volume = Float(settings.volume)
        mic.gainDB = settings.micGainDB
        refreshDirectory()
        refreshDevices()
        installSystemObservers()
        onboardingVisible = !Self.isSmokeTest && OperatorIdentity.needsOnboarding(callsign: settings.callsign, completed: settings.onboardingDone)
        micPermission = MicCapture.permissionGranted
        dmr.app = self
        ysf.app = self
        nxdn.app = self
        p25.app = self
        fcs.app = self
        asl.app = self
        dstar.app = self
        hosts.dvrefCallsign = stationCallsign
        hosts.dvrefContact = settings.dvrefContact
        menuBar.onChange = { [weak self] inserted in
            guard let self, self.settings.menuBarExtra != inserted else { return }
            self.settings.menuBarExtra = inserted
        }
        if !Self.isSmokeTest {
            // Al arrancar solo se ENLAZA (si el usuario lo pidió): nunca se transmite.
            switch settings.activeMode {
            case "DMR": if settings.dmrAutoConnect { dmr.connect(reason: "inicio de la aplicación") }
            case "YSF": if settings.ysfAutoConnect { ysf.connect(reason: "inicio de la aplicación") }
            case "NXDN": if settings.nxdnAutoConnect { nxdn.connect(reason: "inicio de la aplicación") }
            case "P25": if settings.p25AutoConnect { p25.connect(reason: "inicio de la aplicación") }
            case "FCS": if settings.fcsAutoConnect { fcs.connect(reason: "inicio de la aplicación") }
            case "ASL": if settings.allstarAutoConnect { asl.connect(reason: "inicio de la aplicación") }
            case "D-STAR": if settings.dstarAutoConnect { dstar.connect(reason: "inicio de la aplicación") }
            default: if settings.autoConnect { connect() }
            }
            scheduleAutoUpdates()
        }
        startTXWatch()   // after every stored property is initialized
        activityLog.onChange = { [weak self] in self?.reloadActivity() }
        let log = activityLog, days = settings.retentionDays, rows = settings.maxActivityRows
        Task { @MainActor in
            log.prune(days: days, maxRows: rows)            // en la cola de E/S
            await log.loadRecent()
        }
    }

    // MARK: ajustes con efectos

    private func applySettingsSideEffects(_ old: AppSettings) {
        if settings.volume != old.volume { player.volume = Float(settings.volume); settings.modeVolume[settings.activeMode] = settings.volume }
        if settings.micGainDB != old.micGainDB { mic.gainDB = settings.micGainDB; settings.modeMicGain[settings.activeMode] = settings.micGainDB }
        if settings.dvrefContact != old.dvrefContact { hosts.dvrefContact = settings.dvrefContact }
        if settings.callsign != old.callsign { hosts.dvrefCallsign = stationCallsign }
        if settings.hostAutoUpdateHours != old.hostAutoUpdateHours || settings.radioIDAutoUpdate != old.radioIDAutoUpdate { scheduleAutoUpdates() }
        if settings.menuBarExtra != old.menuBarExtra { menuBar.set(settings.menuBarExtra) }   // desde Ajustes
        if settings.outputUID != old.outputUID { player.setOutputDevice(uid: settings.outputUID) }
        if settings.inputUID != old.inputUID && anyModeNeedsMic { restartMic() }
        if settings.receiveOnly != old.receiveOnly || settings.totSeconds != old.totSeconds {
            backend?.txPolicy = currentPolicy()
            if settings.receiveOnly {
                releasePTT(reason: "solo recepción"); dmr.endTXForSafety(reason: "solo recepción")
                for rc in reflectorControllers { rc.endTXForSafety(reason: "solo recepción") }
            }
            syncM17TXReadiness()
            dmr.syncTXReadiness()
            for rc in reflectorControllers { rc.syncTXReadiness() }
            // 0.5.3: M17 CONN/LSTN follows «Solo recepción»; re-establish a live M17 link in the matching mode.
            if M17LinkMode.needsReconnect(connectedListenOnly: connectedTarget?.listenOnly, receiveOnly: settings.receiveOnly,
                                          linkActiveOrWanted: wantConnected) {
                connect(reason: settings.receiveOnly ? "Solo recepción: conexión LSTN" : "TX disponible: conexión CONN")
            }
            logEvent(.auth, status: settings.receiveOnly ? "Solo recepción ACTIVADO: PTT deshabilitado en todos los modos"
                                                         : "Solo recepción desactivado: PTT disponible con sesión y destino · TOT \(settings.totSeconds) s")
        }
    }

    /// 0.5.0: la política del núcleo sigue existiendo, pero la decide «Solo recepción» (sin AUTORIZO-TX). El núcleo M17
    /// conserva su propio TOT, ahora configurable.
    private func currentPolicy() -> M17TXPolicy {
        M17TXPolicy(allowLabHosts: !settings.receiveOnly, authorizedPublicTX: !settings.receiveOnly, codec: 3200, totSeconds: settings.totSeconds)
    }

    /// 0.5.0: el «armado» es automático: micrófono preparado mientras hay enlace M17, modo M17 activo y no está
    /// activado «Solo recepción». Preparar el micrófono nunca transmite: la TX exige pulsar el PTT.
    func syncM17TXReadiness() {
        let want = link == .linked && !settings.receiveOnly && settings.activeMode == "M17"
        if want && !armed && !armingInFlight { setArmed(true) } else if !want && armed { setArmed(false) }
    }
    @ObservationIgnored private var armingInFlight = false
    /// 0.5.3: TOT pre-warning and release-after-cut-off rule for M17.
    var m17TX = TXSupervisor()
    @ObservationIgnored private var txWatchTimer: Timer?

    // MARK: enlace

    var selectedReflector: M17Reflector? { reflectors.first { $0.name == settings.reflector } }

    var canConnect: Bool {
        M17Validation.callsignProblem(settings.callsign) == nil && selectedReflector != nil && M17Validation.isModule(settings.module)
    }

    func connect(reason: String? = nil) {
        let previousReflector = connectedTarget?.reflector
        guard let r = selectedReflector else { lastWarning = "Elija un reflector del directorio."; return }
        if let p = M17Validation.callsignProblem(settings.callsign) { lastWarning = p; return }
        guard let mod = settings.module.uppercased().first, M17Validation.isModule(settings.module) else { lastWarning = "Módulo A–Z."; return }
        teardownBackend()
        let target = DVTarget(host: r.host, port: r.port, reflector: r.name, module: mod,
                              listenOnly: M17LinkMode.listenOnly(receiveOnly: settings.receiveOnly))
        let b = M17LocalBackend(txPolicy: currentPolicy())
        let player = self.player, routing = self.routing
        b.audioSink = { [weak self] _, pcm in
            guard let lv = player.enqueue(pcm) else { return }
            if routing.tickRX(every: 3) { Task { @MainActor in self?.rxLevelDB = lv.rmsDB } }
        }
        backend = b
        routing.backend = b
        wantConnected = true
        connectedTarget = target
        settings.noteRecent(r.name)
        player.start(deviceUID: settings.outputUID)
        let stream = b.events
        eventTask = Task { [weak self] in
            for await ev in stream { self?.handle(ev) }
        }
        Task {
            do { try await b.connect(target, callsign: settings.callsign) }
            catch { self.lastWarning = error.localizedDescription; self.link = .idle }
        }
        if previousReflector != r.name { flaps.reset(); linkDrops = 0 }
        let why = reason.map { " · \($0)" } ?? ""
        logEvent(.link, status: "Conectando a \(r.name) \(mod) (\(target.listenOnly ? "LSTN" : "CONN"))\(why)", destination: "\(r.name) \(mod)")
    }

    func connectActiveMode() {
        if settings.activeMode == "DMR" { dmr.connect() } else if let rc = reflectorController { rc.connect() } else { connect() }
    }
    func disconnectActiveMode() {
        if settings.activeMode == "DMR" { dmr.disconnect() } else if let rc = reflectorController { rc.disconnect() } else { disconnect() }
    }
    var reflectorController: ReflectorController? {
        reflectorControllers.first { $0.mode.rawValue == settings.activeMode }
    }
    var activeModeStatus: String {
        if let rc = reflectorController {
            switch rc.link {
            case .idle: return "\(rc.mode.title) inactivo"
            case .linking: return "\(rc.mode.title) enlazando…"
            case .linked: return "\(rc.mode.title) enlazado"
            case .retrying(let ms, _): return "\(rc.mode.title): reconexión en \(ms / 1000) s"
            }
        }
        if settings.activeMode == "DMR" {
            switch dmr.link {
            case .idle: return "DMR inactivo"
            case .connecting(let s): return "DMR conectando: \(s)"
            case .connected: return "DMR conectado"
            case .retrying(let ms, _): return "DMR: reconexión en \(ms / 1000) s"
            case .refused(let r): return "DMR rechazado: \(r)"
            }
        }
        return link == .linked ? "M17 enlazado" : (link == .idle ? "M17 inactivo" : "M17 conectando")
    }

    /// Un solo modo de red activo: cambiar de modo termina cualquier TX y cierra el enlace de los demás (sin transmitir
    /// nada). Exclusión mutua de TX entre protocolos; sin puentes.
    func setMode(_ mode: String) {
        guard NetworkModes.shouldSwitch(from: settings.activeMode, to: mode) else { return }
        if mode != "M17" {
            if armed { setArmed(false) }
            if link != .idle || wantConnected { disconnect() }
        }
        if mode != "DMR" { dmr.disarm(); if dmr.wantConnected || dmr.link != .idle { dmr.disconnect() } }
        for rc in reflectorControllers where rc.mode.rawValue != mode {
            rc.unprepare()
            if rc.wantConnected || rc.link != .idle { rc.disconnect() }
        }
        settings.activeMode = mode
        if let v = settings.modeVolume[mode] { settings.volume = v }
        if let g = settings.modeMicGain[mode] { settings.micGainDB = g }
        syncM17TXReadiness()
        dmr.syncTXReadiness()
        for rc in reflectorControllers { rc.syncTXReadiness() }
        logEvent(.link, status: "Modo activo: \(mode)", proto: mode)
    }

    func disconnect() {
        wantConnected = false
        releasePTT(reason: "desconexión")
        guard let b = backend else { link = .idle; return }
        logEvent(.unlink, status: "Desconexión solicitada", destination: connectedTarget?.transmitDestination ?? "")
        Task { await b.disconnect() }
    }

    private func teardownBackend() {
        eventTask?.cancel(); eventTask = nil
        if let b = backend { Task { await b.suspend() } }
        backend = nil
        routing.backend = nil
        rxNow = nil
    }

    /// Cierre de la app, suspensión o pérdida de autorización: termina TX (con trama final) y desconecta.
    func shutdown() {
        dmr.shutdown()
        for rc in reflectorControllers { rc.shutdown() }
        activityLog.flushBlocking()           // 0.8.0: Last Heard pendiente de escribir
        stopMic()
        routing.txActive = false
        if let b = backend {
            let sem = DispatchSemaphore(value: 0)
            Task.detached { await b.suspend(); sem.signal() }
            _ = sem.wait(timeout: .now() + 1.0)     // margen para enviar la trama final y DISC
        }
        player.stop()
    }

    private func handle(_ ev: DVBackendEvent) {
        switch ev {
        case .link(let s):
            let was = link
            link = s
            defer { syncM17TXReadiness() }
            switch s {
            case .linked:
                if let r = selectedReflector, connectedTarget?.reflector == r.name { directory.markVerified(r) }
                lastWarning = nil
                logEvent(.link, status: "Enlazado (ACKN)", destination: connectedTarget?.transmitDestination ?? "")
            case .refused(let r):
                wantConnected = false
                logEvent(.error, status: "Rechazado: \(r)", destination: connectedTarget?.transmitDestination ?? "")
            case .retrying(let ms, let r):
                if was == .linked {
                    linkDrops += 1
                    logEvent(.error, status: "Enlace perdido (\(r)); reintento en \(ms / 1000) s", destination: connectedTarget?.transmitDestination ?? "")
                    if let n = flaps.noteDrop(at: Date()) {
                        let w = "Enlace inestable con \(connectedTarget?.reflector ?? "el reflector"): \(n) caídas en 5 min (último motivo: \(r)). "
                            + "Compruebe la red local, VPN o cortafuegos; el reflector debe enviar PING cada pocos segundos."
                        lastWarning = w
                        logEvent(.error, status: w, destination: connectedTarget?.transmitDestination ?? "")
                    }
                }
            case .idle:
                if was != .idle { logEvent(.unlink, status: "Desenlazado", destination: connectedTarget?.transmitDestination ?? "") }
                if !wantConnected { player.stop() }
            default: break
            }
            if s != .linked { releasePTT(reason: "enlace") }
        case .keepalive:
            lastKeepalive = Date()
        case .warning(let w):
            lastWarning = w
        case .rxStart(let i):
            rxNow = RXNow(streamID: i.streamID, source: i.source, destination: i.destination, codec: i.codec, encrypted: i.encrypted, started: Date())
            lastHeard.removeAll { $0 == i.source }; lastHeard.insert(i.source, at: 0)
            if lastHeard.count > 20 { lastHeard.removeLast() }
            var ev = ActivityEvent(start: Date(), direction: .rx, proto: "M17", backend: "autónomo",
                callsign: i.source, destination: i.destination, module: connectedTarget.map { String($0.module) } ?? "",
                kind: .voice, status: i.encrypted ? "cifrado (no reproducido)" : "en curso")
            ev.origin = .network; ev.via = connectedTarget?.reflector ?? ""
            rxActivityID = activityLog.begin(ev)
        case .rxAudio:
            break        // el audio va por audioSink
        case .rxEnd(_, let st):
            if let id = rxActivityID {
                activityLog.finish(id) { e in
                    e.status = st.endedByFlag ? "fin normal" : "fin por tiempo"
                    e.frames = Int(st.frames); e.lostFrames = Int(st.lost); e.duplicates = Int(st.duplicates)
                }
            }
            rxActivityID = nil
            rxNow = nil
            rxLevelDB = -120
        case .tx(let p):
            switch p {
            case .requested: txPhase = .requested
            case .localActive:
                txPhase = .active(since: Date()); totStart = Date(); txFrames = 0
                m17TX.txBegan(at: Date())
                var ev = ActivityEvent(start: Date(), direction: .tx, proto: "M17", backend: "autónomo",
                    callsign: settings.callsign.uppercased(), destination: connectedTarget?.transmitDestination ?? "",
                    module: connectedTarget.map { String($0.module) } ?? "", kind: .ownTX, status: "en curso")
                ev.origin = .local; ev.via = connectedTarget?.reflector ?? ""
                txActivityID = activityLog.begin(ev)
            case .ended(let r):
                routing.txActive = false
                player.duck = false
                totStart = nil
                m17TX.txEnded(byTOT: r == .timeout, pttStillHeld: pttHeld)
                txPhase = .ended(Self.text(r))
                if let id = txActivityID { activityLog.finish(id) { $0.status = "fin: \(Self.text(r))" } }
                txActivityID = nil
            case .acceptedByNetwork, .idle: break
            }
        }
    }

    static func text(_ r: DVTXEndReason) -> String {
        switch r {
        case .released: return "PTT soltado"
        case .timeout: return "TOT"
        case .linkLost: return "enlace perdido"
        case .disconnected: return "desconexión"
        case .refused: return "rechazada"
        case .suspended: return "suspensión"
        }
    }

    // MARK: TOT pre-warning (0.5.3)

    private func startTXWatch() {
        txWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.txWatchTick() }
        }
    }

    /// Polls every protocol's TX supervisor; plays one warning sound when 10 s of TOT remain.
    func txWatchTick() {
        let now = Date(), tot = settings.totSeconds
        let warnings = [m17TX.pollWarning(maxSeconds: tot, now: now), dmr.pollTOTWarning(maxSeconds: tot, now: now)]
            + reflectorControllers.map { $0.pollTOTWarning(maxSeconds: tot, now: now) }
        guard warnings.contains(true) else { return }
        NSSound(named: "Funk")?.play()
        logEvent(.signalling, status: "Aviso de TOT: quedan \(Int(TXSupervisor.warningLead)) s de transmisión", destination: "")
    }

    // MARK: PTT y TX

    var gateInput: TXGateInput {
        TXGateInput(armed: armed, link: link,
                    listenOnly: connectedTarget?.listenOnly ?? M17LinkMode.listenOnly(receiveOnly: settings.receiveOnly),
                    isLabHost: M17TXPolicy.isLabHost(connectedTarget?.host ?? selectedReflector?.host ?? ""),
                    labTXEnabled: !settings.receiveOnly, publicTXAuthorized: !settings.receiveOnly,
                    micPermission: micPermission, receiving: rxNow != nil, transmitting: routing.txActive)
    }
    /// 0.5.0: motivos en lenguaje de transceptor (sin «armar» ni AUTORIZO-TX).
    var txBlockers: [String] {
        var b: [String] = settings.receiveOnly ? ["Solo recepción activado (Ajustes → Transmisión)."] : []
        if let r = m17TX.blocker { b.insert(r, at: 0) }
        b += OperatorIdentity.missing(mode: "M17", callsign: settings.callsign)   // 0.9.0-rc4: no identity, no TX
        for r in TXGate.blockers(gateInput) {
            if r.hasPrefix("TX hacia reflectores públicos") || r.hasPrefix("TX de laboratorio") { continue }   // cubierto arriba
            if r.hasPrefix("Conexión solo de escucha") {
                if settings.receiveOnly { continue }        // LSTN is the expected mode with «Solo recepción»
                b.append("Conexión LSTN anterior: reconectando en modo CONN…"); continue
            }
            b.append(r == "TX no armada." ? (link == .linked ? "Preparando el micrófono…" : "Sin enlace con el reflector.") : r)
        }
        var seen = Set<String>(); return b.filter { seen.insert($0).inserted }
    }

    func setArmed(_ on: Bool) {
        if on {
            armingInFlight = true
            Task {
                micPermission = await MicCapture.requestPermission()
                armingInFlight = false
                guard micPermission else { lastWarning = "Sin permiso de micrófono."; return }
                guard link == .linked, !settings.receiveOnly, settings.activeMode == "M17" else { return }
                armed = true
                txPhase = .armedIdle
                startMic()
            }
        } else {
            releasePTT(reason: "desarmado")
            armed = false
            txPhase = .idle
            if !micTestActive { stopMic() }
        }
    }

    /// TX disponible en el modo activo (la que consulta el PTT de teclado).
    var txArmedForActiveMode: Bool {
        if settings.activeMode == "DMR" { return dmr.armed }
        if let rc = reflectorController { return rc.ready }
        return armed
    }
    /// Algún modo necesita el micrófono abierto (no se cierra al cambiar de modo si otro lo usa).
    var anyModeNeedsMic: Bool { armed || micTestActive || dmr.armed || reflectorControllers.contains { $0.ready } }

    func reportKeyPTTNotArmed() {
        switch settings.activeMode {
        case "DMR": dmr.noteKeyNotArmed()
        case _ where reflectorController != nil: reflectorController?.noteKeyNotReady()
        default: txPhase = .ended(txBlockers.first ?? "PTT no disponible")
        }
    }

    func pttDown(source: String = "ratón") {
        if settings.activeMode == "DMR" { dmr.pttDown(source: source); return }
        if let rc = reflectorController { rc.pttDown(source: source); return }
        guard !pttHeld else { return }
        if let r = m17TX.blocker { txPhase = .ended(r); return }
        guard armed else { txPhase = .ended(txBlockers.first ?? "PTT no disponible"); return }
        pttHeld = true
        debouncer.press(at: ProcessInfo.processInfo.systemUptime)
        pttPoll?.invalidate()
        pttPoll = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollPTT() }
        }
    }

    private func pollPTT() {
        guard pttHeld else { pttPoll?.invalidate(); pttPoll = nil; return }
        guard debouncer.poll(at: ProcessInfo.processInfo.systemUptime) else { return }
        pttPoll?.invalidate(); pttPoll = nil
        let blockers = txBlockers
        guard blockers.isEmpty, let b = backend else {
            txPhase = .ended(blockers.first ?? "sin backend")
            return
        }
        if micTestActive { setMicTest(false) }
        player.duck = true
        routing.txActive = true
        Task {
            do { try await b.beginTX() }
            catch {
                routing.txActive = false
                player.duck = false
                txPhase = .ended(error.localizedDescription)
                logEvent(.error, status: "TX denegada: \(error.localizedDescription)", destination: connectedTarget?.transmitDestination ?? "")
            }
        }
    }

    func pttUp() {
        if settings.activeMode == "DMR" { dmr.pttUp(); return }
        if let rc = reflectorController { rc.pttUp(); return }
        m17TX.pttReleased()
        guard pttHeld else { return }
        pttHeld = false
        let transmitted = debouncer.release()
        pttPoll?.invalidate(); pttPoll = nil
        if transmitted { releasePTT(reason: "PTT soltado") }
    }

    private func releasePTT(reason: String) {
        pttHeld = false
        _ = debouncer.release()
        guard routing.txActive else { return }
        routing.txActive = false
        if let b = backend { Task { await b.endTX() } }
    }

    func setMicTest(_ on: Bool) {
        if on {
            guard !routing.txActive else { return }
            Task {
                micPermission = await MicCapture.requestPermission()
                guard micPermission else { lastWarning = "Sin permiso de micrófono."; return }
                micTestActive = true
                routing.monitoring = true
                player.monitoring = true
                player.start(deviceUID: settings.outputUID)
                startMic()
            }
        } else {
            micTestActive = false
            routing.monitoring = false
            player.monitoring = false
            if !anyModeNeedsMic { stopMic() }
        }
    }

    func startMic() {
        let routing = self.routing, player = self.player
        mic.setHandlers(frame: { frame in
            if routing.txActive { routing.backend?.submitPCM(frame) }
            else if routing.dmrTX { routing.dmrSession?.submitPCM(frame) }
            else if routing.reflectorTX { routing.reflectorSession?.submitPCM(frame) }
            else if routing.monitoring { player.enqueueMonitor(frame) }
        }, level: { [weak self] rms, peak, _, clip in
            Task { @MainActor in self?.micLevelDB = rms; self?.micPeakDB = peak; self?.micClip = clip }
        })
        mic.start(deviceUID: settings.inputUID) { [weak self] err in
            if let err { Task { @MainActor in self?.lastWarning = err } }
        }
    }

    func stopMic() { mic.stop(); micLevelDB = -120; micPeakDB = -120 }
    private func restartMic() { mic.stop(); startMic() }

    // MARK: dispositivos

    func refreshDevices() {
        Task.detached {
            let i = AudioDevices.inputs(), o = AudioDevices.outputs()
            await MainActor.run { self.inputs = i; self.outputs = o }
        }
    }

    // MARK: directorio

    func refreshDirectory() {
        reflectors = directory.items
        directoryStatus = directory.status
    }

    func updateDirectory() {
        guard !directoryBusy else { return }
        directoryBusy = true
        let d = directory
        Task {
            _ = await d.update()
            self.refreshDirectory()
            self.directoryBusy = false
        }
    }

    func toggleFavorite(_ name: String) {
        if settings.favorites.contains(name) { settings.favorites.removeAll { $0 == name } } else { settings.favorites.append(name) }
    }

    func addCustomReflector(name: String, host: String, port: String) -> String? {
        guard let p = UInt16(port), p > 0 else { return "Puerto no válido." }
        do { try directory.saveUser(M17Reflector(name: name.uppercased(), host: host, port: p, info: "manual", origin: .user)) }
        catch { return error.localizedDescription }
        refreshDirectory()
        return nil
    }

    func forgetVerified(_ name: String) {
        directory.forgetVerified(name)
        refreshDirectory()
    }

    func removeCustomReflector(_ name: String) {
        try? directory.removeUser(name)
        refreshDirectory()
    }

    // MARK: actividad

    /// Eventos técnicos. Las repeticiones idénticas (misma clase, estado y destino) en 10 min se agrupan en una fila.
    /// 0.4.3: sin protocolo explícito, el del modo activo (antes «M17» fijo, también en DMR).
    func logEvent(_ kind: ActivityEvent.Kind, status: String, destination: String = "", proto: String? = nil) {
        let proto = proto ?? settings.activeMode
        let now = Date()
        switch coalescer.decide(kind: kind, status: status, destination: destination, at: now) {
        case .update(let id, let grouped, _):
            activityLog.finish(id, end: now) { $0.status = grouped }
        case .insert:
            var ev = ActivityEvent(start: now, end: now, direction: .unspecified, proto: proto, backend: "autónomo",
                                   callsign: settings.callsign.uppercased(), destination: destination,
                                   kind: kind, status: status)
            ev.origin = .unknown
            let id = activityLog.begin(ev)
            coalescer.inserted(id: id, kind: kind, status: status, destination: destination, at: now)
        }
    }

    /// Filtro vigente de Last Heard.
    var activityFilter: ActivityFilter {
        var f = ActivityFilter()
        f.section = activitySection; f.kinds = activityKinds; f.query = activityQuery
        f.protocols = activityProtocols; f.slot = activitySlot; f.destination = activityDestination
        return f
    }

    /// 0.8.0: filtra en memoria (sin SQL en el hilo principal). Se llama tras cada cambio del historial o del filtro.
    func reloadActivity() {
        activity = activityFilter.apply(activityLog.entries, limit: 1000)
    }

    /// Exporta todas las filas guardadas que cumplen el filtro (lectura en la cola de E/S del historial).
    func exportCSV(to url: URL) async throws {
        let rows = await activityLog.exportRows(activityFilter)
        let text = ActivityStore.csv(rows)
        try await Task.detached(priority: .utility) { try Data(text.utf8).write(to: url, options: .atomic) }.value
    }

    // MARK: sistema: suspensión, reactivación y cambios de red

    private func installSystemObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onSleep() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onWake() }
        })
        let pm = NWPathMonitor()
        pm.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.onPath(ok) }
        }
        pm.start(queue: DispatchQueue(label: "\(AppModel.storage.bundleID).path"))
        pathMonitor = pm
    }

    @ObservationIgnored private var resumeAfterWake = false

    private func onSleep() {
        dmr.onSleep()
        for rc in reflectorControllers { rc.onSleep() }
        resumeAfterWake = wantConnected
        releasePTT(reason: "suspensión")
        if armed { setArmed(false) }
        if let b = backend { Task { await b.suspend() } }
        logEvent(.unlink, status: "Suspensión del Mac: TX terminada y enlace cerrado")
    }

    private func onWake() {
        dmr.onWake()
        for rc in reflectorControllers { rc.onWake() }
        if resumeAfterWake { resumeAfterWake = false; connect(reason: "reactivación del Mac") }
    }

    /// La red volvió tras una caída real: se reconecta ya en vez de esperar al siguiente reintento del núcleo.
    /// Antirrebote (PathReconnectGate): los rebotes breves de interfaces virtuales ya no generan conexiones nuevas.
    private func onPath(_ ok: Bool) {
        var waiting = self.link == .idle
        if case .retrying = self.link { waiting = true }
        if ok { dmr.networkChanged(satisfied: true); for rc in reflectorControllers { rc.networkChanged(satisfied: true) } }
        if pathGate.update(satisfied: ok, at: ProcessInfo.processInfo.systemUptime, wantConnected: wantConnected, waitingRetry: waiting) {
            connect(reason: "la red volvió")
        }
    }

    // MARK: YSF / NXDN: estación, directorios e identificación (0.5.0)

    /// Indicativo de la estación para YSF/NXDN: el de Ajustes o, si falta, el del perfil DMR. Nunca uno inventado.
    /// 0.9.0-rc4: saves the first-launch identity. `callsign` nil = «Más tarde» (nothing changes; TX stays blocked).
    /// The DMR ID and callsign fill only DMR profiles that do not have their own yet; nothing connects or transmits.
    func finishOnboarding(callsign: String?, dmrID: UInt32, nxdnID: Int) {
        var s = settings
        if let raw = callsign {
            let cs = raw.trimmingCharacters(in: .whitespaces).uppercased()
            s.callsign = cs
            for i in s.dmrProfiles.indices {
                if s.dmrProfiles[i].callsign.isEmpty { s.dmrProfiles[i].callsign = cs }
                if dmrID > 0 && s.dmrProfiles[i].dmrID == 0 { s.dmrProfiles[i].dmrID = dmrID }
            }
            if nxdnID > 0 { s.nxdnID = nxdnID }
        }
        s.onboardingDone = true
        settings = s
        onboardingVisible = false
    }

    var stationCallsign: String {
        let c = settings.callsign.trimmingCharacters(in: .whitespaces).uppercased()
        return c.isEmpty ? settings.dmrProfile.callsign.uppercased() : c
    }

    /// Favoritos sugeridos (HP3ICC / Chiriquí Link y redes latinas), con datos verificados el 2026-12-10 en los
    /// listados de Pi-Star (fuente DVRef). Se usan solo si el directorio aún no tiene la entrada; no se conectan solos.
    static let suggestedYSF: [HostEntry] = [
        HostEntry(proto: .ysf, designator: "24542", name: "PA-Chiriqui-Link", info: "Chiriqui-Link", host: "190.140.37.105", port: 42000, country: "PA", source: "sugerido (HP3ICC)"),
        HostEntry(proto: .ysf, designator: "09140", name: "XX-ARCA", info: "ARCA Net", host: "47.156.49.62", port: 42000, source: "sugerido"),
        HostEntry(proto: .ysf, designator: "31113", name: "US-SOMOSLATINOS", info: "SOMOS LATINOS", host: "66.168.193.157", port: 42080, country: "US", source: "sugerido"),
    ]
    /// P25: no suggested reflector is hard-coded (none verified for this station); the directory comes from Pi-Star
    /// (DVRef data) or from manual hosts.
    static let suggestedP25: [HostEntry] = [
        HostEntry(proto: .p25, designator: "7144", name: "Chiriquí Link", host: "p25-hp3.2ham.link", port: 41000, country: "PA", source: "sugerido (HP3ICC)"),
    ]
    /// D-STAR Chiriquí-Link (HP3ICC): DCS744 and XRF744 at 190.140.37.105 in the Pi-Star lists (checked 2026-12-28).
    static let suggestedDStar: [HostEntry] = [
        HostEntry(proto: .dcs, designator: "DCS744", name: "Chiriquí Link", host: "190.140.37.105", port: 30051, country: "PA", source: "sugerido (HP3ICC)"),
        HostEntry(proto: .dextra, designator: "XRF744", name: "Chiriquí Link", host: "190.140.37.105", port: 30001, country: "PA", source: "sugerido (HP3ICC)"),
    ]
    /// FCS: no suggested room (the operator picks one from the FCSRooms directory).
    static let suggestedFCS: [HostEntry] = []
    /// AllStarLink Parrot, node 2002 (allmondb); its address is looked up in DNS when connecting.
    static let suggestedASL: [HostEntry] = [
        HostEntry(proto: .allstar, designator: "2002", name: "Parrot", info: "AllStarLink Parrot", host: HostParser.allstarHost("2002"),
                  port: 4569, source: "sugerido"),
    ]
    static let suggestedNXDN: [HostEntry] = [
        HostEntry(proto: .nxdn, designator: "7144", name: "Chiriquí Link", host: "nxdn-hp3.2ham.link", port: 41400, country: "PA", source: "sugerido (HP3ICC)"),
        HostEntry(proto: .nxdn, designator: "9140", name: "ARCA", host: "nxdn.radioarca.net", port: 41400, source: "sugerido"),
    ]

    /// Nombre a mostrar del origen: YSF trae indicativo; NXDN y P25 traen un ID que se resuelve con RadioID (NXDN: base
    /// NXDN; P25: base DMR, porque el ID P25 de aficionado suele ser el DMR ID) o se muestra tal cual, sin inventarlo.
    func displayName(for c: ReflectorCall, mode: ReflectorMode) -> String {
        guard mode != .ysf, let id = c.sourceID else { return c.source }
        if let r = radioID.lookup(id, kind: mode == .nxdn ? .nxdn : .dmr) { return r.callsign }
        return "ID \(id)"
    }
    func radioName(for c: ReflectorCall, mode: ReflectorMode) -> String {
        guard mode != .ysf, let id = c.sourceID, let r = radioID.lookup(id, kind: mode == .nxdn ? .nxdn : .dmr) else { return "" }
        return [r.name, r.country].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    func dmrCallsign(_ id: UInt32) -> String { radioID.lookup(id, kind: .dmr)?.callsign ?? "" }

    func updateHosts(_ p: HostProtocol? = nil) {
        guard !hostsBusy else { return }
        hostsBusy = true
        let h = hosts, protos: [HostProtocol] = p.map { [$0] } ?? [.ysf, .nxdn, .p25, .fcs, .allstar, .dextra, .dplus, .dcs], v = Self.version
        Task.detached(priority: .utility) {
            for x in protos { _ = await h.update(x, version: v) }
            await MainActor.run { self.hostsBusy = false; self.hostsRevision += 1 }
        }
    }

    func saveManualHost(_ e: HostEntry) -> String? {
        do { try hosts.saveManual(e) } catch { return error.localizedDescription }
        hostsRevision += 1
        return nil
    }
    func removeManualHost(_ p: HostProtocol, _ designator: String) { try? hosts.removeManual(p, designator: designator); hostsRevision += 1 }

    func updateRadioID(force: Bool = false) {
        let r = radioID, v = Self.version
        radioIDStatus = r.status
        let kinds = RadioIDKind.allCases.filter { force || r.needsUpdate($0) }
        guard !kinds.isEmpty else { return }
        // El llavero solo se consulta cuando de verdad hay que descargar (y solo si el usuario guardó una clave).
        let token: String? = Keychain.hasPassword(service: Self.radioIDKeychainService, account: "token")
            ? ((try? Keychain.password(service: Self.radioIDKeychainService, account: "token")) ?? nil) : nil
        Task.detached(priority: .utility) {
            for k in kinds { try? await r.update(k, token: token, version: v) }
            await MainActor.run { self.radioIDStatus = r.status }
        }
    }
    static var radioIDKeychainService: String { storage.keychainRadioID }

    /// Actualización automática configurable: directorios cada N horas (0 = manual) y RadioID como mucho a diario.
    func scheduleAutoUpdates() {
        autoUpdateTimer?.invalidate(); autoUpdateTimer = nil
        if settings.hostAutoUpdateHours > 0 {
            let due = [HostProtocol.ysf, .nxdn, .p25, .fcs, .allstar, .dextra, .dplus, .dcs].contains { p in
                hosts.status(p).lastUpdate.map { Date().timeIntervalSince($0) > Double(settings.hostAutoUpdateHours) * 3600 } ?? true
            }
            if due { updateHosts() }
        }
        if settings.radioIDAutoUpdate { updateRadioID() }
        autoUpdateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.hostAutoUpdateHours > 0 {
                    let stale = [HostProtocol.ysf, .nxdn, .p25, .fcs, .allstar, .dextra, .dplus, .dcs].contains { p in
                        self.hosts.status(p).lastUpdate.map { Date().timeIntervalSince($0) > Double(self.settings.hostAutoUpdateHours) * 3600 } ?? true
                    }
                    if stale { self.updateHosts() }
                }
                if self.settings.radioIDAutoUpdate { self.updateRadioID() }
            }
        }
    }

    // MARK: diagnóstico de vocoders

    /// Banco de rendimiento de los tres vocoders MBE (fuera del hilo principal; ~1 s en total).
    func runVocoderBenchmark() {
        guard !vocoderBenchBusy else { return }
        vocoderBenchBusy = true
        Task.detached(priority: .utility) {
            let r = VocoderKind.allCases.compactMap { VocoderEngine.benchmark($0, frames: 500) }
            await MainActor.run {
                self.vocoderBench = r
                self.vocoderBenchBusy = false
            }
        }
    }
}

enum M17Validation {
    static func callsignProblem(_ s: String) -> String? {
        let c = s.trimmingCharacters(in: .whitespaces).uppercased()
        if c.isEmpty { return "Indique su indicativo en Ajustes." }
        if c.count > 9 { return "El indicativo M17 admite como máximo 9 caracteres." }
        let ok = c.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "/" || $0 == "." || $0 == " " }
        return ok ? nil : "El indicativo contiene caracteres no válidos en M17."
    }
    static func isModule(_ s: String) -> Bool {
        let m = s.uppercased()
        return m.count == 1 && ("A"..."Z").contains(m.first!)
    }
}
