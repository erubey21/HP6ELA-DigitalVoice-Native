// SPDX-License-Identifier: GPL-3.0-or-later
// Decisión de PTT con motivos explícitos (pura, sin E/S). La aplicación la consulta antes de abrir el micrófono;
// el backend vuelve a aplicar su propia política (M17TXPolicy) y el núcleo C sus bloqueos: tres barreras independientes.
import Foundation

public struct TXGateInput: Equatable, Sendable {
    public var armed: Bool
    public var link: DVLinkState
    public var listenOnly: Bool
    public var isLabHost: Bool
    public var labTXEnabled: Bool          // Ajustes → «Permitir TX de laboratorio»
    public var publicTXAuthorized: Bool    // autorización expresa del operador (desactivada por defecto)
    public var micPermission: Bool
    public var receiving: Bool             // otro flujo ocupa el módulo
    public var transmitting: Bool
    public init(armed: Bool, link: DVLinkState, listenOnly: Bool, isLabHost: Bool, labTXEnabled: Bool,
                publicTXAuthorized: Bool, micPermission: Bool, receiving: Bool, transmitting: Bool) {
        self.armed = armed; self.link = link; self.listenOnly = listenOnly; self.isLabHost = isLabHost
        self.labTXEnabled = labTXEnabled; self.publicTXAuthorized = publicTXAuthorized; self.micPermission = micPermission
        self.receiving = receiving; self.transmitting = transmitting
    }
}

public enum TXGate {
    /// Motivos por los que no se puede transmitir ahora (vacío = permitido). Ordenados del más básico al más concreto.
    public static func blockers(_ i: TXGateInput) -> [String] {
        var r: [String] = []
        if i.link != .linked { r.append("Sin enlace con el reflector.") }
        if i.listenOnly { r.append("Conexión solo de escucha (LSTN).") }
        if i.isLabHost {
            if !i.labTXEnabled { r.append("TX de laboratorio desactivada (Ajustes → Transmisión).") }
        } else if !i.publicTXAuthorized {
            r.append("TX hacia reflectores públicos no autorizada (bloqueo por defecto).")
        }
        if !i.micPermission { r.append("Sin permiso de micrófono (Ajustes del Sistema → Privacidad).") }
        if !i.armed { r.append("TX no armada.") }
        if i.receiving { r.append("Otro flujo ocupa el módulo.") }
        if i.transmitting { r.append("Ya hay una transmisión en curso.") }
        return r
    }
    public static func allowed(_ i: TXGateInput) -> Bool { blockers(i).isEmpty }
}

/// 0.5.3: the M17 connection mode (CONN or LSTN) follows the global «Solo recepción» switch, exactly like the other
/// protocols. Before 0.5.3 M17 kept a separate «Solo escucha (LSTN)» preference that defaulted to on and persisted,
/// which left the M17 PTT blocked after the 0.5.0 PTT simplification.
public enum M17LinkMode {
    public static func listenOnly(receiveOnly: Bool) -> Bool { receiveOnly }

    /// True when a live or wanted M17 link uses a mode that no longer matches «Solo recepción» and must be re-established.
    /// Reconnecting never transmits.
    public static func needsReconnect(connectedListenOnly: Bool?, receiveOnly: Bool, linkActiveOrWanted: Bool) -> Bool {
        guard linkActiveOrWanted, let current = connectedListenOnly else { return false }
        return current != listenOnly(receiveOnly: receiveOnly)
    }
}
