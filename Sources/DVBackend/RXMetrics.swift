// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): estadística de recepción común a todos los modos, adaptada a lo que cada protocolo permite medir.
//
// Principios:
//  - Una métrica que el protocolo o el equipo no aporta es nil y se muestra «—» (N/D). Nunca se deriva RSSI ni BER de
//    estadísticas de red.
//  - Pérdida de paquetes IP, BER, RSSI y nivel de audio son magnitudes distintas y se guardan por separado.
//  - Jitter: estimador de RFC 3550 (§6.4.1, J += (|D| − J)/16) sobre la llegada de los paquetes de voz frente al
//    tiempo de audio que entrega cada paquete (incluidas las tramas ocultadas por pérdidas, que ocupan su hueco).
//    Solo es válido donde el audio se entrega al llegar el paquete (DMR, YSF, FCS, NXDN, P25, AllStarLink); en M17 un
//    búfer de reproducción reordena los paquetes antes de decodificar, así que allí es N/D.
//  - BER: solo donde el motor cuenta los bits corregidos por la FEC de la voz (DMR: Golay C0 + C1 de cada trama
//    AMBE+2, 47 bits protegidos por trama, el mismo cálculo que MMDVMHost aplica a la voz de red, 141 bits por ráfaga).
//    Es una estimación: los errores no corregibles no se cuentan.
//  - RSSI: solo el valor que el equipo de origen escribe en el paquete (DMRD bytes 53–54 de MMDVM); 0 = no informado.
//    Es la señal que recibió la estación remota, no una medida de este Mac.
import Foundation

/// Origen de una comunicación.
public enum TrafficOrigin: String, Codable, CaseIterable, Sendable {
    /// Recibida por internet (reflector, master o nodo). Si la estación remota la recibió por RF no es verificable,
    /// salvo indicios explícitos del protocolo (p. ej. un RSSI informado), que se muestran aparte.
    case network = "NET"
    /// Transmitida por esta aplicación (micrófono del Mac).
    case local = "LOCAL"
    /// Recibida por radio en un módem MMDVM conectado a este Mac (reservado: no hay controlador de módem todavía).
    case rf = "RF"
    case unknown = "N/D"

    public var title: String {
        switch self {
        case .network: return "Red"
        case .local: return "Local (esta app)"
        case .rf: return "RF (módem)"
        case .unknown: return "Desconocido"
        }
    }
}

/// Métricas que cada protocolo puede aportar realmente (no un mínimo común).
public struct RXCapabilities: Equatable, Sendable {
    public var framesPerPacket: Int          // tramas de voz de 20 ms por paquete de red
    public var loss: Bool                    // secuencia o recuento de paquetes perdidos
    public var duplicates: Bool
    public var outOfSequence: Bool           // tardíos/desordenados contados aparte de los duplicados
    public var concealment: Bool             // tramas ocultadas (PLC)
    public var jitter: Bool
    public var rtt: Bool                     // ida y vuelta (PING/PONG o sondeo): la latencia en un sentido no es medible
    public var ber: Bool
    public var reportedRSSI: Bool

    /// Por nombre de protocolo tal como aparece en el historial ("M17", "DMR", "YSF", "FCS", "NXDN", "P25", "ASL").
    public static func of(_ proto: String) -> RXCapabilities {
        switch proto.uppercased() {
        case "DMR":
            return RXCapabilities(framesPerPacket: 3, loss: true, duplicates: true, outOfSequence: true, concealment: true,
                                  jitter: true, rtt: true, ber: true, reportedRSSI: true)
        case "YSF", "FCS":
            return RXCapabilities(framesPerPacket: 5, loss: true, duplicates: true, outOfSequence: false, concealment: true,
                                  jitter: true, rtt: true, ber: false, reportedRSSI: false)
        case "NXDN":
            return RXCapabilities(framesPerPacket: 4, loss: true, duplicates: true, outOfSequence: false, concealment: true,
                                  jitter: true, rtt: true, ber: false, reportedRSSI: false)
        case "P25":
            return RXCapabilities(framesPerPacket: 1, loss: true, duplicates: true, outOfSequence: false, concealment: true,
                                  jitter: true, rtt: true, ber: false, reportedRSSI: false)
        case "D-STAR", "DSTAR":
            // Phase I: sequence 0..20 per frame (loss, duplicates, late packets), BER estimated from the AMBE FEC over the
            // 48 protected bits (MMDVMHost basis). No per-call RTT (keepalives are not request/response; the link
            // acceptance time is shown in the diagnostics) and no RSSI on the network.
            return RXCapabilities(framesPerPacket: 1, loss: true, duplicates: true, outOfSequence: true, concealment: true,
                                  jitter: true, rtt: false, ber: true, reportedRSSI: false)
        case "ASL", "ALLSTAR", "ALLSTARLINK":
            return RXCapabilities(framesPerPacket: 1, loss: false, duplicates: false, outOfSequence: false, concealment: false,
                                  jitter: true, rtt: true, ber: false, reportedRSSI: false)
        case "M17":
            // M17 counts stream frames (packets) for both received and lost, so one "frame" per packet.
            return RXCapabilities(framesPerPacket: 1, loss: true, duplicates: true, outOfSequence: false, concealment: false,
                                  jitter: false, rtt: false, ber: false, reportedRSSI: false)
        default:
            return RXCapabilities(framesPerPacket: 1, loss: false, duplicates: false, outOfSequence: false, concealment: false,
                                  jitter: false, rtt: false, ber: false, reportedRSSI: false)
        }
    }
}

/// Acumulador por comunicación: llegada de paquetes de voz (jitter, mayor hueco) y nivel del audio recibido.
public struct RXStreamStats: Equatable, Sendable {
    public private(set) var audioPackets: UInt64 = 0
    public private(set) var mediaSamples: UInt64 = 0
    /// Jitter de llegada (RFC 3550), en ms.
    public private(set) var jitterMs: Double = 0
    /// Mayor desviación instantánea |D| observada, en ms.
    public private(set) var maxDeviationMs: Double = 0
    /// Mayor intervalo entre dos paquetes de voz consecutivos, en ms.
    public private(set) var maxGapMs: Double = 0
    private var lastArrivalNs: UInt64?
    private var sumSquares: Double = 0
    private var levelSamples: UInt64 = 0
    private var peak: Int32 = 0
    public let sampleRate: Double

    public init(sampleRate: Double = 8000) { self.sampleRate = sampleRate }

    /// Un paquete que entregó `samples` muestras de audio (reales u ocultadas) al llegar en `arrivalNanoseconds`
    /// (reloj monótono). `pcm` (opcional) alimenta el nivel en dBFS.
    public mutating func notePacket(samples: Int, arrivalNanoseconds: UInt64, pcm: UnsafeBufferPointer<Int16>? = nil) {
        guard samples > 0 else { return }
        if let last = lastArrivalNs, arrivalNanoseconds >= last {
            let arrivalMs = Double(arrivalNanoseconds - last) / 1e6
            let mediaMs = Double(samples) / sampleRate * 1000
            let d = abs(arrivalMs - mediaMs)
            jitterMs += (d - jitterMs) / 16
            if d > maxDeviationMs { maxDeviationMs = d }
            if arrivalMs > maxGapMs { maxGapMs = arrivalMs }
        }
        lastArrivalNs = arrivalNanoseconds
        audioPackets += 1
        mediaSamples += UInt64(samples)
        if let pcm {
            for v in pcm {
                let x = Int32(v)
                sumSquares += Double(x * x)
                let a = x < 0 ? -x : x
                if a > peak { peak = a }
            }
            levelSamples += UInt64(pcm.count)
        }
    }

    public mutating func notePacket(samples: Int, arrivalNanoseconds: UInt64, pcm: [Int16]) {
        pcm.withUnsafeBufferPointer { notePacket(samples: samples, arrivalNanoseconds: arrivalNanoseconds, pcm: $0) }
    }

    /// Jitter válido a partir de dos paquetes de voz.
    public var jitter: Double? { audioPackets >= 2 ? jitterMs : nil }
    /// Nivel RMS de todo el audio recibido en la comunicación (dBFS); nil sin audio o en silencio digital.
    public var levelDBFS: Double? {
        guard levelSamples > 0, sumSquares > 0 else { return nil }
        let rms = (sumSquares / Double(levelSamples)).squareRoot() / 32768
        return 20 * log10(rms)
    }
    public var peakDBFS: Double? { peak > 0 ? 20 * log10(Double(peak) / 32768) : nil }
    public var mediaSeconds: Double { Double(mediaSamples) / sampleRate }
}

/// Fotografía de las métricas de una comunicación, con nil donde no hay dato válido.
public struct RXMetrics: Equatable, Sendable {
    public var proto: String
    public var frames: UInt64?               // tramas de voz de 20 ms decodificadas
    public var lostPackets: UInt64?
    public var duplicates: UInt64?
    public var outOfSequence: UInt64?
    public var concealed: UInt64?
    public var jitterMs: Double?
    public var rttMs: Double?
    public var levelDBFS: Double?
    public var peakDBFS: Double?
    public var duration: TimeInterval?
    public var ber: Double?                  // fracción 0…1
    public var rssiDBm: Int?                 // negativo (p. ej. −75)

    public init(proto: String) { self.proto = proto }

    public var capabilities: RXCapabilities { .of(proto) }

    /// Pérdida de paquetes de red (no de RF): perdidos / (perdidos + recibidos), con los recibidos estimados a partir de
    /// las tramas decodificadas y las tramas que lleva cada paquete del protocolo.
    public var lossPercent: Double? {
        guard capabilities.loss, let l = lostPackets, let f = frames else { return nil }
        let received = Double(f) / Double(max(1, capabilities.framesPerPacket))
        let total = received + Double(l)
        return total > 0 ? 100 * Double(l) / total : nil
    }

    /// BER estimada a partir de los errores corregidos por la FEC de la voz (solo protocolos con `ber`).
    public static func berFromFEC(errors: UInt64, frames: UInt64, protectedBitsPerFrame: Int) -> Double? {
        guard frames > 0, protectedBitsPerFrame > 0 else { return nil }
        return Double(errors) / (Double(frames) * Double(protectedBitsPerFrame))
    }

    /// RSSI escrito por el equipo de origen (MMDVM: magnitud en dBm, 0 = no informado). Valores fuera de 1…150: nil.
    public static func reportedRSSI(byte: Int) -> Int? { (1...150).contains(byte) ? -byte : nil }

    // MARK: textos («—» = no disponible)

    public static let unavailable = "—"
    public static func text(percent v: Double?) -> String { v.map { String(format: "%.1f %%", $0) } ?? unavailable }
    public static func text(ms v: Double?) -> String { v.map { String(format: "%.1f ms", $0) } ?? unavailable }
    public static func text(dbfs v: Double?) -> String { v.map { String(format: "%.1f dBFS", $0) } ?? unavailable }
    public static func text(ber v: Double?) -> String { v.map { String(format: "%.2f %%", $0 * 100) } ?? unavailable }
    public static func text(rssi v: Int?) -> String { v.map { "\($0) dBm" } ?? unavailable }
    public static func text(count v: UInt64?) -> String { v.map { String($0) } ?? unavailable }
}

/// Grabadora de estadística segura entre hilos, para modos que entregan audio por un `audioSink` sin estado propio
/// de llamada (reflectores, AllStarLink). Un hueco de audio mayor que `segmentGap` abre una comunicación nueva, de
/// modo que una comunicación nunca hereda paquetes de la anterior aunque los eventos lleguen desfasados.
public final class RXStatsRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var current = RXStreamStats()
    private var lastNs: UInt64 = 0
    private let segmentGapNs: UInt64

    public init(segmentGap: TimeInterval = 1.5) { segmentGapNs = UInt64(segmentGap * 1e9) }

    public func note(_ pcm: [Int16], at ns: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        lock.withLock {
            if lastNs != 0, ns > lastNs, ns - lastNs > segmentGapNs { current = RXStreamStats() }
            lastNs = ns
            current.notePacket(samples: pcm.count, arrivalNanoseconds: ns, pcm: pcm)
        }
    }

    public func snapshot() -> RXStreamStats { lock.withLock { current } }

    /// Devuelve la comunicación en curso y empieza una nueva.
    public func take() -> RXStreamStats {
        lock.withLock { let c = current; current = RXStreamStats(); lastNs = 0; return c }
    }
}
