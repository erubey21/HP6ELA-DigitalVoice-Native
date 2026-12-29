// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DVActivity
import DVAppState
import DVAudioEngine
import DVBackend
import DVDirectory
import DVDMR
import DVLocalBackend
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var showDirectory = false

    var body: some View {
        // 0.3.0: distribución horizontal en tres columnas (enlace y recepción · transmisión · Gateway Activity) bajo una
        // tira de modos. En pantallas estrechas la columna de transmisión se integra en la primera.
        VStack(spacing: 0) {
            HeaderBar(showDirectory: $showDirectory)
            ModeStrip()
            Divider()
            GeometryReader { g in
                let wide = g.size.width >= 1250
                let dmrMode = model.settings.activeMode == "DMR"
                let rc = model.reflectorController
                HSplitView {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let rc {
                                ReflectorCard(rc: rc)
                                ReflectorRXPanel(rc: rc)
                                if !wide { ReflectorTXPanel(rc: rc) }
                            } else if dmrMode {
                                DMRCard()
                                DMRRXPanel()
                                if !wide { DMRTXPanel() }
                            } else {
                                M17Card(showDirectory: $showDirectory)
                                RXPanel()
                                if !wide { TXPanel() }
                            }
                        }
                        .padding(12)
                    }
                    .frame(minWidth: 360, idealWidth: 400, maxWidth: 520)
                    if wide {
                        ScrollView {
                            if let rc { ReflectorTXPanel(rc: rc).padding(12) }
                            else if dmrMode { DMRTXPanel().padding(12) } else { TXPanel().padding(12) }
                        }
                        .frame(minWidth: 340, idealWidth: 380, maxWidth: 480)
                    }
                    ActivityPanel()
                        .frame(minWidth: 480)
                }
            }
        }
        .sheet(isPresented: $showDirectory) { DirectoryView().environment(model) }
        .sheet(isPresented: Binding(get: { model.onboardingVisible }, set: { model.onboardingVisible = $0 })) {
            OnboardingView().environment(model).interactiveDismissDisabled()
        }
        .background(PTTKeyCatcher())
    }
}

// MARK: encabezado

struct HeaderBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showDirectory: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right").font(.title2)
            // 0.4.3: el encabezado sigue el modo activo (en 0.4.2 mostraba siempre M17 y el enlace M17).
            let dmrMode = model.settings.activeMode == "DMR"
            let rc = model.reflectorController
            let call = dmrMode ? model.settings.dmrProfile.callsign : (rc != nil ? model.stationCallsign : model.settings.callsign)
            VStack(alignment: .leading, spacing: 2) {
                Text(call.isEmpty ? "Sin indicativo" : call.uppercased()).font(.headline)
                Text(headerDetail(dmrMode: dmrMode, rc: rc))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let rc { ReflectorLinkBadge(mode: rc.mode, state: rc.link, txActive: rc.txActive) }
            else if dmrMode { DMRLinkBadge(state: model.dmr.link, txActive: model.dmr.txActive) } else { LinkBadge(state: model.link) }
            Button { showDirectory = true } label: { Label("Directorio", systemImage: "list.bullet.rectangle") }
            SettingsLink { Label("Ajustes", systemImage: "gearshape") }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// 0.5.0: modo, destino y versión del modo ACTIVO.
    private func headerDetail(dmrMode: Bool, rc: ReflectorController?) -> String {
        if let rc { return "Modo AUTÓNOMO · \(rc.mode.title) · \(rc.destinationLabel) · native \(AppModel.version)" }
        if dmrMode { return "Modo AUTÓNOMO · DMR · \(model.settings.dmrProfile.host) · TG \(model.settings.dmrTG) · native \(AppModel.version)" }
        return "Modo AUTÓNOMO · M17 · \(model.connectedTarget?.transmitDestination ?? model.settings.reflector) · native \(AppModel.version)"
    }
}

/// Estado del enlace DMR en el encabezado (0.4.3).
struct DMRLinkBadge: View {
    let state: DMRLinkState
    let txActive: Bool
    var body: some View {
        let (text, color): (String, Color) = {
            if txActive, state == .connected { return ("DMR · TX ACTIVA", .red) }
            switch state {
            case .idle: return ("DMR desconectado", .secondary)
            case .connecting: return ("DMR conectando…", .orange)
            case .connected: return ("DMR conectado", .green)
            case .retrying(let ms, _): return ("DMR: reintento en \(ms / 1000) s", .orange)
            case .refused: return ("DMR rechazado", .red)
            }
        }()
        Label(text, systemImage: "circle.fill")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(color)
            .font(.callout.weight(.semibold))
            .accessibilityLabel("Estado del enlace: \(text)")
    }
}

struct LinkBadge: View {
    let state: DVLinkState
    var body: some View {
        let (text, color): (String, Color) = {
            switch state {
            case .idle: return ("Desconectado", .secondary)
            case .connecting: return ("Conectando…", .orange)
            case .linked: return ("Enlazado", .green)
            case .retrying(let ms, _): return ("Reintento en \(ms / 1000) s", .orange)
            case .refused(let r): return ("Rechazado: \(r)", .red)
            case .disconnecting: return ("Desconectando…", .orange)
            }
        }()
        Label(text, systemImage: "circle.fill")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(color)
            .font(.callout.weight(.semibold))
            .accessibilityLabel("Estado del enlace: \(text)")
    }
}

// MARK: tarjeta M17

struct M17Card: View {
    @Environment(AppModel.self) private var model
    @Binding var showDirectory: Bool

    var body: some View {
        @Bindable var m = model
        GroupBox("M17 · autónomo") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Reflector", selection: $m.settings.reflector) {
                        if model.selectedReflector == nil { Text(model.settings.reflector).tag(model.settings.reflector) }
                        let favs = model.reflectors.filter { model.settings.favorites.contains($0.name) }
                        if !favs.isEmpty {
                            Section("Favoritos") { ForEach(favs) { r in Text("★ \(r.name)").tag(r.name) } }
                        }
                        Section("Todos") { ForEach(model.reflectors) { r in Text(r.name).tag(r.name) } }
                    }
                    .frame(maxWidth: 260)
                    Picker("Módulo", selection: $m.settings.module) {
                        ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init), id: \.self) { Text($0).tag($0) }
                    }
                    .frame(width: 110)
                }
                if let r = model.selectedReflector {
                    Text("\(r.host):\(r.port)\(r.info.isEmpty ? "" : " · \(r.info)") · origen: \(r.origin.rawValue)")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text(model.settings.receiveOnly
                     ? "Conexión LSTN (solo escucha) porque «Solo recepción» está activado."
                     : "Conexión CONN: el PTT funciona en cuanto hay enlace, como en DMR, YSF y NXDN.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Conectar al abrir la aplicación", isOn: $m.settings.autoConnect)
                HStack {
                    if model.link == .idle || isRefused {
                        Button("Conectar") { model.connect() }
                            .keyboardShortcut("k", modifiers: .command)
                            .disabled(!model.canConnect)
                    } else {
                        Button("Desconectar") { model.disconnect() }
                            .keyboardShortcut("k", modifiers: [.command, .shift])
                    }
                    Button("Directorio…") { showDirectory = true }
                    Spacer()
                    if let k = model.lastKeepalive {
                        Text("keepalive \(k.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let w = model.lastWarning { Text(w).font(.caption).foregroundStyle(.orange) }
                if let p = M17Validation.callsignProblem(model.settings.callsign) { Text(p).font(.caption).foregroundStyle(.orange) }
                Text("UDP sin cifrado: el tráfico M17 viaja en claro, a diferencia del túnel SSH del modo remoto.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(4)
        }
    }

    private var isRefused: Bool { if case .refused = model.link { return true }; return false }
}

// MARK: RX

struct RXPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        GroupBox("Recepción") {
            VStack(alignment: .leading, spacing: 8) {
                if let rx = model.rxNow {
                    HStack {
                        Image(systemName: "waveform").foregroundStyle(.green)
                        Text(rx.source).font(.title3.monospaced().weight(.bold))
                        Text("→ \(rx.destination)").foregroundStyle(.secondary)
                        Spacer()
                        Text(rx.codec).font(.caption)
                    }
                    if rx.encrypted { Text("Flujo cifrado: no se reproduce.").foregroundStyle(.orange).font(.caption) }
                } else {
                    Text(model.link == .linked ? "En escucha" : "Sin enlace").foregroundStyle(.secondary)
                }
                LevelBar(db: model.rxLevelDB, label: "Nivel RX")
                HStack {
                    Image(systemName: "speaker.wave.2")
                    Slider(value: $m.settings.volume, in: 0...1)
                    Toggle("Silencio", isOn: $m.muted).toggleStyle(.checkbox)
                }
                Picker("Salida", selection: $m.settings.outputUID) {
                    Text("Predeterminada del sistema").tag(String?.none)
                    ForEach(model.outputs) { d in Text(d.name).tag(Optional(d.uid)) }
                }
                if !model.lastHeard.isEmpty {
                    Text("Últimos: " + model.lastHeard.prefix(6).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
    }
}

struct LevelBar: View {
    let db: Double
    let label: String
    var body: some View {
        let f = max(0, min(1, (db + 60) / 60))
        HStack {
            Text(label).font(.caption).frame(width: 64, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 3).fill(db > -3 ? Color.red : (db > -12 ? Color.yellow : Color.green))
                        .frame(width: g.size.width * f)
                }
            }
            .frame(height: 8)
            Text(db <= -119 ? "—" : String(format: "%.0f dBFS", db)).font(.caption.monospacedDigit()).frame(width: 64, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(db <= -119 ? "sin señal" : String(format: "%.0f dBFS", db))")
    }
}

// MARK: TX

struct TXPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        GroupBox("Transmisión") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Destino efectivo:")
                    Text(model.connectedTarget?.transmitDestination ?? "—").font(.body.monospaced().weight(.semibold))
                    Spacer()
                    Text(model.connectedTarget.map { M17TXPolicy.isLabHost($0.host) ? "laboratorio" : "PÚBLICO" } ?? "")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(model.connectedTarget.map { M17TXPolicy.isLabHost($0.host) } == true ? Color.blue : Color.red)
                }
                Picker("Micrófono", selection: $m.settings.inputUID) {
                    Text("Predeterminado del sistema").tag(String?.none)
                    ForEach(model.inputs) { d in Text(d.name).tag(Optional(d.uid)) }
                }
                HStack {
                    Text("Ganancia").font(.caption)
                    Slider(value: $m.settings.micGainDB, in: -12...12, step: 1)
                    Text(String(format: "%+.0f dB", model.settings.micGainDB)).font(.caption.monospacedDigit()).frame(width: 48)
                }
                LevelBar(db: model.micLevelDB, label: "Micrófono")
                if model.micClip { Text("El micrófono satura: baje la ganancia de entrada del sistema.").font(.caption).foregroundStyle(.red) }
                HStack {
                    Toggle("Prueba de micrófono (sin transmitir)", isOn: Binding(get: { model.micTestActive }, set: { model.setMicTest($0) }))
                        .disabled(model.pttHeld)
                }
                HStack(alignment: .center, spacing: 14) {
                    PTTButton(enabled: model.txBlockers.isEmpty || model.pttHeld)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.txPhase.label).font(.headline)
                            .foregroundStyle(isActive ? Color.red : Color.primary)
                        TOTCountdown(start: model.totStart)
                        Text("Atajo: \(model.settings.pttShortcut.display) (mantener)").font(.caption)
                        Text("M17 no confirma la recepción: «TX local activa» significa tramas enviadas, no aceptadas.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                let blockers = model.txBlockers
                if !blockers.isEmpty && !model.pttHeld {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(blockers, id: \.self) { b in Label(b, systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .padding(4)
        }
    }
}

extension TXPanel {
    var isActive: Bool { if case .active = model.txPhase { return true }; return false }
}

/// Remaining TOT time, shown by every protocol panel (0.5.3: shared; red during the last 10 s).
struct TOTCountdown: View {
    @Environment(AppModel.self) private var model
    let start: Date?
    var body: some View {
        if let start {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let c = TOTClock(maxSeconds: model.settings.totSeconds, startedAt: start)
                Text("TOT \(TOTClock.format(c.remaining(at: ctx.date)))")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(c.isWarning(at: ctx.date) ? Color.red : Color.primary)
            }
        } else {
            Text("TOT \(TOTClock.format(TimeInterval(model.settings.totSeconds)))").font(.body.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct PTTButton: View {
    @Environment(AppModel.self) private var model
    let enabled: Bool
    @State private var pressing = false

    var body: some View {
        let active: Bool = { if case .active = model.txPhase { return true }; return false }()
        Text("PTT")
            .font(.title.weight(.heavy))
            .frame(width: 120, height: 70)
            .background(active ? Color.red : (enabled ? Color.accentColor : Color.secondary.opacity(0.25)),
                        in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(enabled ? Color.white : Color.secondary)
            .scaleEffect(pressing ? 0.97 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { (_: DragGesture.Value) in
                    guard enabled, !pressing else { return }
                    pressing = true
                    model.pttDown()
                }
                .onEnded { (_: DragGesture.Value) in
                    guard pressing else { return }
                    pressing = false
                    model.pttUp()
                })
            .onDisappear { if pressing { pressing = false; model.pttUp() } }
            .accessibilityLabel(active ? "Transmitiendo" : "PTT")
            .accessibilityAddTraits(.isButton)
            .help(enabled ? "Mantenga pulsado para transmitir" : "PTT bloqueado: vea los motivos debajo")
    }
}

/// PTT por teclado (mantener). Solo con TX armada y sin un campo de texto activo; ignora la autorrepetición.
struct PTTKeyCatcher: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.view = v
        context.coordinator.install(model: model)
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }

    /// 0.4.3: decisión en DVAppState.PTTKeyPolicy (probada con XCTest). Usa el armado del MODO ACTIVO (en 0.4.2 solo
    /// miraba el de M17, por eso la barra espaciadora no transmitía en DMR) y, con la TX armada, la tecla es PTT aunque un
    /// campo de texto tenga el foco. Solo actúa en la ventana principal (no en Ajustes, donde se graba el atajo).
    @MainActor final class Coordinator {
        private var monitor: Any?
        private var held = false
        weak var view: NSView?
        func install(model: AppModel) {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak model] ev in
                guard let self, let model else { return ev }
                if let w = self.view?.window, let ew = ev.window, ew !== w { return ev }
                let sc = model.settings.pttShortcut
                let down = ev.type == .keyDown
                // Al soltar basta la tecla (los modificadores pueden haberse soltado antes).
                let match = down ? sc.matches(keyCode: ev.keyCode, modifiers: ev.modifierFlags.rawValue) : ev.keyCode == sc.keyCode
                let ctx = PTTKeyContext(matchesShortcut: match, isKeyDown: down, isRepeat: down && ev.isARepeat,
                                        armed: model.txArmedForActiveMode, pttHeld: self.held,
                                        textFieldFocused: NSApp.keyWindow?.firstResponder is NSText)
                switch PTTKeyPolicy.action(ctx) {
                case .press: self.held = true; model.pttDown(source: "teclado"); return nil
                case .release: self.held = false; model.pttUp(); return nil
                case .consume: return nil
                case .passThrough: return ev
                case .notArmed: model.reportKeyPTTNotArmed(); return ev
                }
            }
        }
        func remove() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }
}

// MARK: Last Heard (Gateway Activity)

/// 0.8.0: Last Heard rediseñado. Una fila por comunicación, actualizada en vivo; filtros por protocolo, ranura,
/// destino y texto; columnas ocultables (clic derecho en la cabecera, se recuerdan); exportación CSV en segundo plano.
/// «—» = métrica no disponible para ese protocolo (nunca se inventa RSSI ni BER).
struct ActivityPanel: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<ActivityEvent.ID>()
    @State private var exportError: String?
    @State private var exporting = false
    @State private var columns = TableColumnCustomization<ActivityEvent>()
    @AppStorage("lastHeardColumns.v1") private var columnsData = Data()

    static let protocols = NetworkModes.all

    var body: some View {
        @Bindable var m = model
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Last Heard").font(.headline)
                Picker("Vista", selection: $m.activitySection) {
                    ForEach(ActivitySection.allCases) { s in Text(s.rawValue).tag(s) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                let live = model.activityLog.onAir
                if !live.isEmpty {
                    Label(live.count > 1 ? "\(live.count) en el aire" : "1 en el aire", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.green)
                }
                Spacer()
                Button(exporting ? "Exportando…" : "CSV…") { exportCSV() }.disabled(exporting)
            }
            HStack(spacing: 8) {
                Menu(model.activityProtocols.isEmpty ? "Protocolos: todos" : "Protocolos: \(model.activityProtocols.sorted().joined(separator: ", "))") {
                    ForEach(Self.protocols, id: \.self) { p in
                        Toggle(p, isOn: Binding(get: { model.activityProtocols.contains(p) },
                                                set: { on in if on { model.activityProtocols.insert(p) } else { model.activityProtocols.remove(p) } }))
                    }
                    Divider()
                    Button("Todos") { model.activityProtocols = [] }
                }
                .frame(width: 170)
                Picker("Ranura", selection: $m.activitySlot) {
                    Text("TS: todas").tag("")
                    Text("TS1").tag("TS1")
                    Text("TS2").tag("TS2")
                }
                .labelsHidden().frame(width: 100)
                Menu("Clases") {
                    ForEach(ActivityEvent.Kind.allCases.filter { model.activitySection.kinds?.contains($0) ?? true }, id: \.self) { k in
                        Toggle(k.rawValue, isOn: Binding(get: { model.activityKinds.contains(k) },
                                                         set: { on in if on { model.activityKinds.insert(k) } else { model.activityKinds.remove(k) } }))
                    }
                    Divider()
                    Button("Todas") { model.activityKinds = [] }
                }
                .frame(width: 80)
                TextField("Destino (TG, sala, DG-ID…)", text: $m.activityDestination).textFieldStyle(.roundedBorder).frame(minWidth: 110, maxWidth: 170)
                TextField("Buscar indicativo, nombre, ID…", text: $m.activityQuery).textFieldStyle(.roundedBorder).frame(minWidth: 140, maxWidth: 220)
            }
            ActivityTable(rows: model.activity, selection: $selection, columns: $columns)
            if let s = model.storageError { Text(s).font(.caption).foregroundStyle(.red) }
            if let e = exportError { Text(e).font(.caption).foregroundStyle(.red) }
            Text(model.activitySection == .technical
                 ? "Eventos técnicos idénticos en 10 min se agrupan en una fila («×N · último hh:mm:ss»)."
                 : "Pérdida = paquetes de red no recibidos (no es BER de RF). BER: solo DMR, estimada con la FEC AMBE+2. RSSI: solo si el equipo de origen lo informa. «—» = no disponible. Clic derecho en la cabecera para ocultar columnas.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .onAppear {
            if let c = try? JSONDecoder().decode(TableColumnCustomization<ActivityEvent>.self, from: columnsData) { columns = c }
        }
        .onChange(of: columns) { _, c in
            if let d = try? JSONEncoder().encode(c) { columnsData = d }
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "last-heard-\(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task { @MainActor in
            do { try await model.exportCSV(to: url); exportError = nil } catch { exportError = "No se pudo exportar: \(error.localizedDescription)" }
            exporting = false
        }
    }
}

/// La tabla, aparte para que el verificador de tipos trabaje menos. Hasta 10 columnas por bloque (Group).
struct ActivityTable: View {
    let rows: [ActivityEvent]
    @Binding var selection: Set<ActivityEvent.ID>
    @Binding var columns: TableColumnCustomization<ActivityEvent>

    var body: some View {
        Table(rows, selection: $selection, columnCustomization: $columns) {
            Group {
                TableColumn("Fecha") { (e: ActivityEvent) in Text(Self.dateText(e.start)) }.width(min: 70, ideal: 84).customizationID("fecha")
                TableColumn("Hora") { (e: ActivityEvent) in Text(Self.timeText(e.start)).monospacedDigit() }.width(min: 60, ideal: 70).customizationID("hora")
                TableColumn("RX/TX") { (e: ActivityEvent) in Text(e.direction.rawValue).foregroundStyle(e.direction == .tx ? Color.red : Color.primary) }.width(min: 36, ideal: 44).customizationID("rxtx")
                TableColumn("Protocolo") { (e: ActivityEvent) in Text(e.proto) }.width(min: 50, ideal: 60).customizationID("proto")
                TableColumn("Indicativo") { (e: ActivityEvent) in Text(e.callsign).monospaced() }.width(min: 70, ideal: 90).customizationID("indicativo")
                TableColumn("Nombre") { (e: ActivityEvent) in Text(e.name).lineLimit(1).help(e.name) }.width(min: 60, ideal: 110).customizationID("nombre")
                TableColumn("ID") { (e: ActivityEvent) in Text(e.digitalID).monospacedDigit() }.width(min: 50, ideal: 70).customizationID("id")
                TableColumn("Destino") { (e: ActivityEvent) in Text(Self.destinationText(e)).lineLimit(1).help(e.destination) }.width(min: 70, ideal: 100).customizationID("destino")
                TableColumn("TS") { (e: ActivityEvent) in Text(e.timeslot.isEmpty ? "—" : e.timeslot) }.width(min: 30, ideal: 36).customizationID("ts")
                TableColumn("Origen") { (e: ActivityEvent) in Text(Self.originText(e)).help(e.via.isEmpty ? e.origin.title : "\(e.origin.title) · \(e.via)") }.width(min: 44, ideal: 56).customizationID("origen")
            }
            Group {
                TableColumn("Duración") { (e: ActivityEvent) in DurationCell(event: e) }.width(min: 56, ideal: 64).customizationID("duracion")
                TableColumn("Pérdida") { (e: ActivityEvent) in Text(RXMetrics.text(percent: e.lossPercent)).monospacedDigit() }.width(min: 50, ideal: 60).customizationID("perdida")
                TableColumn("Jitter") { (e: ActivityEvent) in Text(RXMetrics.text(ms: e.jitterMs)).monospacedDigit() }.width(min: 50, ideal: 60).customizationID("jitter")
                TableColumn("Nivel") { (e: ActivityEvent) in Text(RXMetrics.text(dbfs: e.levelDBFS)).monospacedDigit() }.width(min: 60, ideal: 74).customizationID("nivel")
                TableColumn("BER") { (e: ActivityEvent) in Text(RXMetrics.text(ber: e.ber)).monospacedDigit() }.width(min: 40, ideal: 56).customizationID("ber")
                TableColumn("RSSI") { (e: ActivityEvent) in Text(RXMetrics.text(rssi: e.rssiDBm)).monospacedDigit() }.width(min: 44, ideal: 60).customizationID("rssi")
                TableColumn("Estado") { (e: ActivityEvent) in StatusCell(event: e) }.width(min: 100, ideal: 220).customizationID("estado")
                TableColumn("Módulo") { (e: ActivityEvent) in Text(e.module) }.width(min: 40, ideal: 50).customizationID("modulo").defaultVisibility(.hidden)
                TableColumn("Tipo") { (e: ActivityEvent) in Text(e.kind.rawValue) }.width(min: 60, ideal: 90).customizationID("tipo").defaultVisibility(.hidden)
                TableColumn("Backend") { (e: ActivityEvent) in Text(e.backend) }.width(min: 60, ideal: 70).customizationID("backend").defaultVisibility(.hidden)
            }
        }
    }

    static func dateText(_ d: Date) -> String { d.formatted(.dateTime.day().month().year()) }
    static func timeText(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()) }
    static func destinationText(_ e: ActivityEvent) -> String { e.module.isEmpty ? e.destination : "\(e.destination) · \(e.module)" }
    static func originText(_ e: ActivityEvent) -> String { e.concurrent ? "\(e.origin.rawValue) ⧉" : e.origin.rawValue }
}

/// Duración: en vivo (cada segundo) mientras la comunicación está en el aire.
struct DurationCell: View {
    let event: ActivityEvent
    var body: some View {
        if event.onAir {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(String(format: "%.0f s", ctx.date.timeIntervalSince(event.start))).monospacedDigit().foregroundStyle(.green)
            }
        } else {
            Text(event.duration.map { String(format: "%.1f s", $0) } ?? "—").monospacedDigit()
        }
    }
}

struct StatusCell: View {
    let event: ActivityEvent
    var body: some View {
        if event.onAir {
            Text("● en el aire" + (event.concurrent ? " (simultánea)" : "")).foregroundStyle(.green).lineLimit(1).help(event.status)
        } else {
            Text(event.status).lineLimit(1).help(event.status)
        }
    }
}
