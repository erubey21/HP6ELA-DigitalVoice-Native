// SPDX-License-Identifier: GPL-3.0-or-later
// Reconexión por cambio de red con antirrebote (0.3.0). En 0.2.1 cualquier transición «sin red → con red» de
// NWPathMonitor provocaba una conexión nueva; las interfaces virtuales (VPN, Tailscale, puentes de máquinas virtuales,
// AWDL) generan rebotes de milisegundos y cada uno producía en Gateway Activity un par «Conectando / Desenlazado».
// Ahora solo se fuerza la reconexión si la red estuvo caída de verdad (≥ minDown), el enlace está esperando un
// reintento (no enlazado ni conectando) y no se reconectó por esta vía en los últimos minInterval segundos.
import Foundation

public struct PathReconnectGate: Sendable {
    public let minDown: TimeInterval
    public let minInterval: TimeInterval
    private var downSince: TimeInterval?
    private var lastReconnect: TimeInterval?

    public init(minDown: TimeInterval = 2, minInterval: TimeInterval = 10) {
        self.minDown = minDown; self.minInterval = minInterval
    }

    /// `waitingRetry`: el enlace está en espera de reintento (o inactivo con la conexión deseada).
    /// Devuelve true si hay que reconectar ahora.
    public mutating func update(satisfied: Bool, at t: TimeInterval, wantConnected: Bool, waitingRetry: Bool) -> Bool {
        if !satisfied {
            if downSince == nil { downSince = t }
            return false
        }
        guard let d = downSince else { return false }
        downSince = nil
        guard t - d >= minDown, wantConnected, waitingRetry else { return false }
        if let l = lastReconnect, t - l < minInterval { return false }
        lastReconnect = t
        return true
    }
}
