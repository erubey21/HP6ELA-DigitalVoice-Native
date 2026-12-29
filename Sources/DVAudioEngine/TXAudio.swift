// SPDX-License-Identifier: GPL-3.0-or-later
// Copiado de HP6ELA Digital Voice 0.4.0 (Sources/DVCore/TXCore.swift, SHA-256
// 7a53fe2945aadbc87b63b39b68f2722d05c29b327009c43dc3da171d78395b78): TXAudioProcessor, PTTShortcut, PTTDebouncer y
// TOTClock, sin cambios de comportamiento. Único cambio: la constante de 160 muestras pasa a ser propia del tipo
// (en 0.4.0 venía de TXAudioFrame). La 0.4.0 no se modifica.
import Foundation

// MARK: - Procesado de audio TX (8 kHz)

/// Cadena de captura -> trama: ganancia (dB), limitador de pico con ataque inmediato y liberacion suave
/// (ninguna muestra supera el techo: sin recorte digital que maltrate el vocoder), division en tramas de
/// 160 muestras y medidor real (RMS y pico en dBFS). No es seguro entre hilos: el llamador lo protege.
public struct TXAudioProcessor: Sendable {
    public static let samplesPerFrame = 160
    public var gainDB: Double { didSet { gainLinear = Float(pow(10, max(-24, min(24, gainDB)) / 20)) } }
    public let ceilingDBFS: Double
    private var gainLinear: Float
    private var env: Float = 1
    private var pending: [Float] = []
    public private(set) var limitedFrames = 0
    public private(set) var frames = 0
    public private(set) var lastRMSDB: Double = -120
    public private(set) var lastPeakDB: Double = -120
    /// Pico de entrada (antes de la ganancia) para detectar saturacion del propio microfono.
    public private(set) var inputClipFrames = 0

    public init(gainDB: Double = 0, ceilingDBFS: Double = -3) {
        self.gainDB = gainDB
        self.ceilingDBFS = ceilingDBFS
        self.gainLinear = Float(pow(10, max(-24, min(24, gainDB)) / 20))
    }

    /// Entrada: Float [-1, 1] a 8 kHz (ya remuestreada). Salida: tramas completas de 160 muestras Int16.
    public mutating func process(_ x: [Float]) -> [[Int16]] {
        pending.append(contentsOf: x)
        var out: [[Int16]] = []
        let ceil = Float(pow(10, min(0, ceilingDBFS) / 20))
        while pending.count >= TXAudioProcessor.samplesPerFrame {
            let block = Array(pending.prefix(TXAudioProcessor.samplesPerFrame))
            pending.removeFirst(TXAudioProcessor.samplesPerFrame)
            var peakIn: Float = 0
            for v in block { peakIn = max(peakIn, abs(v)) }
            if peakIn >= 0.999 { inputClipFrames += 1 }
            let peak = peakIn * gainLinear
            var g: Float = gainLinear
            if peak > ceil { g = ceil / max(peakIn, 1e-9) }
            let release: Float = 1.0593                     // +0,5 dB por trama
            g = min(g, env * release, gainLinear)
            if peakIn * g > ceil { g = ceil / max(peakIn, 1e-9) }
            if g < gainLinear - 1e-6 { limitedFrames += 1 }
            env = g
            var f = [Int16](repeating: 0, count: block.count)
            var sum = 0.0, pk = 0.0
            for i in 0..<block.count {
                let y = max(-ceil, min(ceil, block[i] * g))
                f[i] = Int16((y * 32767).rounded())
                let d = Double(y); sum += d * d; pk = max(pk, abs(d))
            }
            frames += 1
            let rms = (sum / Double(block.count)).squareRoot()
            lastRMSDB = rms <= 1e-6 ? -120 : 20 * log10(rms)
            lastPeakDB = pk <= 1e-6 ? -120 : 20 * log10(pk)
            out.append(f)
        }
        return out
    }

    public mutating func reset() { pending.removeAll(); env = 1 }

    public var limitedPercent: Double { frames == 0 ? 0 : 100 * Double(limitedFrames) / Double(frames) }
}

// MARK: - PTT: atajo, antirrebote y TOT

/// Atajo de teclado del PTT (mantener pulsado). `keyCode` de macOS y modificadores (NSEvent.ModifierFlags.rawValue
/// filtrado a cmd/opt/ctrl/shift).
public struct PTTShortcut: Equatable, Sendable, Codable {
    public var keyCode: UInt16
    public var modifiers: UInt
    public static let relevantMask: UInt = (1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)   // shift ctrl opt cmd
    public static let `default` = PTTShortcut(keyCode: 49, modifiers: 0)                    // barra espaciadora

    public init(keyCode: UInt16, modifiers: UInt) { self.keyCode = keyCode; self.modifiers = modifiers & Self.relevantMask }

    public func matches(keyCode k: UInt16, modifiers m: UInt) -> Bool {
        k == keyCode && (m & Self.relevantMask) == modifiers
    }

    public var display: String {
        var s = ""
        if modifiers & (1 << 18) != 0 { s += "⌃" }
        if modifiers & (1 << 19) != 0 { s += "⌥" }
        if modifiers & (1 << 17) != 0 { s += "⇧" }
        if modifiers & (1 << 20) != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    public static func keyName(_ k: UInt16) -> String {
        let names: [UInt16: String] = [49: "Espacio", 36: "Retorno", 48: "Tab", 53: "Esc", 51: "Borrar", 122: "F1", 120: "F2",
                                       99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
                                       103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 123: "←", 124: "→",
                                       125: "↓", 126: "↑", 0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H",
                                       34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q",
                                       15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z"]
        return names[k] ?? "tecla \(k)"
    }
}

/// Proteccion contra PTT accidental: una pulsacion solo cuenta si se mantiene `minHold` (toques, rebotes y
/// repeticiones del teclado no transmiten). Determinista: el tiempo lo aporta el llamador.
public struct PTTDebouncer: Sendable {
    public let minHold: TimeInterval
    public private(set) var downAt: TimeInterval?
    public private(set) var engaged = false

    public init(minHold: TimeInterval = 0.15) { self.minHold = minHold }

    public mutating func press(at t: TimeInterval) { if downAt == nil { downAt = t; engaged = false } }

    /// Llamar periodicamente mientras se mantiene: devuelve true una sola vez, al superar `minHold`.
    public mutating func poll(at t: TimeInterval) -> Bool {
        guard let d = downAt, !engaged, t - d >= minHold else { return false }
        engaged = true
        return true
    }

    /// Devuelve true si la pulsacion habia llegado a transmitir (hay que soltar el PTT).
    public mutating func release() -> Bool {
        let was = engaged
        downAt = nil; engaged = false
        return was
    }
}

/// Cuenta atras del TOT del servidor. El servidor es la autoridad (corta por su cuenta); la app solo informa.
public struct TOTClock: Equatable, Sendable {
    public let maxSeconds: Int
    public let startedAt: Date
    public var serverRemaining: Double?

    public init(maxSeconds: Int, startedAt: Date) { self.maxSeconds = maxSeconds; self.startedAt = startedAt }

    public func remaining(at now: Date = Date()) -> Double {
        let local = Double(maxSeconds) - now.timeIntervalSince(startedAt)
        return max(0, min(local, serverRemaining ?? local))
    }

    public func isWarning(at now: Date = Date()) -> Bool { remaining(at: now) <= 10 }

    public static func format(_ s: Double) -> String {
        let v = Int(s.rounded(.up))
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

/// 0.5.3: shared TX supervision used by every protocol controller (M17, DMR, YSF, NXDN and later P25).
/// - TOT pre-warning: `pollWarning` returns true exactly once per transmission when `warningLead` seconds remain.
/// - Release rule: after a TOT cut-off with the PTT still held, a new transmission is refused until the PTT is released.
/// Pure value type (no timers, no audio) so it can be unit-tested; the caller owns the clock and the sound.
public struct TXSupervisor: Equatable, Sendable {
    public static let warningLead: Double = 10
    public static let releaseBlocker = "Corte por TOT: suelte el PTT antes de volver a transmitir."

    public private(set) var startedAt: Date?
    public private(set) var mustRelease = false
    private var warned = false

    public init() {}

    public mutating func txBegan(at t: Date) { startedAt = t; warned = false }

    public mutating func pollWarning(maxSeconds: Int, now: Date) -> Bool {
        guard let s = startedAt, !warned else { return false }
        guard TOTClock(maxSeconds: maxSeconds, startedAt: s).remaining(at: now) <= Self.warningLead else { return false }
        warned = true
        return true
    }

    public mutating func txEnded(byTOT: Bool, pttStillHeld: Bool) {
        startedAt = nil
        warned = false
        if byTOT && pttStillHeld { mustRelease = true }
    }

    public mutating func pttReleased() { mustRelease = false }

    public var blocker: String? { mustRelease ? Self.releaseBlocker : nil }

    /// Session end reasons for a TOT cut-off start with "TOT" (DMRSession, YSFSession, NXDNSession).
    public static func isTOTReason(_ reason: String) -> Bool { reason.hasPrefix("TOT") }
}
