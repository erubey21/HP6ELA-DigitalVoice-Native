// SPDX-License-Identifier: GPL-3.0-or-later
// HP6ELA Digital Voice Native. Public edition (0.9.0-rc5): net.hp6ela.digitalvoice.native.public, with its own settings,
// support folder and keychain services (StorageIdentity); it imports nothing from the private edition
// (net.hp6ela.digitalvoice.native, which until 0.4.4 was com.hp6ela.digitalvoice.native). Coexists with the 0.4.0 remote app.
import AppKit
import DVActivity
import DVAppState
import DVDirectory
import DVDMR
import DVVocoder
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)      // ejecutable SwiftPM: asegurar Dock y menú
        NSApp.activate(ignoringOtherApps: true)
        if AppModel.isSmokeTest { runSmokeTest() }
    }

    /// Prueba de arranque (Scripts/build_app.sh), heredada de la 0.4.0: sin red ni micrófono, ejercita estado,
    /// directorio, actividad y audio; debe cerrarse sola. Si el hilo principal se bloquea, el script lo detecta.
    private func runSmokeTest() {
        SmokeDiagnostics.stage("aplicación iniciada")
        Task { @MainActor [weak self] in
            func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await pause(1.5)
            guard let m = self?.model else { print("SMOKE-SIN-MODELO"); fflush(stdout); NSApp.terminate(nil); return }
            SmokeDiagnostics.stage("estado, directorio y audio")
            print("SMOKE-DIRECTORIO \(m.reflectors.count)"); fflush(stdout)
            m.muted.toggle(); await pause(0.3); m.muted.toggle()
            m.activityQuery = "HP6"; await pause(0.3); m.activityQuery = ""
            m.player.start(deviceUID: nil); m.player.enqueue([Int16](repeating: 0, count: 320)); await pause(0.5); m.player.stop()
            m.refreshDevices(); await pause(0.5)
            m.activitySection = .technical; await pause(0.2); m.activitySection = .communications
            SmokeDiagnostics.stage("banco de vocoders")
            m.runVocoderBenchmark()
            for _ in 0..<40 where m.vocoderBenchBusy { await pause(0.25) }
            for b in m.vocoderBench {
                print(String(format: "SMOKE-VOCODER %@ cod %.3f ms dec %.3f ms carga %.2f %%", b.kind.rawValue,
                             b.encodeAverageMs, b.decodeAverageMs, 100 * b.realTimeLoad))
            }
            guard m.vocoderBench.count == 3 else { print("SMOKE-VOCODERS-FALLO"); fflush(stdout); NSApp.terminate(nil); return }
            // Motor DMR completo dentro de la app (sin red): sesión Homebrew con SHA-256 contra un master en memoria,
            // TX de 30 tramas AMBE+2 → ráfagas → eco → RX y decodificación.
            SmokeDiagnostics.stage("motor DMR")
            let cpu0 = SmokeDiagnostics.cpuSeconds()
            if let r = await DMRSelfTest.run() { print("SMOKE-DMR-OK \(r)") } else { print("SMOKE-DMR-FALLO") }
            print(String(format: "SMOKE-CPU motor DMR (TX 30 tramas + eco RX 30 tramas, 1,2 s de audio): %.1f ms de CPU del proceso",
                         (SmokeDiagnostics.cpuSeconds() - cpu0) * 1000))
            fflush(stdout)
            // 0.8.0: índice de identificaciones, antes (diccionario de cadenas) y ahora (índice compacto), compilación
            // Release, 300 000 filas sintéticas con la forma de RadioID. Fuera del hilo principal.
            SmokeDiagnostics.stage("índice RadioID")
            let bench = await Task.detached(priority: .utility) { RadioIDBenchmark.run(rows: 300_000) }.value
            print("SMOKE-RADIOID " + bench.line)
            if !bench.identical { print("SMOKE-RADIOID-FALLO resultados distintos") }
            fflush(stdout)
            print("SMOKE-DISPOSITIVOS entradas=\(m.inputs.count) salidas=\(m.outputs.count)")
            // Barra de menús: los ecos de AppKit se ignoran y no hay cambios espurios del ajuste.
            print("SMOKE-BARRA-MENUS insertado=\(m.menuBar.isInserted) ecos_ignorados=\(m.menuBar.ignoredEchoes) cambios=\(m.menuBar.appliedChanges)")
            SmokeDiagnostics.stage("cierre")
            let (beats, stalls) = SmokeDiagnostics.summary()
            if stalls == 0 && beats > 0 && m.menuBar.appliedChanges == 0 {
                print("SMOKE-HILO-PRINCIPAL-OK latidos=\(beats) bloqueos=0")
            } else {
                print("SMOKE-HILO-PRINCIPAL-FALLO latidos=\(beats) bloqueos=\(stalls) cambios_barra=\(m.menuBar.appliedChanges)")
            }
            print("SMOKE-OK"); fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    /// 0.4.0: con «seguir en la barra de menús», cerrar la ventana no cierra la app (la recepción continúa).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(model?.settings.keepRunningInMenuBar ?? false)
    }

    /// Cierre: termina TX con trama final y envía DISC antes de salir.
    func applicationWillTerminate(_ notification: Notification) { model?.shutdown() }
}

@main
struct HP6ELADigitalVoiceNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    init() {
        // 0.4.2: el vigilante arranca antes que cualquier escena (en 0.4.1 el bucle empezó antes de
        // applicationDidFinishLaunching) y la salida va línea a línea (si el proceso se mata, no se pierde).
        if AppModel.isSmokeTest { SmokeDiagnostics.begin() }
    }

    var body: some Scene {
        WindowGroup("HP6ELA Digital Voice Native", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 1080, minHeight: 700)
                .onAppear { if delegate.model !== model { delegate.model = model } }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Acerca de HP6ELA Digital Voice Native") { AboutPanel.show() }
                Button("Identidad del operador…") { model.onboardingVisible = true }
            }
            CommandGroup(after: .help) {
                Button("Apoyar el proyecto (PayPal)…") { _ = NSWorkspace.shared.open(ProjectLinks.donation) }
                Button("Escribir al autor…") { _ = NSWorkspace.shared.open(ProjectLinks.supportMail) }
            }
            CommandMenu("Conexión") {
                Button("Conectar") { model.connectActiveMode() }.keyboardShortcut("k", modifiers: [.command])
                Button("Desconectar") { model.disconnectActiveMode() }.keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Button("Actualizar directorio") { model.updateDirectory() }
            }
        }
        Settings {
            SettingsView().environment(model)
        }
        // 0.4.2: AppKit vuelve a escribir este binding (KVO de NSStatusItem.isVisible) cada vez que SwiftUI actualiza
        // la barra de menús. Un eco con el mismo valor solo se cuenta; un cambio real (el usuario quita el icono) se
        // aplica fuera de la actualización en curso. Nunca se escribe `settings` desde aquí.
        MenuBarExtra("HP6ELA Digital Voice", systemImage: "dot.radiowaves.left.and.right",
                     isInserted: Binding(get: { [model] in model.menuBar.isInserted },
                                         set: { [model] v in
                                             if v == model.menuBar.isInserted { model.menuBar.set(v) }
                                             else { Task { @MainActor in model.menuBar.set(v) } }
                                         })) {
            MenuBarContent().environment(model)
        }
    }
}

/// Menú de la barra de menús: estado, conexión del modo activo y apertura de la ventana.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let dmr = model.settings.activeMode == "DMR"
        if let rc = model.reflectorController { Text("\(rc.mode.title) · \(rc.destinationLabel)") }
        else { Text(dmr ? "DMR · \(model.settings.dmrProfile.host)" : "M17 · \(model.settings.reflector) \(model.settings.module)") }
        Text(model.activeModeStatus)
        if let c = model.dmr.rxCall, dmr { Text("RX: ID \(String(c.src)) → TG \(String(c.dst))") }
        Divider()
        Button("Conectar") { model.connectActiveMode() }
        Button("Desconectar") { model.disconnectActiveMode() }
        Divider()
        Button("Mostrar ventana") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Button("Salir") { NSApp.terminate(nil) }
    }
}

/// Prueba integral del motor DMR para la prueba de arranque.
enum DMRSelfTest {
    static func run() async -> String? {
        // Loopback identity for the in-memory master only (the public edition has no operator identity by default).
        var p = DMRProfile.adn7141(callsign: "N0CALL", dmrID: 1_234_567, essid: 1); p.host = "127.0.0.1"
        let master = DMRLoopbackMaster(password: "prueba-de-arranque")
        let s = DMRSession(profile: p, makeTransport: { _, _ in master })
        let counter = SelfTestCounter()
        s.audioSink = { counter.add($0.count) }
        do { try s.connect(password: "prueba-de-arranque") } catch { return nil }
        var connected = false, frames: UInt32 = 0
        var stats: DMRTXStats?
        let deadline = Date().addingTimeInterval(8)
        let consumer = Task { () -> (Bool, UInt32, DMRTXStats?) in
            var c = false
            var st: DMRTXStats?
            for await e in s.events {
                if case .txProgress(let x) = e { st = x }
                if case .link(.connected) = e, !c {
                    c = true
                    s.txPolicy = DMRTXPolicy(allowLabHosts: true)
                    try? s.beginTX(tg: DMRTalkgroup.parrot)
                    for k in 0..<30 { s.submitPCM((0..<160).map { Int16(4000 * sin(Double(k * 160 + $0) * 0.07)) }) }
                    s.endTX()
                }
                if case .rxEnd(let call) = e { return (c, call.frames, st) }
            }
            return (c, 0, st)
        }
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            if counter.value >= 30 * 160 { break }
        }
        try? await Task.sleep(for: .milliseconds(200))
        consumer.cancel()
        (connected, frames, stats) = await consumer.value
        s.disconnect()
        guard connected, frames == 30, counter.value == 30 * 160, master.receivedOptions == "PASS=<oculto>",
              let st = stats, st.micFrames == 30, st.voiceBursts == 10, st.dmrdSent == 12, st.sendErrors == 0,
              st.headerSent, st.terminatorSent else { return nil }
        return "sesión SHA-256 + SelfService · 30 tramas AMBE+2 → 10 ráfagas → 12 DMRD (cabecera, voz, terminador, 0 errores) → eco → 30 tramas decodificadas"
    }
}

final class SelfTestCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func add(_ k: Int) { lock.withLock { n += k } }
    var value: Int { lock.withLock { n } }
}

/// Diagnóstico de la prueba de arranque (0.4.2): salida línea a línea, etapa en curso y vigilante del hilo principal.
/// Umbral de 5 s: ninguna operación legítima de la app ocupa el hilo principal tanto tiempo (el banco de vocoders y el
/// motor DMR trabajan fuera de él). El vigilante informa; no termina el proceso (el script toma la muestra).
@MainActor
enum SmokeDiagnostics {
    private static var watchdog: MainThreadWatchdog?

    static func begin() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let w = MainThreadWatchdog(threshold: 5) { seconds, stage in
            let line = String(format: "SMOKE-HILO-PRINCIPAL-SIN-RESPUESTA %.1f s (etapa: %@)\n", seconds, stage)
            FileHandle.standardOutput.write(Data(line.utf8))
        }
        watchdog = w
        w.start()
        print("SMOKE-INICIO")
    }

    static func stage(_ s: String) {
        watchdog?.setStage(s)
        print("SMOKE-ETAPA \(s)")
    }

    /// Tiempo de CPU (usuario + sistema) consumido por el proceso, en segundos.
    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    static func summary() -> (beats: Int, stalls: Int) {
        (watchdog?.beatsReceived ?? 0, watchdog?.stallsDetected ?? 0)
    }
}

/// 0.9.0-rc4: About panel with author, licence and the voluntary donation link (opens PayPal in the browser).
@MainActor
enum AboutPanel {
    static func show() {
        let body = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        func add(_ s: String, link: URL? = nil) {
            var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            if let link { a[.link] = link }
            body.append(NSAttributedString(string: s, attributes: a))
        }
        add("Native multimode digital voice application for macOS, designed for the amateur radio community.\n")
        add("Aplicación nativa multimodo de voz digital para macOS, desarrollada para la comunidad de radioaficionados.\n\n")
        add("Edición pública · \(AppModel.storage.bundleID)\n")
        add("Autor: \(ProjectLinks.author) · ")
        add(ProjectLinks.supportEmail, link: ProjectLinks.supportMail)
        add("\nGPL-3.0-or-later. Incluye Codec 2 (LGPL-2.1), mbelib-neo (GPL-2.0-or-later) y PFFFT; ver THIRD-PARTY-NOTICES.\n")
        add("Sin respaldo oficial de Apple, DVSI, DVSwitch, ADN Systems ni de las redes mencionadas.\n\n")
        add("Gratuita, sin publicidad ni funciones de pago. ")
        add("Support the development of HP6ELA Digital Voice Native", link: ProjectLinks.donation)
        add(" — su aportación voluntaria ayuda a financiar desarrollo, pruebas, equipos y distribución.")
        NSApp.orderFrontStandardAboutPanel(options: [.credits: body])
        NSApp.activate(ignoringOtherApps: true)
    }
}
