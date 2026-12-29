// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DVAudioEngine
import DVDirectory
import DVVocoder
import ServiceManagement
import DVCredentials
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        @Bindable var m = model
        TabView {
            Form {
                TextField("Indicativo", text: $m.settings.callsign)
                if let p = M17Validation.callsignProblem(model.settings.callsign) { Text(p).font(.caption).foregroundStyle(.orange) }
                Text("En M17 el indicativo viaja en cada trama y en la conexión. Hasta 9 caracteres (A–Z, 0–9, - / .).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .tabItem { Label("Identidad", systemImage: "person.text.rectangle") }

            Form {
                Section("Transmisión") {
                    Toggle("Solo recepción (bloquea el PTT en todos los modos)", isOn: $m.settings.receiveOnly)
                    Stepper("TOT (tiempo máximo por transmisión): \(model.settings.totSeconds) s",
                            value: $m.settings.totSeconds, in: 30...600, step: 30)
                    if model.settings.totSeconds > 180 {
                        Text("Aviso: algunos reflectores YSF (pYSFReflector3) cortan una TX que supera su límite (190 s en su configuración de ejemplo, 240 s por omisión) y bloquean el indicativo durante un tiempo (15 min en el ejemplo). Para YSF conviene un TOT de 180 s o menos.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Text("Como en un transceptor: con una sesión conectada y un destino, el PTT transmite. No hace falta autorizar ni armar. La conexión, la reconexión y el arranque nunca transmiten; la TX termina sola al perder el enlace, al suspender el Mac, al cambiar de modo, al cerrar la app o al vencer el TOT.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("PTT") {
                    HStack {
                        Text("Atajo (mantener pulsado): \(model.settings.pttShortcut.display)")
                        Button(recording ? "Pulse una tecla… (Esc cancela)" : "Cambiar") { recording ? stopRecording() : startRecording() }
                    }
                    Text("El TOT lo aplica el motor de cada modo, aunque la interfaz no responda. Mientras escribe en un campo de texto, la tecla de PTT escribe y no transmite.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .tabItem { Label("Transmisión", systemImage: "antenna.radiowaves.left.and.right") }

            Form {
                Stepper("Conservar historial: \(model.settings.retentionDays) días", value: $m.settings.retentionDays, in: 7...3650, step: 7)
                Stepper("Máximo de registros: \(model.settings.maxActivityRows)", value: $m.settings.maxActivityRows, in: 1000...500_000, step: 1000)
                Text("Base de datos: \(AppModel.supportDir.appendingPathComponent("actividad.sqlite").path)")
                    .font(.caption).textSelection(.enabled)
            }
            .tabItem { Label("Historial", systemImage: "clock") }

            AppOptionsView()
                .tabItem { Label("Aplicación", systemImage: "macwindow") }

            DirectorySourcesView()
                .tabItem { Label("Directorio M17", systemImage: "list.bullet.rectangle") }
            DirectoriesAndIDsView()
                .tabItem { Label("Directorios e IDs", systemImage: "person.2.badge.gearshape") }

            DiagnosticsView()
                .tabItem { Label("Diagnóstico", systemImage: "stethoscope") }
        }
        .padding(16)
        .frame(width: 760, height: 560)
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            if ev.keyCode != 53 { model.settings.pttShortcut = PTTShortcut(keyCode: ev.keyCode, modifiers: ev.modifierFlags.rawValue) }
            stopRecording()
            return nil
        }
    }
    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }
}

struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var info = ""
    @State private var process = ""
    @State private var last: ProcessMetrics.Snapshot?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("HP6ELA Digital Voice Native \(AppModel.version) · Codec 2 1.2.0 · \(VocoderEngine.libraryVersion) · núcleo CDVProto (C)")
                    .font(.caption)
                Text("Directorio: \(model.directoryStatus.entries) reflectores · usuario: \(model.directoryStatus.user)").font(.caption)
                Text(info).font(.caption.monospaced()).textSelection(.enabled)
                Text(process).font(.caption.monospaced()).textSelection(.enabled)
                HStack {
                    Button("Actualizar diagnóstico") { refresh() }
                    Button("Volver a buscar dispositivos de audio") { model.refreshDevices() }
                }
                Divider()
                VocoderDiagnostics()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        let c = model.player.counters
        let audio = "audio: cola \(model.player.queuedMilliseconds) ms · descartadas \(c.dropped) muestras · vacíos \(c.underruns)"
        let now = ProcessMetrics.snapshot()
        var p = String(format: "proceso: memoria residente %.0f MB · CPU acumulada %.1f s", now.residentMB, now.cpuSeconds)
        if let l = last { p += String(format: " · CPU desde la última actualización %.1f %% de un núcleo", ProcessMetrics.cpuPercent(from: l, to: now)) }
        process = p
        last = now
        let drops = model.linkDrops
        if let b = model.backend {
            Task {
                let d = await b.diagnostics()
                info = audio + "\nnúcleo M17: \(d.state) · datagramas inválidos \(d.badDatagrams) · caídas del enlace en esta sesión \(drops)"
            }
        } else {
            info = audio + "\nnúcleo M17: sin sesión"
        }
    }
}

/// Rendimiento por vocoder (motor común mbelib-neo). Señal sintética, sin red: mide el coste en este Mac.
struct VocoderDiagnostics: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Vocoders MBE (mbelib-neo)").font(.headline)
                Spacer()
                Button(model.vocoderBenchBusy ? "Midiendo…" : "Medir rendimiento") { model.runVocoderBenchmark() }
                    .disabled(model.vocoderBenchBusy)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Vocoder").bold(); Text("Cod. media/máx").bold(); Text("Dec. media/máx").bold()
                    Text("Carga").bold(); Text("Flujos/núcleo").bold()
                }
                .font(.caption)
                ForEach(model.vocoderBench) { r in
                    GridRow {
                        Text(r.kind.name)
                        Text(String(format: "%.3f / %.3f ms", r.encodeAverageMs, r.encodeMaxMs)).monospacedDigit()
                        Text(String(format: "%.3f / %.3f ms", r.decodeAverageMs, r.decodeMaxMs)).monospacedDigit()
                        Text(String(format: "%.2f %%", 100 * r.realTimeLoad)).monospacedDigit()
                        Text("\(r.streamsPerCore)").monospacedDigit()
                    }
                    .font(.caption)
                }
            }
            if model.vocoderBench.isEmpty && !model.vocoderBenchBusy {
                Text("Sin medir. La medida codifica y decodifica 500 tramas (10 s de voz sintética) por vocoder.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Cada trama son 20 ms de audio. Latencia algorítmica del vocoder ≈ 20 ms de trama + análisis; la latencia de red "
                 + "se mide por protocolo. Salida limitada a −1 dBFS (sin recorte); tramas irrecuperables: repetición y silencio "
                 + "como DVSI; pérdidas de red: ocultación. D-STAR (AMBE 2400): decodificación verificada con tramas de un chip DVSI; la interoperabilidad pública la confirma el operador.")
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(VocoderKind.allCases) { k in
                Text("\(k.name): \(k.usedBy)").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// Inicio con macOS (SMAppService, desactivado por defecto), barra de menús y recepción con la ventana cerrada.
struct AppOptionsView: View {
    @Environment(AppModel.self) private var model
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @State private var loginMessage: String?

    var body: some View {
        @Bindable var m = model
        Form {
            Section("Inicio") {
                Toggle("Abrir al iniciar sesión en macOS", isOn: Binding(get: { loginEnabled }, set: { setLogin($0) }))
                if let msg = loginMessage { Text(msg).font(.caption).foregroundStyle(.orange) }
                Toggle("M17: conectar al abrir", isOn: $m.settings.autoConnect)
                Toggle("DMR: conectar al abrir", isOn: $m.settings.dmrAutoConnect)
                Text("Al abrir se restaura el último modo y perfil. La conexión automática nunca arma la TX ni transmite.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Barra de menús") {
                Toggle("Mostrar en la barra de menús", isOn: $m.settings.menuBarExtra)
                Toggle("Seguir recibiendo con la ventana cerrada", isOn: $m.settings.keepRunningInMenuBar)
                    .disabled(!model.settings.menuBarExtra)
                Text("Con esta opción, cerrar la ventana no cierra la app: se reabre desde la barra de menús. Salir la cierra del todo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Reconexión") {
                Text("Pérdida de Internet, reinicio del master y reactivación del Mac: reconexión automática con espera exponencial (2–60 s) y fluctuación ±20 %. Contraseña o indicativo rechazados: sin reintentos (evita bucles y bloqueos). La desconexión manual suspende los reintentos.")
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginMessage = nil
        } catch {
            loginMessage = "macOS no lo permitió: \(error.localizedDescription). Mueva la app a /Aplicaciones o actívela en Ajustes del Sistema → General → Ítems de inicio."
        }
        loginEnabled = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { loginMessage = "Pendiente de aprobación en Ajustes del Sistema → General → Ítems de inicio." }
    }
}

/// Fuentes del directorio M17: oficiales HTTPS primero, espejos HTTP detrás; espejos propios sin recompilar.
/// 0.8.1: por fuente se muestran generación, descarga, antigüedad, registros válidos y descartados con su causa, y las
/// discrepancias entre fuentes.
struct DirectorySourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var url = ""
    @State private var message: String?
    @State private var showDiscrepancies = false

    var body: some View {
        let st = model.directoryStatus
        VStack(alignment: .leading, spacing: 8) {
            List(st.sources) { s in
                HStack(alignment: .top) {
                    Toggle("", isOn: Binding(get: { s.enabled }, set: { on in try? model.directory.setEnabled(url: s.url, on); model.refreshDirectory() }))
                        .labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(s)).font(.callout.weight(.semibold))
                        Text(s.url).font(.caption.monospaced()).textSelection(.enabled)
                        if s.enabled || s.entries > 0 {
                            Text(Self.dates(s)).font(.caption)
                            Text(Self.counts(s)).font(.caption)
                                .foregroundStyle(s.stale ? Color.orange : Color.primary)
                        }
                        if let e = s.lastError {
                            Text(e + (s.usingLastGood ? " — se conserva la copia válida anterior." : "")).font(.caption).foregroundStyle(.orange)
                            if let r = s.attemptReasons, !r.isEmpty {
                                Text("Intento rechazado: \(s.attemptValid ?? 0) válidos, \(s.attemptRejected ?? 0) descartados (\(r))").font(.caption2).foregroundStyle(.orange)
                            }
                            ForEach(s.attemptSamples, id: \.self) { Self.sample($0) }
                        }
                        ForEach(s.rejectSamples, id: \.self) { Self.sample($0) }
                        if let n = s.note { Text(n).font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if s.userDefined {
                        Button(role: .destructive) { try? model.directory.removeSource(url: s.url); model.refreshDirectory() } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 260)
            HStack {
                TextField("Nombre", text: $name).frame(width: 140)
                TextField("https://…/M17Hosts.txt o …/M17Hosts.json", text: $url)
                Button("Añadir espejo") {
                    do { try model.directory.addSource(name: name, url: url); name = ""; url = ""; message = nil }
                    catch { message = error.localizedDescription }
                    model.refreshDirectory()
                }
            }
            if let msg = message { Text(msg).font(.caption).foregroundStyle(.red) }
            Text("Prioridad: entradas manuales > oficiales HTTPS (JSON primero) > otras HTTPS > espejos HTTP > semilla. Una lista generada hace más de \(Int(model.directory.staleAfter / 86_400)) días pasa detrás de las actuales, pero un espejo HTTP nunca va por delante de una fuente HTTPS. Cada fuente se valida por separado y conserva su última copia válida. Ninguna lista sustituye una entrada manual ni un destino ya verificado: la diferencia se anota. Un espejo HTTP solo se descarga si el dominio tiene excepción ATS (datafiles.2ham.link).")
                .font(.caption2).foregroundStyle(.secondary)
            HStack {
                Button(model.directoryBusy ? "Actualizando…" : "Actualizar ahora") { model.updateDirectory() }.disabled(model.directoryBusy)
                Button("Discrepancias (\(st.conflicts) a revisar · \(st.discrepancies.count) en total)") { showDiscrepancies.toggle() }
                    .disabled(st.discrepancies.isEmpty)
                Spacer()
                Text(Self.families(st)).font(.caption).foregroundStyle(.secondary)
            }
            if showDiscrepancies {
                List(st.discrepancies) { d in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(d.name) · \(d.kind.title)\(d.otherStale ? " · fuente desactualizada" : "")\(d.otherInsecure ? " · HTTP" : "")")
                            .font(.caption.weight(.semibold)).foregroundStyle(d.counts ? Color.orange : Color.secondary)
                        Text("En uso: \(d.kept)").font(.caption2.monospaced())
                        Text("No aplicado: \(d.other)").font(.caption2.monospaced())
                    }
                }
                .frame(minHeight: 140)
            }
        }
    }

    static func title(_ s: M17DirectoryStore.SourceStatus) -> String {
        var t = s.name + " · " + s.format.title
        if s.official { t += " · oficial" }
        if !s.https { t += " · HTTP sin cifrar" }
        if s.retired { t += " · retirada" }
        if s.userDefined { t += " · propia" }
        return t
    }

    static func age(_ t: TimeInterval) -> String {
        let h = Int(t / 3600)
        return h < 48 ? "\(h) h" : "\(h / 24) días"
    }

    static func dates(_ s: M17DirectoryStore.SourceStatus) -> String {
        let gen = s.generatedDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? (s.generated ?? "no lo indica")
        let got = s.fetched.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "nunca"
        var t = "Generada: \(gen) · descargada: \(got)"
        if let a = s.age { t += " · antigüedad: \(age(a))\(s.stale ? " (desactualizada: pasa detrás de las actuales)" : "")" }
        return t
    }

    static func counts(_ s: M17DirectoryStore.SourceStatus) -> String {
        var t = "\(s.entries) válidos · \(s.rejected) descartados"
        if !s.rejectReasons.isEmpty { t += " (\(s.rejectReasons))" }
        if s.duplicates > 0 { t += " · \(s.duplicates) repetidos" }
        return t
    }

    static func sample(_ r: M17Rejection) -> some View {
        Text("  línea \(r.line): \(r.text) — \(r.reason.title)").font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
    }

    static func families(_ st: M17DirectoryStore.Status) -> String {
        M17DesignatorFamily.allCases.map { "\($0.title): \(st.families[$0] ?? 0)" }.joined(separator: " · ")
    }
}

/// 0.5.0: actualización de los directorios YSF/NXDN y de la base local de IDs (RadioID).
struct DirectoriesAndIDsView: View {
    @Environment(AppModel.self) private var model
    @State private var token = ""
    @State private var tokenNote: String?

    var body: some View {
        @Bindable var m = model
        Form {
            Section("Directorios de reflectores (YSF y NXDN)") {
                Picker("Actualización automática", selection: $m.settings.hostAutoUpdateHours) {
                    Text("Solo manual").tag(0); Text("Cada 6 h").tag(6); Text("Cada 12 h").tag(12); Text("Cada 24 h").tag(24)
                }
                TextField("Contacto para DVRef (correo o URL)", text: $m.settings.dvrefContact)
                Text("La API anónima de DVRef pide indicativo y un contacto, y admite una consulta cada 6 h. Sin contacto se usan Pi-Star (HTTPS) y las fuentes HTTP de HP3ICC.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(model.hostsBusy ? "Actualizando…" : "Actualizar todos los directorios ahora") { model.updateHosts() }.disabled(model.hostsBusy)
                let _ = model.hostsRevision
                ForEach([HostProtocol.ysf, .nxdn, .p25, .fcs, .allstar], id: \.self) { p in
                    let st = model.hosts.status(p)
                    Text(p.title + ": " + HostText.status(st)).font(.caption)
                }
            }
            Section("Identificación por ID (DMR y NXDN)") {
                Toggle("Actualizar la base local a diario (RadioID)", isOn: $m.settings.radioIDAutoUpdate)
                let st = model.radioIDStatus
                Text(radioIDLine(st)).font(.caption)
                if let e = st.lastError { Text(e).font(.caption).foregroundStyle(.orange) }
                Button("Descargar ahora") { model.updateRadioID(force: true) }
                SecureField("Clave personal de RadioID (opcional)", text: $token)
                HStack {
                    Button("Guardar en el llavero") {
                        guard !token.isEmpty else { return }
                        do { try Keychain.setPassword(token, service: AppModel.radioIDKeychainService, account: "token"); tokenNote = "Clave guardada en el llavero." }
                        catch { tokenNote = error.localizedDescription }
                        token = ""
                    }
                    Button("Borrar") { try? Keychain.delete(service: AppModel.radioIDKeychainService, account: "token"); tokenNote = "Clave borrada." }
                }
                if let n = tokenNote { Text(n).font(.caption) }
                RadioIDSearchView()
                Text("Uso personal según la política de RadioID: la base se descarga como mucho una vez al día, solo para mostrar indicativos aquí, y no se reexporta. Un ID no registrado se muestra como número.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.radioIDStatus = model.radioID.status }
    }

    private func radioIDLine(_ st: RadioIDStore.Status) -> String {
        var s = "DMR: " + String(st.dmrRecords) + " IDs (" + HostText.date(st.dmrUpdated) + ")  ·  NXDN: " + String(st.nxdnRecords)
            + " IDs (" + HostText.date(st.nxdnUpdated) + ")"
        let rejected = st.dmrInvalid + st.nxdnInvalid, dup = st.dmrDuplicates + st.nxdnDuplicates
        if rejected > 0 || dup > 0 { s += "  ·  filas descartadas \(rejected), ID repetidos \(dup)" }
        if let ms = st.lastBuildMilliseconds { s += String(format: "  ·  índice: %.0f ms", ms) }
        return s
    }
}

/// 0.8.0: búsqueda instantánea en la base local por DMR ID o por indicativo (índice en memoria, sin disco).
struct RadioIDSearchView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var nxdn = false
    var body: some View {
        let results = text.trimmingCharacters(in: .whitespaces).count < 2 ? []
            : model.radioID.search(text, kind: nxdn ? .nxdn : .dmr, limit: 12)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("Buscar ID o indicativo", text: $text).textFieldStyle(.roundedBorder)
                Picker("Base", selection: $nxdn) { Text("DMR").tag(false); Text("NXDN").tag(true) }.labelsHidden().frame(width: 90)
            }
            ForEach(results, id: \.id) { r in
                Text("\(String(r.id)) · \(r.callsign) · \(r.name)" + (r.country.isEmpty ? "" : " · \(r.country)")).font(.caption).monospacedDigit()
            }
            if results.isEmpty, text.trimmingCharacters(in: .whitespaces).count >= 2 {
                Text("Sin resultados en la base local.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
