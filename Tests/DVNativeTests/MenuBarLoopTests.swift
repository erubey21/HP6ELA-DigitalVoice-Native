// SPDX-License-Identifier: GPL-3.0-or-later
// Regresión 0.4.2: bucle de actualización SwiftUI ↔ AppKit del icono de la barra de menús (0.4.1 no pasó la prueba
// de arranque: hilo principal al 100 % en updateMenuBarExtras → KVO isVisible → binding → willSet(\.settings) → …).
//
// Estas pruebas reproducen el ciclo con Observation, sin SwiftUI: «render» registra el seguimiento de lo que lee la
// escena y, cada vez que se invalida, vuelve a «renderizar» y AppKit devuelve el eco (mismo valor) por el binding.
//   - Control negativo: el patrón de 0.4.1 (escribir siempre en el modelo observable) no converge.
//   - Corrección: MenuBarInsertion ignora el eco y el ciclo termina sin ninguna invalidación.
// También se prueba el vigilante del hilo principal que usa la prueba de arranque.
import DVAppState
import Foundation
import Observation
import XCTest

/// Contador seguro para los cierres @Sendable de withObservationTracking.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func inc() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
    func take() -> Int { lock.withLock { let v = n; n = 0; return v } }
}

/// Patrón de 0.4.1: ajustes en un struct dentro de un modelo observable; el binding escribe siempre.
@Observable
private final class NaiveModel {
    struct Settings: Equatable { var menuBarExtra = true; var other = 0 }
    var settings = Settings()
}

final class MenuBarLoopTests: XCTestCase {
    private let maxCycles = 1000

    /// Simula SwiftUI: lee el valor con seguimiento; cada invalidación provoca otra «actualización de la barra»,
    /// en la que AppKit escribe de vuelta el valor actual (eco). Devuelve cuántas invalidaciones hubo.
    private func runFeedbackLoop(read: @escaping () -> Bool, echo: @escaping (Bool) -> Void) -> Int {
        let invalidations = Counter()
        var cycles = 0
        func render() -> Bool {
            withObservationTracking({ read() }, onChange: { invalidations.inc() })
        }
        var shown = render()
        echo(shown)                                   // primera configuración del NSStatusItem
        while invalidations.take() > 0 && cycles < maxCycles {
            cycles += 1
            shown = render()                          // graphDidChange → updateMenuBarExtras
            echo(shown)                               // KVO isVisible → setter del binding
        }
        return cycles
    }

    func testNegativeControlNaivePatternDoesNotConverge() {
        let m = NaiveModel()
        let cycles = runFeedbackLoop(read: { m.settings.menuBarExtra }, echo: { m.settings.menuBarExtra = $0 })
        XCTAssertEqual(cycles, maxCycles, "el patrón de 0.4.1 debe reproducir el bucle (si no, la prueba no discrimina)")
    }

    func testGuardedInsertionConvergesWithoutInvalidations() {
        let s = MenuBarInsertion(true)
        let cycles = runFeedbackLoop(read: { s.isInserted }, echo: { s.set($0) })
        XCTAssertEqual(cycles, 0)
        XCTAssertEqual(s.appliedChanges, 0)
        XCTAssertEqual(s.ignoredEchoes, 1)
        XCTAssertTrue(s.isInserted)
    }

    func testEchoesDoNotNotifyObserversOrSettings() {
        let s = MenuBarInsertion(true)
        let fired = Counter()
        var saved: [Bool] = []
        s.onChange = { saved.append($0) }
        withObservationTracking({ _ = s.isInserted }, onChange: { fired.inc() })
        for _ in 0..<500 { s.set(true) }
        XCTAssertEqual(fired.value, 0)
        XCTAssertEqual(s.ignoredEchoes, 500)
        XCTAssertEqual(saved, [])
    }

    func testRealChangeAppliesOnceAndThenConverges() {
        let s = MenuBarInsertion(true)
        var saved: [Bool] = []
        s.onChange = { saved.append($0) }
        let fired = Counter()
        withObservationTracking({ _ = s.isInserted }, onChange: { fired.inc() })
        XCTAssertTrue(s.set(false))                   // el usuario quita el icono
        XCTAssertEqual(fired.value, 1)
        XCTAssertEqual(saved, [false])
        // AppKit devuelve el nuevo valor: el ciclo termina sin más cambios.
        let cycles = runFeedbackLoop(read: { s.isInserted }, echo: { s.set($0) })
        XCTAssertEqual(cycles, 0)
        XCTAssertEqual(s.appliedChanges, 1)
        XCTAssertEqual(saved, [false])
    }

    // MARK: vigilante del hilo principal

    func testWatchdogDetectsBlockedMainThreadOnce() {
        let reports = Counter()
        let w = MainThreadWatchdog(threshold: 0.3, interval: 0.05) { _, stage in
            if stage == "bloqueo de prueba" { reports.inc() }
        }
        w.setStage("bloqueo de prueba")
        w.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))   // latidos normales
        Thread.sleep(forTimeInterval: 1.0)                        // hilo principal ocupado
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))   // vuelve a responder
        w.stop()
        XCTAssertEqual(w.stallsDetected, 1)
        XCTAssertEqual(reports.value, 1)
        XCTAssertGreaterThan(w.beatsReceived, 0)
    }

    func testWatchdogQuietWhenMainThreadResponsive() {
        let w = MainThreadWatchdog(threshold: 0.3, interval: 0.05) { _, _ in }
        w.start()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        w.stop()
        XCTAssertEqual(w.stallsDetected, 0)
        XCTAssertGreaterThan(w.beatsReceived, 5)
    }
}
