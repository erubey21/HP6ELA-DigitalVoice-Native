// SPDX-License-Identifier: GPL-3.0-or-later
// Estado «icono en la barra de menús» (0.4.2).
//
// Causa raíz del bloqueo de 0.4.1 en la prueba de arranque (muestra de `sample` en el M5, 827/827 muestras del hilo
// principal en este ciclo, sin esperas):
//   AppMenuBarExtrasController.updateMenuBarExtras → MenuBarExtraController.updateConfiguration asigna
//   NSStatusItem.isVisible → KVO → MenuBarExtraController.observeValue → setter del Binding «isInserted»
//   (App.swift:82) → `model.settings.menuBarExtra = $0` → ObservationRegistrar.willSet(\.settings) aunque el valor
//   no cambie → se invalidan todas las vistas que leen `settings` (también la escena) → GraphHost.flushTransactions →
//   AppGraph.graphDidChange → updateMenuBarExtras → … indefinidamente. Era un bucle activo (livelock), no un interbloqueo:
//   la cola principal nunca se vaciaba, la tarea de la prueba de arranque no llegó a ejecutarse (smoke.log vacío).
//
// Corrección: el binding lee y escribe este objeto pequeño en lugar del struct de ajustes. Un eco de AppKit con el mismo
// valor no toca el estado observable (no hay willSet, no se invalida nada), así que el ciclo se corta en la primera
// vuelta. Solo un cambio real (el usuario quita el icono, o lo cambia en Ajustes) se registra, una vez.
import Observation

/// Se usa desde el hilo principal (AppModel es @MainActor); sin aislamiento propio para poder crearse como valor
/// inicial de una propiedad y probarse directamente con XCTest.
@Observable
public final class MenuBarInsertion {
    /// Lo que lee el binding de MenuBarExtra.
    public private(set) var isInserted: Bool
    /// Ecos ignorados (mismo valor): diagnóstico de la prueba de arranque y de las pruebas de regresión.
    @ObservationIgnored public private(set) var ignoredEchoes = 0
    /// Cambios reales aplicados.
    @ObservationIgnored public private(set) var appliedChanges = 0
    /// Se llama solo con cambios reales (para guardar el ajuste). No se llama con ecos.
    @ObservationIgnored public var onChange: ((Bool) -> Void)?

    public init(_ inserted: Bool) { isInserted = inserted }

    /// Escritura desde AppKit (KVO de NSStatusItem.isVisible) o desde Ajustes. Devuelve true si cambió el estado.
    @discardableResult
    public func set(_ value: Bool) -> Bool {
        guard value != isInserted else { ignoredEchoes += 1; return false }
        isInserted = value
        appliedChanges += 1
        onChange?(value)
        return true
    }
}
