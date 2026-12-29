// SPDX-License-Identifier: GPL-3.0-or-later
// Interfaz de los modos YSF DN y NXDN (fase E), con la misma identidad visual y las mismas herramientas que DMR:
// estado del enlace, destino, favoritos, directorio, RX/TX, nivel de micrófono y de recepción, contadores, motivo exacto
// del bloqueo de TX y diagnóstico copiable (sin contraseñas). Solo se muestran datos que el protocolo entrega.
import AppKit
import DVAllStar
import DVBackend
import DVCredentials
import DVDirectory
import DVDSTAR
import DVYSF
import SwiftUI

struct ReflectorLinkBadge: View {
    let mode: ReflectorMode
    let state: ReflectorLinkState
    let txActive: Bool
    var body: some View {
        let (text, color): (String, Color) = {
            if txActive, state.isLinked { return ("\(mode.title) · TX ACTIVA", .red) }
            switch state {
            case .idle: return ("\(mode.title) desconectado", .secondary)
            case .linking: return ("\(mode.title) enlazando…", .orange)
            case .linked: return ("\(mode.title) enlazado", .green)
            case .retrying(let ms, _): return ("\(mode.title): reintento en \(ms / 1000) s", .orange)
            }
        }()
        Label(text, systemImage: "circle.fill")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(color)
            .font(.callout.weight(.semibold))
            .accessibilityLabel("Estado del enlace: \(text)")
    }
}

// MARK: tarjeta de enlace

struct ReflectorCard: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    @State private var showDirectory = false

    var body: some View {
        let _ = model.hostsRevision
        let e = rc.selectedEntry
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker(pickerTitle, selection: Binding(get: { currentDesignator }, set: { rc.selectDestination($0) })) {
                        if !favorites.contains(where: { $0.designator == currentDesignator }) {
                            Text(e?.label ?? (currentDesignator.isEmpty ? "— elija en el directorio —" : currentDesignator)).tag(currentDesignator)
                        }
                        Section("Favoritos") { ForEach(favorites) { f in Text("★ \(f.label)").tag(f.designator) } }
                    }
                    .frame(maxWidth: 320)
                    .disabled(rc.txActive)
                    Button("Directorio…") { showDirectory = true }
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    GridRow { Text("Destino").foregroundStyle(.secondary); Text(rc.destinationLabel) }
                    GridRow { Text("Dirección").foregroundStyle(.secondary); Text(HostText.address(e)).textSelection(.enabled) }
                    GridRow { Text("Fuente").foregroundStyle(.secondary); Text(HostText.source(e)) }
                    GridRow { Text("Estación").foregroundStyle(.secondary); Text(stationText) }
                    GridRow { Text("Latencia").foregroundStyle(.secondary); Text(latencyText) }
                }
                .font(.caption)
                switch rc.mode {
                case .ysf: YSFDGIDControls(rc: rc); YSFTXModeControl(rc: rc)
                case .nxdn: NXDNIDControls(rc: rc)
                case .p25: P25IDControls(rc: rc)
                case .fcs: YSFTXModeControl(rc: rc)
                case .allstar: AllStarControls(rc: rc)
                case .dstar: DStarControls(rc: rc)
                }
                HStack {
                    if rc.link == .idle {
                        Button("Conectar") { rc.connect() }.disabled(e == nil)
                    } else {
                        Button("Desconectar") { rc.disconnect() }
                    }
                    Toggle("Conectar al abrir", isOn: Binding(get: { rc.autoConnect }, set: { rc.autoConnect = $0 })).toggleStyle(.checkbox)
                    Spacer()
                }
                if let err = rc.lastError { Text(err).font(.caption).foregroundStyle(.red) }
                Text(protocolNote)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } label: {
            Label("\(rc.mode.title) · autónomo", systemImage: symbol).font(.headline)
        }
        .sheet(isPresented: $showDirectory) { HostDirectorySheet(rc: rc).environment(model) }
    }

    private var pickerTitle: String {
        switch rc.mode { case .ysf, .dstar: return "Reflector"; case .fcs: return "Sala"; case .allstar: return "Nodo"; case .nxdn, .p25: return "TG" }
    }
    private var symbol: String {
        switch rc.mode {
        case .ysf: return "waveform.path"; case .nxdn: return "waveform"; case .p25: return "shield.lefthalf.filled"
        case .fcs: return "waveform.path.ecg"; case .allstar: return "star.square.on.square"; case .dstar: return "star.circle"
        }
    }
    private var protocolNote: String {
        switch rc.mode {
        case .ysf: return "YSF usa UDP sin cifrar. RX: DN (VD modo 2/1) y VW (voz FR, IMBE) se detectan solos; los datos FR y FCS (fase posterior) se cuentan como «no soportado». TX: DN o VW según el selector."
        case .nxdn: return "NXDN usa UDP sin cifrar. Solo llamadas de grupo al TG enlazado (como NXDNGateway)."
        case .p25: return "P25 usa UDP sin cifrar (protocolo P25Gateway/P25Reflector). Vocoder IMBE local, llamadas de grupo en claro al TG enlazado; las llamadas cifradas se silencian. Sin directorio sembrado: actualice el directorio o añada el reflector a mano."
        case .fcs: return "FCS usa UDP 62500 sin cifrar (protocolo de YSFGateway con los servidores fcsNNN.xreflector.net). Mismos motores de voz YSF: RX DN/VW automático; TX DN (recomendado) o VW. El indicativo FCS admite 6 caracteres."
        case .dstar: return "D-STAR autónomo: DExtra (XRF, UDP 30001), DPlus (REF, UDP 20001) o DCS (UDP 30051), sin cifrar, con los formatos de ircDDBGateway; XLX admite los tres. Vocoder AMBE 2400 local (sin DVSwitch ni servidor AMBE). DPlus a un REF registra el indicativo en auth.dstargateway.org (sin contraseña); el indicativo debe estar registrado en el sistema D-STAR. Validado en laboratorio (tramas de un chip DVSI, MMDVMHost, xlxd real); la interoperabilidad con reflectores públicos la confirma el operador."
        case .allstar: return "AllStarLink usa IAX2 (UDP, sin cifrar) con µ-law a 8 kHz. Autenticación: App Authentication (token de un solo uso del portal AllStarLink en cada conexión) o IAX directo con el usuario que le dé el dueño del nodo. El PTT envía RADIO_KEY/UNKEY. Interoperabilidad real pendiente de su prueba manual."
        }
    }
    private var stationText: String {
        switch rc.mode {
        case .nxdn: return model.stationCallsign + " · NXDN ID " + String(model.settings.nxdnID)
        case .p25: return model.stationCallsign + " · ID " + String(model.settings.effectiveP25ID) + (model.settings.p25ID == 0 ? " (DMR ID)" : "")
        case .ysf, .fcs: return model.stationCallsign
        case .dstar:
            let sfx = model.settings.dstarSuffix.trimmingCharacters(in: .whitespaces)
            return model.stationCallsign + (sfx.isEmpty ? "" : " / " + sfx.uppercased()) + " · RPT1 " + model.stationCallsign + " " + model.settings.dstarLocalModule
        case .allstar:
            let auth = AllStarAuthMode(rawValue: model.settings.allstarAuth) ?? .appAuth
            return auth == .appAuth ? "cuenta " + (model.settings.allstarAccountCallsign.isEmpty ? "—" : model.settings.allstarAccountCallsign)
                                    : model.stationCallsign + " · usuario IAX " + (model.settings.allstarIAXUser.isEmpty ? "—" : model.settings.allstarIAXUser)
        }
    }
    private var latencyText: String {
        if rc.mode == .dstar { return "N/D (D-STAR no tiene sondeo con respuesta; la aceptación del enlace figura en el diagnóstico)" }
        guard let ms = rc.rttMs else { return "—" }
        return String(ms) + (rc.mode == .allstar ? " ms (PING → PONG)" : " ms (sondeo → respuesta)")
    }

    private var currentDesignator: String { rc.currentDesignator }

    private var favorites: [HostEntry] {
        let p = rc.hostProtocol, suggested = rc.suggested
        return rc.favoriteIDs.compactMap { id in model.hosts.find(p, designator: id) ?? suggested.first { $0.designator == id } }
    }
}

struct YSFDGIDControls: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    var body: some View {
        HStack(spacing: 12) {
            Stepper(value: Binding(get: { model.settings.ysfTXDGID }, set: { rc.setYSFDGID(tx: $0) }), in: 0...99) {
                Text("DG-ID TX \(String(format: "%02d", model.settings.ysfTXDGID))").monospacedDigit()
            }
            .disabled(rc.txActive)
            .help("DG-ID que se transmite (00–99). Se guarda por reflector. Cambiarlo termina la TX en curso.")
            Stepper(value: Binding(get: { model.settings.ysfRXDGID }, set: { rc.setYSFDGID(rx: $0) }), in: 0...99) {
                Text("DG-ID RX \(model.settings.ysfRXDGID == 0 ? "abierto" : String(format: "%02d", model.settings.ysfRXDGID))").monospacedDigit()
            }
            .help("Silenciador local: 00 = escuchar todo; otro valor = solo llamadas con ese DG-ID. En reflectores multisala (pYSFReflector3) el servidor ya enruta por DG-ID: deje RX abierto.")
            Stepper(value: Binding(get: { model.settings.ysfConnectDGID }, set: { model.settings.ysfConnectDGID = min(max($0, 0), 99) }), in: 0...99) {
                Text("Sala al conectar \(model.settings.ysfConnectDGID == 0 ? "no" : String(format: "%02d", model.settings.ysfConnectDGID))").monospacedDigit()
            }
            .disabled(rc.link != .idle)
            .help("Opcional. Envía la opción YSFO «nn» (como Options= de YSFGateway) para entrar en esa sala de un reflector pYSFReflector3 sin gastar un PTT. Los demás reflectores la ignoran. No transmite voz. Se aplica al conectar.")
        }
        .font(.caption)
    }
}

struct NXDNIDControls: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    @State private var idText = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text("NXDN ID").font(.caption)
            TextField("12345", text: $idText).frame(width: 80).focused($focused).onSubmit(apply)
            Button("Aplicar", action: apply).font(.caption)
                .disabled(rc.link != .idle)
                .help("El ID se aplica al conectar (el reflector lo ve en cada trama).")
        }
        .onAppear { idText = String(model.settings.nxdnID) }
    }
    private func apply() {
        defer { focused = false }      // salir del campo: la barra espaciadora vuelve a ser PTT
        guard rc.link == .idle, let v = Int(idText.trimmingCharacters(in: .whitespaces)), (1...65519).contains(v) else { idText = String(model.settings.nxdnID); return }
        model.settings.nxdnID = v
    }
}

/// Phase F: YSF transmit mode. Reception detects DN/VW from the FICH; this only selects what the next TX sends.
struct YSFTXModeControl: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    var body: some View {
        Picker("TX", selection: Binding(get: { rc.txVW }, set: { rc.setYSFTXVW($0) })) {
            Text("DN (AMBE+2)").tag(false)
            Text("VW (IMBE)").tag(true)
        }
        .pickerStyle(.segmented).frame(maxWidth: 260).font(.caption)
        .disabled(rc.txActive)
        .help("Modo de la próxima transmisión YSF. DN = voz/datos (AMBE+2); VW = voz FR a máxima calidad (IMBE). La recepción detecta DN y VW sola.")
    }
}

/// Phase F: P25 source ID. 0 / empty = use the DMR ID of the active DMR profile (common amateur practice).
struct P25IDControls: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    @State private var idText = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text("ID P25").font(.caption)
            TextField("DMR ID", text: $idText).frame(width: 90).focused($focused).onSubmit(apply)
            Button("Aplicar", action: apply).font(.caption)
                .disabled(rc.link != .idle)
                .help("Vacío = usar el DMR ID del perfil DMR activo. El ID se aplica al conectar.")
            Text("en uso: \(String(model.settings.effectiveP25ID))").font(.caption2).foregroundStyle(.secondary)
        }
        .onAppear { idText = model.settings.p25ID == 0 ? "" : String(model.settings.p25ID) }
    }
    private func apply() {
        defer { focused = false }      // leave the field so the space bar is PTT again
        let t = idText.trimmingCharacters(in: .whitespaces)
        guard rc.link == .idle else { return }
        if t.isEmpty { model.settings.p25ID = 0; return }
        guard let v = Int(t), (1...0xFFFFFF).contains(v) else { idText = model.settings.p25ID == 0 ? "" : String(model.settings.p25ID); return }
        model.settings.p25ID = v
    }
}

/// D-STAR controls (phase I): protocol, reflector module, own module (RPT1), suffix, slow data message and DPlus
/// registration. Fields apply on Return or when leaving the field, so the space bar is PTT again.
struct DStarControls: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    @State private var suffix = ""
    @State private var message = ""
    @FocusState private var focused: Bool
    private static let letters = (65...90).map { String(UnicodeScalar(UInt8($0))) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Protocolo", selection: Binding(get: { rc.dstarProtocol }, set: { rc.setDStarProtocol($0) })) {
                ForEach(DStarProtocol.allCases, id: \.self) { p in Text(p.title).tag(p) }
            }
            .pickerStyle(.segmented).frame(maxWidth: 300).font(.caption)
            .disabled(rc.txActive)
            .help("DExtra: reflectores XRF y XLX. DPlus: REF y XLX. DCS: DCS y XLX. Cambiar de protocolo desconecta.")
            HStack(spacing: 10) {
                Picker("Módulo", selection: Binding(get: { model.settings.dstarModule }, set: { rc.setDStarModule($0) })) {
                    ForEach(Self.letters, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 120).disabled(rc.txActive)
                .help("Módulo del reflector (RPT2). Cambiarlo con enlace vuelve a enlazar.")
                Picker("RPT1", selection: Binding(get: { model.settings.dstarLocalModule }, set: { model.settings.dstarLocalModule = $0 })) {
                    ForEach(Self.letters, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 110).disabled(rc.link != .idle)
                .help("Módulo propio que va en RPT1 junto a su indicativo (B es lo habitual en puntos de acceso). Se aplica al conectar.")
                TextField("Sufijo", text: $suffix).frame(width: 60).focused($focused).onSubmit(apply)
                    .help("Sufijo de MYCALL (hasta 4 letras o cifras), opcional.")
            }
            HStack {
                TextField("Mensaje de texto (20 caracteres)", text: $message).frame(maxWidth: 260).focused($focused).onSubmit(apply)
                Button("Aplicar", action: apply).font(.caption)
                Toggle("Registro DPlus", isOn: Binding(get: { model.settings.dstarDPlusRegistration }, set: { model.settings.dstarDPlusRegistration = $0 }))
                    .toggleStyle(.checkbox).font(.caption)
                    .disabled(rc.dstarProtocol != .dplus)
                    .help("Solo DPlus hacia reflectores REF: registra el indicativo en auth.dstargateway.org antes de enlazar, como ircDDBGateway. No envía contraseñas.")
            }
        }
        .font(.caption)
        .onAppear { suffix = model.settings.dstarSuffix; message = model.settings.dstarMessage }
        .onChange(of: focused) { _, f in if !f { apply() } }
    }
    private func apply() {
        let sfx = String(suffix.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }.prefix(4))
        let msg = String(message.filter { $0.isASCII && !$0.isNewline }.prefix(20))
        suffix = sfx; message = msg
        model.settings.dstarSuffix = sfx
        model.settings.dstarMessage = msg
        focused = false
    }
}

/// Radio header of the D-STAR call being received. Fields the network did not deliver show «—».
struct DStarHeaderLines: View {
    let f: DStarCallFields
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Self.line1(f)).font(.caption.monospaced())
            Text(Self.line2(f)).font(.caption.monospaced())
            if !f.text.isEmpty { Text("Mensaje: «\(f.text)»").font(.caption) }
            if !f.gps.isEmpty { Text("GPS/DPRS: \(f.gps)").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            if f.lateEntry { Text(f.hasHeader ? (f.headerFromSlowData ? "Entrada tardía: cabecera recuperada de los datos lentos" : "Entrada tardía") : "Entrada tardía: sin cabecera todavía").font(.caption2).foregroundStyle(.orange) }
        }
    }
    static func v(_ s: String) -> String { s.isEmpty ? "—" : s }
    static func line1(_ f: DStarCallFields) -> String {
        "MYCALL " + (f.hasHeader ? v(f.mycall) + (f.suffix.isEmpty ? "" : " / " + f.suffix) : "—") + " · URCALL " + (f.hasHeader ? v(f.urcall) : "—")
    }
    static func line2(_ f: DStarCallFields) -> String {
        "RPT1 " + (f.hasHeader ? v(f.rpt1) : "—") + " · RPT2 " + (f.hasHeader ? v(f.rpt2) : "—")
    }
}

// MARK: recepción

struct ReflectorRXPanel: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    var body: some View {
        @Bindable var m = model
        GroupBox("Recepción \(rc.mode.title)") {
            VStack(alignment: .leading, spacing: 6) {
                if let c = rc.rxCall {
                    HStack {
                        Image(systemName: c.filtered ? "speaker.slash" : "waveform").foregroundStyle(c.filtered ? Color.secondary : Color.green)
                        Text(model.displayName(for: c, mode: rc.mode)).font(.title3.monospaced().weight(.bold))
                        Text("→ \(c.destination)").foregroundStyle(.secondary)
                        if let d = c.dgid { Text("DG-ID \(String(format: "%02d", d))").font(.caption.weight(.semibold)) }
                    }
                    let n = model.radioName(for: c, mode: rc.mode)
                    if !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary) }
                    if rc.mode == .nxdn || rc.mode == .p25, let id = c.sourceID { Text("\(rc.mode == .nxdn ? "NXDN ID" : "ID P25") \(String(id))").font(.caption2).foregroundStyle(.secondary) }
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("\(Int(ctx.date.timeIntervalSince(c.start))) s · \(c.detail)").font(.caption).monospacedDigit()
                    }
                    if c.filtered { Text("Silenciada por el DG-ID de RX").font(.caption).foregroundStyle(.orange) }
                    if let f = c.dstar { DStarHeaderLines(f: f) }
                } else if let c = rc.lastCall {
                    Text(lastCallLine(c)).font(.caption)
                    Text(HostText.counters(c)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text(rc.isLinked ? "En escucha" : "Sin enlace").font(.caption).foregroundStyle(.secondary)
                }
                LevelBar(db: model.rxLevelDB, label: "RX")
                HStack {
                    Image(systemName: "speaker.wave.2")
                    Slider(value: $m.settings.volume, in: 0...1).help("Volumen de este modo (se recuerda por modo)")
                    Toggle("Silencio", isOn: $m.muted).toggleStyle(.checkbox)
                }
                if rc.mode == .nxdn || rc.mode == .p25 {
                    Text(radioIDNote)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var radioIDNote: String {
        if rc.mode == .p25 {
            let d = model.radioIDStatus.dmrRecords
            return d > 0 ? "Indicativos P25: base local RadioID DMR (" + String(d) + " IDs). Un ID no registrado se muestra como número."
                         : "Sin base local de IDs DMR todavía: el ID P25 se muestra como número (Ajustes → Directorios e IDs)."
        }
        let n = model.radioIDStatus.nxdnRecords
        return n > 0
            ? "Indicativos: base local RadioID (" + String(n) + " IDs NXDN). Un ID no registrado se muestra como número."
            : "Sin base local de IDs NXDN todavía: se muestra el número tal cual (Ajustes → Directorios e IDs)."
    }

    private func lastCallLine(_ c: ReflectorCall) -> String {
        var t = "Última: " + model.displayName(for: c, mode: rc.mode) + " → " + c.destination
        if let d = c.dgid { t += " · DG-ID " + String(format: "%02d", d) }
        return t + " · " + String(format: "%.1f", c.duration) + " s"
    }
}

// MARK: transmisión

struct ReflectorTXPanel: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    var body: some View {
        @Bindable var m = model
        GroupBox("Transmisión \(rc.mode.title)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ReflectorPTTButton(rc: rc, enabled: rc.txBlockers.isEmpty)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Destino: \(rc.destinationLabel)").font(.caption.weight(.semibold))
                        TOTCountdown(start: rc.txSince)
                        if rc.txSince == nil {
                            Text(rc.ready ? "LISTO — mantenga el PTT para transmitir" : "TX no disponible").font(.caption)
                                .foregroundStyle(rc.ready ? Color.green : Color.secondary)
                        }
                    }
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
                LevelBar(db: model.micLevelDB, label: "Mic")
                if model.micClip { Text("El micrófono satura: baje la ganancia.").font(.caption).foregroundStyle(.red) }
                if rc.ready && model.micLevelDB <= -90 {
                    Text("Sin señal del micrófono: compruebe la entrada elegida.").font(.caption).foregroundStyle(.orange)
                }
                if let st = rc.txStats {
                    Text("\(rc.txActive ? "TX en curso" : "Última TX"): \(st.summary)").font(.caption.monospacedDigit()).textSelection(.enabled)
                    ForEach(rc.txActive ? [] : st.localProblems, id: \.self) { Text("⚠︎ \($0)").font(.caption).foregroundStyle(.red) }
                }
                if let r = rc.pttRefusal { Text(r).font(.caption.weight(.semibold)).foregroundStyle(.red) }
                if !rc.txBlockers.isEmpty {
                    Text("Bloqueos actuales:").font(.caption).foregroundStyle(.secondary)
                    ForEach(rc.txBlockers, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
                }
                if let r = rc.txLastResult, r != rc.pttRefusal { Text(r).font(.caption) }
                Button("Copiar diagnóstico \(rc.mode.title)") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rc.diagnosticsText(), forType: .string)
                }
                .font(.caption)
                Text("PTT: botón (mantener) o \(model.settings.pttShortcut.display); en un campo de texto la tecla escribe y no transmite. TOT \(model.settings.totSeconds) s. Enlazar o reconectar nunca transmite. Los reflectores públicos no son Parrot: la primera TX real la inicia el operador.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct ReflectorPTTButton: View {
    let rc: ReflectorController
    let enabled: Bool
    @State private var pressing = false
    var body: some View {
        let active = rc.txActive
        Text("PTT")
            .font(.title2.weight(.heavy))
            .frame(width: 100, height: 56)
            .background(active ? Color.red : (enabled ? Color.accentColor : Color.secondary.opacity(0.25)), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(enabled || active ? Color.white : Color.secondary)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { (_: DragGesture.Value) in
                    guard !pressing else { return }
                    pressing = true
                    rc.pttDown(source: "ratón")
                }
                .onEnded { (_: DragGesture.Value) in
                    guard pressing else { return }
                    pressing = false
                    rc.pttUp()
                })
            .onDisappear { if pressing { pressing = false; rc.pttUp() } }
            .accessibilityLabel(active ? "Transmitiendo \(rc.mode.title)" : "PTT \(rc.mode.title)")
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: directorio

struct HostDirectorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let rc: ReflectorController
    @State private var query = ""
    // Un envoltorio de propiedad (@State) solo admite una variable por declaración.
    @State private var addID = ""
    @State private var addName = ""
    @State private var addHost = ""
    @State private var addPort = ""
    @State private var addError: String?

    var body: some View {
        let _ = model.hostsRevision
        let p = rc.hostProtocol
        let st = model.hosts.status(p)
        let found = model.hosts.search(p, query)
        // AllStarLink lists tens of thousands of nodes: show the first 1000 matches and ask to narrow the search.
        let list = Array(found.sorted { (HostDirectoryStore.regionRank($0), Int($0.designator) ?? 0) < (HostDirectoryStore.regionRank($1), Int($1.designator) ?? 0) }.prefix(1000))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Directorio \(p.title)").font(.title3.weight(.semibold))
                Spacer()
                Button(model.hostsBusy ? "Actualizando…" : "Actualizar ahora") { model.updateHosts(p) }.disabled(model.hostsBusy)
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(HostText.status(st)).font(.caption).foregroundStyle(.secondary)
            TextField("Buscar por número, nombre, país o dirección", text: $query).textFieldStyle(.roundedBorder)
            if found.count > list.count {
                Text("Se muestran \(list.count) de \(found.count): escriba parte del número, indicativo o lugar.").font(.caption2).foregroundStyle(.secondary)
            }
            List(list) { e in
                HStack {
                    Button { toggleFavorite(e) } label: { Image(systemName: isFavorite(e) ? "star.fill" : "star") }.buttonStyle(.borderless)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.label).font(.callout.weight(.semibold))
                        Text(HostText.row(e)).font(.caption2).foregroundStyle(.secondary)
                        if let c = e.conflict { Text("Conflicto: \(c)").font(.caption2).foregroundStyle(.orange) }
                    }
                    Spacer()
                    if e.manual { Button("Quitar") { model.removeManualHost(p, e.designator) }.font(.caption) }
                    Button("Elegir") { rc.selectDestination(e.designator); dismiss() }.disabled(rc.txActive)
                }
            }
            .frame(minHeight: 260)
            GroupBox("Añadir manualmente") {
                HStack {
                    TextField(p == .ysf ? "Nº (5 cifras)" : p == .fcs ? "FCSnnnmm" : p == .allstar ? "Nodo" : p.isDStar ? (p.dstarPrefixes.first ?? "") + "nnn" : "TG", text: $addID).frame(width: 90)
                    TextField("Nombre", text: $addName).frame(width: 140)
                    TextField("Dirección", text: $addHost)
                    TextField("Puerto", text: $addPort).frame(width: 70)
                    Button("Añadir") {
                        guard let port = UInt16(addPort) else { addError = "Puerto no válido."; return }
                        addError = model.saveManualHost(HostEntry(proto: p, designator: addID.trimmingCharacters(in: .whitespaces), name: addName,
                                                                  host: addHost.trimmingCharacters(in: .whitespaces), port: port, manual: true))
                    }
                }
                if let a = addError { Text(a).font(.caption).foregroundStyle(.red) }
            }
            GroupBox("Fuentes") {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(st.sources) { s in
                        HStack(alignment: .top) {
                            Toggle("", isOn: Binding(get: { s.enabled }, set: { on in
                                if let src = model.hosts.allSources(p).first(where: { $0.id == s.id }) { try? model.hosts.setEnabled(src, on); model.hostsRevision += 1 }
                            })).labelsHidden().toggleStyle(.checkbox)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(HostText.sourceTitle(s)).font(.caption.weight(.semibold))
                                Text(HostText.sourceURL(s)).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                                Text(HostText.sourceDates(s)).font(.caption2).foregroundStyle(.secondary)
                                if let e = s.lastError { Text(e).font(.caption2).foregroundStyle(.orange) }
                            }
                        }
                    }
                    Text(p == .fcs ? "Salas FCS: listado de xreflector.net (FCS_Hosts.txt vía Pi-Star; semilla FCSRooms.txt de YSFClients). El servidor de la sala FCSnnnmm es fcsnnn.xreflector.net:62500."
                         : p.isDStar ? "D-STAR: listados de Pi-Star (HTTPS) y espejo HP3ICC (HTTP, solo datafiles.2ham.link). XLX llega en DCS_Hosts (DCS) o en XLXHosts.txt (DExtra/DPlus) con el puerto del protocolo. Las líneas de pasarelas de repetidor de DPlus_Hosts se omiten. Las fuentes HTTP nunca cambian un destino ya verificado."
                         : p == .allstar ? "Nodos: allmondb de AllStarLink. La dirección y el puerto de cada nodo se consultan en el DNS de AllStarLink (registro SRV) al conectar; una entrada manual puede fijar dirección y puerto."
                         : "Datos de reflectores: DVRef (CC-BY-4.0), vía Pi-Star o la API de DVRef. Las fuentes HTTP nunca cambian un destino ya verificado: la diferencia se muestra como conflicto.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 620)
    }

    private func isFavorite(_ e: HostEntry) -> Bool { rc.favoriteIDs.contains(e.designator) }
    private func toggleFavorite(_ e: HostEntry) { rc.toggleFavorite(e.designator) }
}

/// Textos de las vistas de directorio y llamadas, compuestos fuera de los cuerpos SwiftUI (comprobación de tipos rápida).
enum HostText {
    static func date(_ d: Date?) -> String { d.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "nunca" }
    static func address(_ e: HostEntry?) -> String {
        guard let e else { return "—" }
        return e.host + ":" + String(e.port)
    }
    static func source(_ e: HostEntry?) -> String {
        guard let e else { return "—" }
        var t = e.source ?? "—"
        if e.insecureOnly == true { t += " · HTTP sin cifrar" }
        if let c = e.conflict { t += " · conflicto: " + c }
        return t
    }
    static func row(_ e: HostEntry) -> String {
        var t = e.host + ":" + String(e.port)
        if let c = e.country { t += " · " + c }
        t += " · " + (e.source ?? "")
        if e.insecureOnly == true { t += " · HTTP" }
        return t
    }
    static func status(_ st: HostDirectoryStore.Status) -> String {
        String(st.entries) + " reflectores · " + String(st.manual) + " manuales · " + String(st.conflicts) + " conflictos · última actualización: "
            + date(st.lastUpdate) + " (" + (st.lastSource ?? "semilla/sugeridos") + ")"
    }
    static func sourceTitle(_ s: HostDirectoryStore.SourceStatus) -> String {
        s.name + (s.https ? "" : " · HTTP sin cifrar") + (s.official ? " · oficial" : "")
    }
    static func sourceURL(_ s: HostDirectoryStore.SourceStatus) -> String {
        guard let f = s.resolvedFile else { return s.url }
        return s.url + " → " + f
    }
    static func sourceDates(_ s: HostDirectoryStore.SourceStatus) -> String {
        var t = String(s.entries) + " entradas · descargado " + date(s.fetched)
        if let g = s.generated { t += " · generado " + g }
        return t
    }
    static func counters(_ c: ReflectorCall) -> String {
        var t = "tramas \(c.frames) · perdidas \(c.lost) · ocultadas \(c.concealed) · duplicadas \(c.duplicates) · errores \(c.errors)"
        if c.unsupported > 0 { t += " · no soportadas \(c.unsupported)" }
        return t
    }
}
