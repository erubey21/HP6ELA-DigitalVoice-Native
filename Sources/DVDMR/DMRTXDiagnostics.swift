// SPDX-License-Identifier: GPL-3.0-or-later
// Diagnóstico de transmisión DMR (0.4.3): contadores de toda la cadena micrófono → AMBE+2 → DMRD → master, y
// detección del eco del Parrot (TG 9990–9999). Solo cuenta lo que ocurre en este equipo y lo que el master devuelve;
// no inventa métricas de RF.
import Foundation

/// Estado de una transmisión, de principio a fin.
public struct DMRTXStats: Equatable, Sendable {
    public var tg: UInt32 = 0
    public var privateCall = false
    public var slot = 2
    /// Tramas de 160 muestras (20 ms) que llegaron del micrófono durante la TX.
    public var micFrames: UInt32 = 0
    /// Tramas descartadas por tamaño distinto de 160 muestras.
    public var rejectedFrames: UInt32 = 0
    /// Tramas codificadas en AMBE+2 (3 por ráfaga de voz).
    public var encodedFrames: UInt32 = 0
    /// Ráfagas de voz completas (60 ms cada una).
    public var voiceBursts: UInt32 = 0
    /// Paquetes DMRD aceptados por el núcleo y enviados al master: cabecera + ráfagas + terminador.
    public var dmrdSent: UInt32 = 0
    /// Paquetes que el núcleo rechazó (con el motivo del último).
    public var sendErrors: UInt32 = 0
    public var lastSendError: String?
    public var headerSent = false
    public var terminatorSent = false
    public var started: Date?
    public var ended: Date?

    public init() {}

    public var seconds: TimeInterval {
        guard let s = started else { return 0 }
        return (ended ?? Date()).timeIntervalSince(s)
    }

    /// Una línea para Gateway Activity y el diagnóstico copiable.
    public var summary: String {
        var t = "micrófono \(micFrames) tramas · AMBE+2 \(encodedFrames) · ráfagas de voz \(voiceBursts) · DMRD enviados \(dmrdSent)"
        t += " (cabecera \(headerSent ? "sí" : "no"), terminador \(terminatorSent ? "sí" : "no"))"
        if rejectedFrames > 0 { t += " · tramas descartadas \(rejectedFrames)" }
        if sendErrors > 0 { t += " · errores de envío \(sendErrors): \(lastSendError ?? "—")" }
        return t
    }

    /// Problemas detectables en este equipo (vacío si la cadena local funcionó).
    public var localProblems: [String] {
        var p: [String] = []
        if !headerSent { p.append("no se envió la cabecera de voz") }
        if micFrames == 0 { p.append("no llegó audio del micrófono durante la TX") }
        if rejectedFrames > 0 { p.append("\(rejectedFrames) tramas del micrófono con tamaño incorrecto") }
        if micFrames > 0 && voiceBursts == 0 { p.append("la TX fue demasiado corta para completar una ráfaga (60 ms)") }
        if sendErrors > 0 { p.append("el núcleo rechazó \(sendErrors) paquetes: \(lastSendError ?? "—")") }
        if ended != nil && !terminatorSent { p.append("no se envió el terminador (fin por pérdida de enlace)") }
        return p
    }
}

/// Seguimiento del eco del Parrot tras una TX de grupo a TG 9990–9999.
public struct ParrotEchoWatch: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case waiting(since: Date)
        case receiving(src: UInt32)
        case received(src: UInt32, frames: UInt32, seconds: TimeInterval)
        case missing(dmrdInSinceTX: UInt64, seconds: TimeInterval)
    }

    public private(set) var state: State = .idle
    public let timeout: TimeInterval
    private var tg: UInt32 = 0
    private var dmrdInAtEnd: UInt64 = 0

    public init(timeout: TimeInterval = 15) { self.timeout = timeout }

    public static func isParrot(tg: UInt32, privateCall: Bool) -> Bool { !privateCall && (9990...9999).contains(tg) }

    /// Fin de una TX propia. Solo vigila llamadas de grupo a un TG de Parrot.
    public mutating func txEnded(tg: UInt32, privateCall: Bool, at: Date, dmrdIn: UInt64) {
        guard Self.isParrot(tg: tg, privateCall: privateCall) else { state = .idle; return }
        self.tg = tg
        dmrdInAtEnd = dmrdIn
        state = .waiting(since: at)
    }

    /// Comienzo de una recepción: es el eco si va al mismo TG de Parrot (ADN solo lo devuelve al peer que llamó).
    @discardableResult
    public mutating func rxStarted(_ c: DMRCall) -> Bool {
        guard case .waiting = state, !c.privateCall, c.dst == tg else { return false }
        state = .receiving(src: c.src)
        return true
    }

    @discardableResult
    public mutating func rxEnded(_ c: DMRCall) -> Bool {
        guard case .receiving(let src) = state, c.dst == tg else { return false }
        state = .received(src: src, frames: c.frames, seconds: c.duration)
        return true
    }

    /// Llamar periódicamente; devuelve true cuando vence el plazo sin eco.
    @discardableResult
    public mutating func check(now: Date, dmrdIn: UInt64) -> Bool {
        guard case .waiting(let since) = state, now.timeIntervalSince(since) >= timeout else { return false }
        state = .missing(dmrdInSinceTX: dmrdIn &- dmrdInAtEnd, seconds: now.timeIntervalSince(since))
        return true
    }

    public mutating func reset() { state = .idle }

    public var description: String? {
        switch state {
        case .idle: return nil
        case .waiting: return "Esperando el eco del Parrot (TG \(tg))…"
        case .receiving(let src): return "Recibiendo el eco del Parrot (ID \(src) → TG \(tg))"
        case .received(let src, let f, let s):
            return String(format: "Eco del Parrot recibido: %u tramas (%.1f s), ID %u → TG %u", f, s, src, tg)
        case .missing(let n, let s):
            return n == 0
                ? String(format: "Sin eco del Parrot en %.0f s: el master no devolvió ningún paquete de voz desde el fin de la TX", s)
                : String(format: "Sin eco del Parrot en %.0f s, aunque llegaron %llu paquetes DMRD de otras llamadas", s, n)
        }
    }
}
