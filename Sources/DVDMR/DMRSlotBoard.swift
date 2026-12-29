// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): estado independiente de las ranuras TS1 y TS2.
//
// Hasta 0.7.3 la app guardaba una sola «llamada en recepción»: una comunicación en TS2 sobrescribía la de TS1 y el fin
// de TS1 borraba la de TS2 aunque siguiera en el aire. Este tablero guarda por ranura la recepción en curso, la última
// terminada y la transmisión propia, sin AppKit, para que la vista y las pruebas usen la misma lógica.
//
// Recepción simultánea: con perfil dúplex (RPTC «slots» = 3) el master puede enviar las dos ranuras a la vez; con
// simplex (4) ADN envía solo TS2. El tablero no supone nada: refleja lo que llega.
// Transmisión: se conserva la política vigente. Una sola TX activa, iniciada por el operador, y ninguna TX mientras
// alguna ranura recibe (como un punto de acceso simplex; una futura configuración dúplex con módem MMDVM podrá
// relajarlo para la otra ranura, nunca para la misma).
import Foundation

public struct DMRSlotBoard: Equatable, Sendable {
    public struct TX: Equatable, Sendable {
        public var tg: UInt32
        public var privateCall: Bool
        public var since: Date
    }
    public struct Slot: Equatable, Sendable {
        public var rx: DMRCall?
        public var last: DMRCall?
        public var tx: TX?
        public var isIdle: Bool { rx == nil && tx == nil }
    }

    public private(set) var ts1 = Slot()
    public private(set) var ts2 = Slot()

    public init() {}

    public subscript(slot: Int) -> Slot { slot == 1 ? ts1 : ts2 }

    private mutating func modify(_ slot: Int, _ f: (inout Slot) -> Void) {
        if slot == 1 { f(&ts1) } else if slot == 2 { f(&ts2) }
    }

    // MARK: recepción

    public mutating func rxStarted(_ c: DMRCall) { modify(c.slot) { $0.rx = c } }

    /// Solo actualiza si el flujo es el que está en curso en esa ranura (un paquete tardío de otro flujo no lo pisa).
    public mutating func rxUpdated(_ c: DMRCall) {
        modify(c.slot) { s in
            if s.rx == nil || s.rx?.stream == c.stream { s.rx = c }
        }
    }

    /// Cierra la recepción de su ranura. Si en esa ranura ya hay otro flujo en curso, solo se anota como última.
    public mutating func rxEnded(_ c: DMRCall) {
        modify(c.slot) { s in
            if s.rx?.stream == c.stream || s.rx == nil { s.rx = nil }
            s.last = c
        }
    }

    public var activeRX: [DMRCall] { [ts1.rx, ts2.rx].compactMap { $0 }.sorted { $0.start < $1.start } }
    /// Las dos ranuras reciben a la vez.
    public var simultaneousRX: Bool { ts1.rx != nil && ts2.rx != nil }
    /// Recepción más reciente (para las vistas compactas de una línea).
    public var latestRX: DMRCall? { activeRX.last }
    public var latestLast: DMRCall? { [ts1.last, ts2.last].compactMap { $0 }.max { $0.start < $1.start } }

    // MARK: transmisión

    public mutating func txStarted(slot: Int, tg: UInt32, privateCall: Bool, at t: Date = Date()) {
        modify(slot) { $0.tx = TX(tg: tg, privateCall: privateCall, since: t) }
    }
    public mutating func txEnded() { ts1.tx = nil; ts2.tx = nil }
    public var activeTXSlot: Int? { ts1.tx != nil ? 1 : ts2.tx != nil ? 2 : nil }

    /// Motivo por el que no se puede abrir una TX en `slot`; nil = permitida por el tablero (las demás barreras —
    /// enlace, solo recepción, TOT, permiso de micrófono— siguen aparte).
    public func txBlocker(slot: Int) -> String? {
        guard slot == 1 || slot == 2 else { return "ranura TS\(slot) no válida" }
        if let s = activeTXSlot { return "ya hay una transmisión en curso (TS\(s))" }
        let busy = activeRX.map { "TS\($0.slot)" }
        if !busy.isEmpty { return "recepción en curso en \(busy.joined(separator: " y "))" }
        return nil
    }

    public mutating func reset() { self = DMRSlotBoard() }
}
