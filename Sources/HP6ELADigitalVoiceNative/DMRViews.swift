// SPDX-License-Identifier: GPL-3.0-or-later
// Interfaz DMR (fase D): tarjeta de enlace y recepción, panel de TX, calculadora de opciones y editor de perfiles.
// Solo se muestran datos que el protocolo entrega: IDs (sin nombres inventados), TG, TS, pérdidas de red y ocultación.
// No hay BER de RF ni RSSI: en Homebrew los campos vienen del repetidor de origen y no se presentan como propios.
import AppKit
import DVBackend
import DVDMR
import SwiftUI

struct DMRCard: View {
    @Environment(AppModel.self) private var model
    @State private var showProfile = false

    var body: some View {
        @Bindable var m = model
        let d = model.dmr
        let p = model.settings.dmrProfile
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Perfil", selection: Binding(get: { p.id }, set: { m.settings.dmrProfileID = $0; model.dmr.refreshPasswordState() })) {
                        ForEach(model.settings.dmrProfiles) { pr in Text(pr.name).tag(pr.id) }
                    }
                    .disabled(d.link != .idle)
                    Button("Editar…") { showProfile = true }.disabled(d.link != .idle)
                }
                DMRLinkLine(state: d.link)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    GridRow { Text("Master").foregroundStyle(.secondary); Text("\(p.host):\(String(p.port)) · \(p.network.title)") }
                    GridRow { Text("Estación").foregroundStyle(.secondary); Text("\(p.callsign) · DMR ID \(String(p.dmrID)) · ESSID \(String(format: "%02d", Int(p.essid))) (\(String(p.repeaterID)))") }
                    GridRow { Text("Destino").foregroundStyle(.secondary); Text("\(model.settings.dmrPrivateCall ? "Privada a" : "TG") \(String(model.settings.dmrTG)) · TS\(p.slot) · CC\(p.colorCode)") }
                    GridRow { Text("Opciones").foregroundStyle(.secondary); Text(p.optionsMode.title) }
                    GridRow { Text("Latencia").foregroundStyle(.secondary); Text(d.rttMs.map { "\($0) ms (RPTPING → MSTPONG)" } ?? "—") }
                }
                .font(.caption)
                Text("Homebrew/MMDVM usa UDP sin cifrar: no es una conexión segura ni equivalente a SSH."
                     + (p.optionsMode == .selfService ? " En SelfService la contraseña viaja en claro dentro de PASS (así funciona ADN)." : ""))
                    .font(.caption2).foregroundStyle(.secondary)
                if let n = d.optionsNote { Text(n).font(.caption2).foregroundStyle(.secondary) }
                HStack {
                    if d.link == .idle {
                        Button("Conectar") { model.dmr.connect() }.disabled(!d.hasPassword)
                    } else {
                        Button("Desconectar") { model.dmr.disconnect() }
                    }
                    Toggle("Conectar al abrir", isOn: $m.settings.dmrAutoConnect).toggleStyle(.checkbox)
                    Spacer()
                    if !d.hasPassword { Text("Falta la contraseña (Editar…)").font(.caption).foregroundStyle(.orange) }
                }
                if let e = d.lastError { Text(e).font(.caption).foregroundStyle(.red) }
            }
        } label: {
            Label("DMR · \(p.network.title)", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
        }
        .sheet(isPresented: $showProfile) { DMRProfileEditor() }
        .onAppear { model.dmr.refreshPasswordState() }
    }
}

struct DMRLinkLine: View {
    let state: DMRLinkState
    var body: some View {
        let (text, color): (String, Color) = {
            switch state {
            case .idle: return ("Inactivo", .secondary)
            case .connecting(let step): return ("Conectando: \(step)", .orange)
            case .connected: return ("Conectado (autenticado)", .green)
            case .retrying(let ms, let r): return ("Reconexión en \(ms / 1000) s — \(r)", .orange)
            case .refused(let r): return ("Rechazado: \(r) — sin reintentos automáticos", .red)
            }
        }()
        return HStack(spacing: 6) { Circle().fill(color).frame(width: 9, height: 9); Text(text).font(.callout.weight(.semibold)) }
    }
}

struct DMRRXPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let d = model.dmr
        GroupBox("Recepción DMR · ranuras") {
            VStack(alignment: .leading, spacing: 6) {
                // 0.8.0: TS1 y TS2 independientes (una comunicación en una ranura no pisa la otra).
                DMRSlotRow(slot: 1, state: d.board[1], txSlot: d.profile.slot, simplex: d.profile.options.radioMode == .simplex)
                Divider()
                DMRSlotRow(slot: 2, state: d.board[2], txSlot: d.profile.slot, simplex: d.profile.options.radioMode == .simplex)
                LevelBar(db: model.rxLevelDB, label: "RX")
                if d.board.simultaneousRX {
                    Text("Las dos ranuras reciben a la vez: suena la que empezó primero; las dos se registran por separado.")
                        .font(.caption2).foregroundStyle(.orange)
                } else if d.profile.options.radioMode == .simplex {
                    Text("Perfil simplex: el master envía una sola ranura (ADN: TS2). Para recibir TS1 y TS2 a la vez use un perfil dúplex.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Una ranura: RX en curso (indicativo, nombre, ID, TG, duración, flujo y métricas) o TX propia, o la última.
struct DMRSlotRow: View {
    @Environment(AppModel.self) private var model
    let slot: Int
    let state: DMRSlotBoard.Slot
    let txSlot: Int
    let simplex: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 2) {
                Text("TS\(slot)").font(.caption.weight(.bold)).monospaced()
                Text(badge.text).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(badge.color))
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                if let tx = state.tx {
                    Text("TX \(model.settings.dmrProfile.callsign.uppercased()) → \(tx.privateCall ? "privada a" : "TG") \(String(tx.tg))")
                        .font(.callout.weight(.semibold)).foregroundStyle(.red)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("\(Int(ctx.date.timeIntervalSince(tx.since))) s · origen local (esta app)").font(.caption).monospacedDigit()
                    }
                } else if let c = state.rx {
                    callHeader(c, live: true)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("\(Int(ctx.date.timeIntervalSince(c.start))) s · flujo \(String(format: "%08X", c.stream)) · LC \(c.lcSource)" + (c.audible ? "" : " · sin audio"))
                            .font(.caption).monospacedDigit()
                    }
                    Text(metricsLine(c)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        .help("Pérdida: paquetes de red. BER*: estimada con la FEC de la voz AMBE+2 (como MMDVMHost). RSSI orig.: el que informa el equipo de origen, no este Mac. «—» = no disponible.")
                } else if let c = state.last {
                    callHeader(c, live: false)
                    Text(String(format: "Última · %.1f s · ", c.duration) + metricsLine(c)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text(slot == 1 && simplex ? "Sin actividad (simplex: TS1 no se recibe)" : "Sin actividad")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var badge: (text: String, color: Color) {
        if state.tx != nil { return ("TX", .red) }
        if state.rx != nil { return ("RX", .green) }
        return (slot == txSlot ? "TX\u{2009}\u{2013}" : "—", .gray)
    }

    @ViewBuilder private func callHeader(_ c: DMRCall, live: Bool) -> some View {
        let who = model.radioID.lookup(c.src, kind: .dmr)
        HStack(spacing: 6) {
            Text(who?.callsign ?? "ID \(String(c.src))").font(live ? .callout.weight(.semibold) : .caption.weight(.semibold)).monospaced()
            if let n = who?.name, !n.isEmpty { Text(n).font(.caption).lineLimit(1) }
            Text("· \(String(c.src)) → \(c.privateCall ? "privada a" : "TG") \(String(c.dst))").font(.caption).monospacedDigit()
        }
    }

    private func metricsLine(_ c: DMRCall) -> String {
        let m = c.metrics(rttMs: model.dmr.rttMs)
        return "pérdida \(RXMetrics.text(percent: m.lossPercent)) · jitter \(RXMetrics.text(ms: m.jitterMs)) · "
            + "nivel \(RXMetrics.text(dbfs: m.levelDBFS)) · BER* \(RXMetrics.text(ber: m.ber)) · RSSI orig. \(RXMetrics.text(rssi: m.rssiDBm))"
    }
}

struct DMRTXPanel: View {
    @Environment(AppModel.self) private var model
    @State private var tgText = ""
    @State private var search = ""
    @FocusState private var tgFocused: Bool

    var body: some View {
        @Bindable var m = model
        let d = model.dmr
        GroupBox("Transmisión DMR") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("TG o ID", text: $tgText).frame(width: 110).focused($tgFocused).onSubmit(applyTG)
                    Toggle("Privada", isOn: Binding(get: { model.settings.dmrPrivateCall },
                                                    set: { model.dmr.setTarget(tg: model.settings.dmrTG, privateCall: $0) }))
                    Button("Aplicar", action: applyTG)
                }
                .disabled(d.txActive)
                TGQuickList(search: $search)
                Divider()
                DMRTXStatusBanner()
                HStack {
                    DMRPTTButton(enabled: d.txBlockers.isEmpty)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Destino: \(model.settings.dmrPrivateCall ? "privada a" : "TG") \(String(model.settings.dmrTG)) · TS\(model.settings.dmrProfile.slot) · \(model.settings.dmrProfile.host)")
                            .font(.caption.weight(.semibold))
                        TOTCountdown(start: d.txSince)
                    }
                }
                HStack {
                    LevelBar(db: model.micLevelDB, label: "Mic")
                    Text(model.micLevelDB <= -119 ? "— dBFS" : String(format: "%.0f dBFS", model.micLevelDB)).font(.caption.monospacedDigit())
                }
                if d.armed && model.micLevelDB <= -90 {
                    Text("Sin señal del micrófono: compruebe la entrada elegida en Ajustes → Audio.").font(.caption).foregroundStyle(.orange)
                }
                if let st = d.txStats {
                    Text("\(d.txActive ? "TX en curso" : "Última TX"): \(st.summary)")
                        .font(.caption.monospacedDigit()).textSelection(.enabled)
                    ForEach(d.txActive ? [] : st.localProblems, id: \.self) { Text("⚠︎ \($0)").font(.caption).foregroundStyle(.red) }
                }
                if let r = d.pttRefusal { Text(r).font(.caption.weight(.semibold)).foregroundStyle(.red) }
                if !d.txBlockers.isEmpty {
                    Text("Bloqueos actuales:").font(.caption).foregroundStyle(.secondary)
                    ForEach(d.txBlockers, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
                }
                if let r = d.txLastResult, r != d.pttRefusal { Text(r).font(.caption) }
                if let e = d.echoNote { Text(e).font(.caption).foregroundStyle(e.hasPrefix("Sin eco") ? Color.red : Color.primary).textSelection(.enabled) }
                Text("PTT: botón (mantener pulsado) o \(model.settings.pttShortcut.display). Mientras escribe en un campo de texto, la tecla escribe y no transmite (pulse Intro o Esc para salir del campo).")
                    .font(.caption2).foregroundStyle(.secondary)
                Button("Copiar diagnóstico DMR") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.dmr.diagnosticsText(), forType: .string)
                }
                .font(.caption)
                HStack {
                    Button("Parrot (TG \(String(DMRTalkgroup.parrot)))") { model.dmr.setTarget(tg: DMRTalkgroup.parrot, privateCall: false); tgText = "\(DMRTalkgroup.parrot)" }
                    Button("Desvincular dinámicos (TG 4000)") { model.dmr.sendServiceCall(tg: DMRTalkgroup.unlink) }
                        .disabled(!d.txBlockers.isEmpty)
                        .help("Acción deliberada: transmite una llamada breve a TG 4000. Nunca se envía sola al reconectar.")
                }
                .font(.caption)
                Text("TOT \(model.settings.totSeconds) s. La conexión y la reconexión nunca transmiten. «Solo recepción» (Ajustes → Transmisión) bloquea el PTT en todos los modos.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onAppear { tgText = "\(model.settings.dmrTG)" }
    }

    private func applyTG() {
        defer { tgFocused = false }   // 0.5.0: salir del campo para que la barra espaciadora vuelva a ser PTT
        guard let v = UInt32(tgText.trimmingCharacters(in: .whitespaces)), v > 0, v <= 16_777_215 else { return }
        model.dmr.setTarget(tg: v, privateCall: model.settings.dmrPrivateCall)
    }
}

struct TGQuickList: View {
    @Environment(AppModel.self) private var model
    @Binding var search: String
    var body: some View {
        let favs = model.settings.dmrFavorites
        let all = DMRTalkgroup.panama
        let filtered = search.isEmpty ? all : all.filter { "\($0.id) \($0.label)".localizedCaseInsensitiveContains(search) }
        VStack(alignment: .leading, spacing: 4) {
            TextField("Buscar TG", text: $search).textFieldStyle(.roundedBorder)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(filtered) { t in
                        let fav = favs.contains(t.id)
                        Button { model.dmr.setTarget(tg: t.id, privateCall: false) } label: {
                            Text("\(fav ? "★ " : "")\(String(t.id))").font(.caption.monospacedDigit())
                        }
                        .help(t.label)
                        .contextMenu {
                            Button(fav ? "Quitar de favoritos" : "Añadir a favoritos") {
                                if fav { model.settings.dmrFavorites.removeAll { $0 == t.id } } else { model.settings.dmrFavorites.append(t.id) }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct DMRPTTButton: View {
    @Environment(AppModel.self) private var model
    let enabled: Bool
    @State private var pressing = false
    var body: some View {
        let active = model.dmr.txActive
        Text("PTT")
            .font(.title2.weight(.heavy))
            .frame(width: 100, height: 56)
            .background(active ? Color.red : (enabled ? Color.accentColor : Color.secondary.opacity(0.25)), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(enabled || active ? Color.white : Color.secondary)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { (_: DragGesture.Value) in
                    guard !pressing else { return }
                    pressing = true
                    model.dmr.pttDown(source: "ratón")   // si está bloqueado, el controlador muestra el motivo exacto
                }
                .onEnded { (_: DragGesture.Value) in
                    guard pressing else { return }
                    pressing = false
                    model.dmr.pttUp()
                })
            .onDisappear { if pressing { pressing = false; model.dmr.pttUp() } }
            .accessibilityLabel(active ? "Transmitiendo DMR" : "PTT DMR")
            .accessibilityAddTraits(.isButton)
    }
}

/// Editor del perfil activo: master, identidad, ESSID, ranura, modalidad de opciones y contraseña (llavero).
struct DMRProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = DMRProfile.adn7141()
    @State private var password = ""
    @State private var message: String?
    @State private var showCalculator = false

    var body: some View {
        let problems = draft.validate(passwordLength: nil)
        VStack(alignment: .leading, spacing: 10) {
            Text("Perfil DMR").font(.title2.weight(.semibold))
            Form {
                Section("Master") {
                    Picker("Red", selection: $draft.network) { ForEach(DMRNetworkKind.allCases) { Text($0.title).tag($0) } }
                    TextField("Nombre", text: $draft.name)
                    TextField("Servidor", text: $draft.host)
                    TextField("Puerto UDP", value: $draft.port, format: IntegerFormatStyle<UInt16>().grouping(.never))
                    Text(draft.network.compatibility).font(.caption).foregroundStyle(.secondary)
                }
                Section("Estación") {
                    TextField("Indicativo", text: $draft.callsign)
                    TextField("DMR ID", value: $draft.dmrID, format: IntegerFormatStyle<UInt32>().grouping(.never))
                    Stepper("ESSID \(String(format: "%02d", Int(draft.essid))) → ID de repetidor \(String(draft.repeaterID))", value: $draft.essid, in: 0...99)
                    Stepper("Color Code \(draft.colorCode)", value: $draft.colorCode, in: 0...15)
                    Picker("Ranura", selection: $draft.slot) { Text("TS1").tag(1); Text("TS2").tag(2) }
                    TextField("TG inicial", value: $draft.initialTG, format: IntegerFormatStyle<UInt32>().grouping(.never))
                }
                Section("Opciones (excluyentes)") {
                    Picker("Modalidad", selection: $draft.optionsMode) { ForEach(DMROptionsMode.allCases) { Text($0.title).tag($0) } }
                    if draft.optionsMode == .selfService {
                        Text("Se envía solo PASS con la contraseña del master. Los TG estáticos se administran en el autoservicio de ADN y no se sobrescriben al reconectar.")
                            .font(.caption)
                        Link("Abrir 7141.adn.systems (SelfService)", destination: URL(string: "https://7141.adn.systems")!)
                    } else if draft.optionsMode == .local {
                        Text(draft.options.optionsString).font(.caption.monospaced()).textSelection(.enabled)
                        Button("Calculadora de opciones…") { showCalculator = true }
                        Text("Aviso: en ADN, enviar opciones locales desactiva la contraseña del autoservicio.").font(.caption).foregroundStyle(.orange)
                    }
                }
                Section("Contraseña del master (solo en el llavero de macOS)") {
                    SecureField(model.dmr.hasPassword ? "Guardada — escriba otra para sustituirla" : "Contraseña", text: $password)
                    HStack {
                        Button("Guardar en el llavero") { save(); message = model.dmr.savePassword(password) ?? "Guardada."; password = "" }
                            .disabled(password.isEmpty)
                        Button("Eliminar del llavero", role: .destructive) { save(); model.dmr.deletePassword(); message = "Eliminada." }
                    }
                }
            }
            .formStyle(.grouped)
            ForEach(problems, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.orange) }
            if let msg = message { Text(msg).font(.caption) }
            HStack {
                Menu("Nuevo perfil") {
                    ForEach(DMRNetworkKind.allCases) { n in Button(n.title) { draft = DMRProfile.template(n) } }
                }
                Button("Eliminar perfil", role: .destructive) {
                    model.settings.dmrProfiles.removeAll { $0.id == draft.id }
                    if model.settings.dmrProfiles.isEmpty { model.settings.dmrProfiles = [DMRProfile.adn7141()] }
                    model.settings.dmrProfileID = model.settings.dmrProfiles.first?.id
                    dismiss()
                }
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Guardar") { save(); dismiss() }.keyboardShortcut(.defaultAction).disabled(!problems.isEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 640)
        .onAppear { draft = model.settings.dmrProfile }
        .sheet(isPresented: $showCalculator) { DMROptionsCalculator(options: $draft.options) }
    }

    private func save() {
        model.settings.dmrProfile = draft
        model.dmr.refreshPasswordState()
    }
}

/// Calculadora de opciones (modalidad de gestión local), con los campos de la calculadora de ADN.
struct DMROptionsCalculator: View {
    @Binding var options: DMROptions
    @Environment(\.dismiss) private var dismiss
    @State private var work = DMROptions()
    @State private var newTS1 = ""
    @State private var newTS2 = ""

    var body: some View {
        let errors = work.validate()
        VStack(alignment: .leading, spacing: 10) {
            Text("Calculadora de opciones").font(.title2.weight(.semibold))
            Picker("Tipo", selection: $work.radioMode) {
                Text("Simplex (solo TS2)").tag(DMRRadioMode.simplex); Text("Dúplex (TS1 y TS2)").tag(DMRRadioMode.duplex)
            }
            .pickerStyle(.segmented)
            .onChange(of: work.radioMode) { _, mode in if mode == .simplex { work.ts1 = [] } }
            HStack(alignment: .top, spacing: 24) {
                if work.radioMode == .duplex { TGListEditor(title: "Time Slot 1", list: $work.ts1, entry: $newTS1) }
                TGListEditor(title: "Time Slot 2", list: $work.ts2, entry: $newTS2)
            }
            HStack {
                Picker("Identificación de voz", selection: Binding(get: { work.voice.map { $0 ? 1 : 0 } ?? -1 },
                                                                   set: { work.voice = $0 < 0 ? nil : $0 == 1 })) {
                    Text("Predeterminado del servidor").tag(-1); Text("Sí (VOICE=1)").tag(1); Text("No (VOICE=0)").tag(0)
                }
                Picker("Idioma", selection: Binding(get: { work.lang ?? "" }, set: { work.lang = $0.isEmpty ? nil : $0 })) {
                    Text("Predeterminado del servidor").tag(""); ForEach(DMROptions.languages, id: \.self) { Text($0).tag($0) }
                }
            }
            HStack {
                Picker("Modo individual", selection: Binding(get: { work.single.map { $0 ? 1 : 0 } ?? -1 },
                                                             set: { work.single = $0 < 0 ? nil : $0 == 1 })) {
                    Text("Predeterminado del servidor").tag(-1)
                    Text("SINGLE=1 (un TG dinámico por ranura)").tag(1)
                    Text("SINGLE=0 (varios TG dinámicos)").tag(0)
                }
                TextField("Tiempo de espera del TG (min)", text: Binding(get: { work.timer.map(String.init) ?? "" },
                                                                         set: { work.timer = Int($0.trimmingCharacters(in: .whitespaces)) }))
                    .frame(width: 220)
            }
            Text("TIMER vacío = predeterminado del servidor; 0 = sin caducidad. Lista vacía = «0», como en la web de ADN (sin TG estáticos). En 7141 el inglés puede ser en_GB o en_US: por confirmar.")
                .font(.caption2).foregroundStyle(.secondary)
            GroupBox("Vista previa") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DMR Options=  \(work.optionsString)").font(.caption.monospaced()).textSelection(.enabled)
                    Text("DMRGateway   \(work.dmrGatewayString)").font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        Button("Copiar") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(work.optionsString, forType: .string) }
                        Button("Copiar formato DMRGateway") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(work.dmrGatewayString, forType: .string) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(errors, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Guardar y aplicar") { options = work; dismiss() }.keyboardShortcut(.defaultAction).disabled(!errors.isEmpty)
            }
            Text("Se envía en el siguiente inicio de sesión (RPTO). Nunca incluye PASS.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 640)
        .onAppear { work = options }
    }
}

struct TGListEditor: View {
    let title: String
    @Binding var list: [Int]
    @Binding var entry: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            ForEach(Array(list.enumerated()), id: \.offset) { i, tg in
                HStack {
                    Text("TG \(i + 1)").font(.caption).foregroundStyle(.secondary)
                    Text(String(tg)).monospacedDigit()
                    Button { list.remove(at: i) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("TG", text: $entry).frame(width: 90).onSubmit(add)
                Button("Agregar", action: add)
            }
        }
    }
    private func add() {
        let parts = entry.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
        list.append(contentsOf: parts)
        entry = ""
    }
}

/// Estado de TX bien visible (0.4.3): desarmada, armada o TX ACTIVA con destino, tiempo y ráfagas.
struct DMRTXStatusBanner: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let d = model.dmr
        let text = Self.label(d)
        let color: Color = d.txActive ? .red : (d.txBlockers.isEmpty ? .green : .secondary)
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 12, height: 12)
            Text(text).font(.callout.weight(.bold)).foregroundStyle(color).monospacedDigit()
        }
        .padding(.vertical, 4).padding(.horizontal, 8)
        .background(color.opacity(d.txActive ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(text)
    }

    private static func label(_ d: DMRController) -> String {
        if d.txActive {
            guard let st = d.txStats else { return "TX ACTIVA" }
            let dest = st.privateCall ? "privada a \(st.tg)" : "TG \(st.tg)"
            return "TX ACTIVA · \(dest) · TS\(st.slot) · ráfagas \(st.voiceBursts) · DMRD \(st.dmrdSent)"
        }
        if d.txBlockers.isEmpty { return "LISTO — mantenga el PTT para transmitir" }
        return "TX no disponible (ver motivo)"
    }
}
