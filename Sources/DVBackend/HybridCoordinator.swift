// SPDX-License-Identifier: GPL-3.0-or-later
// Reglas del modo híbrido, sin E/S: qué backend atiende cada protocolo, sesiones únicas y TX exclusiva.
import Foundation

public struct HybridPolicy: Equatable, Codable, Sendable {
    public var assignment: [DVProtocol: DVBackendKind]
    public init(assignment: [DVProtocol: DVBackendKind] = [:]) { self.assignment = assignment }
    /// Por defecto, todo remoto: la 0.4.0 es la línea base y lo autónomo se habilita protocolo a protocolo.
    public func backend(for p: DVProtocol) -> DVBackendKind { assignment[p] ?? .remote }
}

public enum HybridDecision: Equatable, Sendable {
    case allowed
    case denied(String)
}

/// Estado observable del coordinador. Las operaciones devuelven una decisión explícita; nada cambia en silencio.
public struct HybridCoordinator: Equatable, Sendable {
    public private(set) var policy: HybridPolicy
    /// Sesiones activas por familia de red (una por familia, en un único backend).
    public private(set) var sessions: [String: (DVBackendKind)] = [:]
    /// Transmisión activa (solo una en toda la aplicación).
    public private(set) var activeTX: DVProtocol?
    /// Backends disponibles en este momento (p. ej. el remoto requiere túnel SSH; el autónomo, vocoder validado).
    public var available: [DVProtocol: Set<DVBackendKind>] = [:]

    public init(policy: HybridPolicy) { self.policy = policy }

    public static func == (a: HybridCoordinator, b: HybridCoordinator) -> Bool {
        a.policy == b.policy && a.sessions == b.sessions && a.activeTX == b.activeTX && a.available == b.available
    }

    /// Cambio de backend: requiere confirmación del usuario, sin TX ni sesión abierta en esa familia.
    public mutating func reassign(_ p: DVProtocol, to kind: DVBackendKind, userConfirmed: Bool) -> HybridDecision {
        guard userConfirmed else { return .denied("El cambio de backend requiere confirmación explícita.") }
        if activeTX != nil { return .denied("No se cambia de backend durante una transmisión.") }
        if sessions[p.family] != nil { return .denied("Desenlace \(p.displayName) antes de cambiar de backend.") }
        if let av = available[p], !av.contains(kind) { return .denied("El backend \(kind.rawValue) no está disponible para \(p.displayName).") }
        policy.assignment[p] = kind
        return .allowed
    }

    /// Abrir una sesión: impide sesiones duplicadas de la misma familia (p. ej. el mismo indicativo en dos rutas).
    public mutating func openSession(_ p: DVProtocol) -> HybridDecision {
        let kind = policy.backend(for: p)
        if let av = available[p], !av.contains(kind) { return .denied("\(p.displayName): backend \(kind.rawValue) no disponible.") }
        if let existing = sessions[p.family] {
            return existing == kind ? .denied("Ya existe una sesión \(p.family.uppercased()) en \(kind.rawValue).")
                                    : .denied("Hay una sesión \(p.family.uppercased()) abierta en \(existing.rawValue); ciérrela primero.")
        }
        sessions[p.family] = kind
        return .allowed
    }

    public mutating func closeSession(_ p: DVProtocol) {
        sessions[p.family] = nil
        if activeTX?.family == p.family { activeTX = nil }
    }

    /// TX: exclusiva en toda la aplicación y solo sobre una sesión abierta del backend asignado.
    public mutating func requestTX(_ p: DVProtocol, authorized: Bool) -> HybridDecision {
        guard authorized else { return .denied("TX no autorizada para \(p.displayName).") }
        if let a = activeTX { return .denied("Ya hay una transmisión activa en \(a.displayName).") }
        guard sessions[p.family] == policy.backend(for: p) else { return .denied("\(p.displayName) no tiene sesión abierta en su backend asignado.") }
        activeTX = p
        return .allowed
    }

    public mutating func endTX(_ p: DVProtocol) { if activeTX == p { activeTX = nil } }
}
