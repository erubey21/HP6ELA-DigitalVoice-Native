// SPDX-License-Identifier: GPL-3.0-or-later
// Motor común de vocoders MBE para Swift (fase C): envoltorio de dv_vocoder (C) sobre mbelib-neo 2.6.15.
// Un codificador o decodificador por flujo; ninguno comparte estado. No es seguro entre hilos: cada instancia
// pertenece a la cola del flujo que la usa. Las capas de protocolo (DMR, YSF, NXDN, P25, D-STAR) se construyen encima
// en las fases D–G; aquí solo hay PCM ↔ parámetros ↔ tramas FEC (vectores de código).
import CDVCodec
import Darwin
import Foundation

public enum VocoderKind: String, CaseIterable, Sendable, Identifiable {
    case dstar2400, ambe2450, imbe4400
    public var id: String { rawValue }

    var c: dvv_kind {
        switch self {
        case .dstar2400: return DVV_DSTAR_2400
        case .ambe2450: return DVV_AMBE2450
        case .imbe4400: return DVV_IMBE4400
        }
    }
    public var name: String { String(cString: dvv_kind_name(c)) }
    /// Protocolos que usarán este vocoder (ninguno transmite todavía: TX bloqueada hasta validar cada protocolo).
    public var usedBy: String {
        switch self {
        case .dstar2400: return "D-STAR (sin oráculo independiente del vocoder: no se declara interoperable)"
        case .ambe2450: return "DMR, YSF DN, NXDN"
        case .imbe4400: return "P25 fase 1, YSF VW"
        }
    }
    public var parameterBytes: Int { Int(dvv_param_bytes(c)) }
    public var fecBytes: Int { Int(dvv_fec_bytes(c)) }
    public static let samplesPerFrame = Int(DVV_SAMPLES)
}

/// Contadores de un flujo. Los tiempos son de proceso del vocoder, no de red.
public struct VocoderStats: Sendable, Equatable {
    public var frames: UInt64 = 0
    public var averageMilliseconds: Double = 0
    public var maxMilliseconds: Double = 0
    public var fecErrors: UInt64 = 0
    public var repeats: UInt64 = 0
    public var mutes: UInt64 = 0
    public var erasures: UInt64 = 0
    public var concealed: UInt64 = 0
    public var limitedFrames: UInt64 = 0
    public var limitedSamples: UInt64 = 0
    public var inputClipped: UInt64 = 0
    public var toneFrames: UInt64 = 0
    public init() {}

    init(_ p: UnsafePointer<dvv_stats>?) {
        guard let s = p?.pointee else { return }
        frames = s.frames
        averageMilliseconds = s.frames > 0 ? Double(s.total_ns) / Double(s.frames) / 1e6 : 0
        maxMilliseconds = Double(s.max_ns) / 1e6
        fecErrors = s.fec_errors; repeats = s.repeats; mutes = s.mutes; erasures = s.erasures
        concealed = s.concealed; limitedFrames = s.limited_frames; limitedSamples = s.limited_samples
        inputClipped = s.input_clipped; toneFrames = s.tone_frames
    }
}

public struct VocoderFrameInfo: Sendable, Equatable {
    public var errors: Int
    public var repeated: Bool
    public var muted: Bool
    public var limited: Bool
    public var concealed: Bool
    init(_ i: dvv_frame_info) {
        errors = Int(i.errors); repeated = i.repeated != 0; muted = i.muted != 0; limited = i.limited != 0; concealed = i.concealed != 0
    }
}

public final class VocoderEncoder {
    public let kind: VocoderKind
    private let ptr: OpaquePointer

    public init?(kind: VocoderKind) {
        guard let p = dvv_encoder_create(kind.c) else { return nil }
        self.kind = kind; ptr = p
    }
    deinit { dvv_encoder_free(ptr) }

    /// Nueva transmisión: el estado del análisis vuelve al inicio.
    public func reset() { dvv_encoder_reset(ptr) }

    /// 160 muestras (20 ms a 8 kHz) → parámetros y trama FEC. nil si el tamaño no es correcto o el motor falla.
    public func encode(_ pcm: [Int16]) -> (parameters: [UInt8], fec: [UInt8])? {
        guard pcm.count == VocoderKind.samplesPerFrame else { return nil }
        var params = [UInt8](repeating: 0, count: kind.parameterBytes)
        var fec = [UInt8](repeating: 0, count: kind.fecBytes)
        let rc = pcm.withUnsafeBufferPointer { p in
            params.withUnsafeMutableBufferPointer { pp in
                fec.withUnsafeMutableBufferPointer { fp in dvv_encode(ptr, p.baseAddress, pp.baseAddress, fp.baseAddress) }
            }
        }
        return rc == 0 ? (params, fec) : nil
    }

    public var stats: VocoderStats { VocoderStats(dvv_encoder_stats(ptr)) }
}

public final class VocoderDecoder {
    public let kind: VocoderKind
    private let ptr: OpaquePointer

    public init?(kind: VocoderKind) {
        guard let p = dvv_decoder_create(kind.c) else { return nil }
        self.kind = kind; ptr = p
    }
    deinit { dvv_decoder_free(ptr) }

    /// Nuevo flujo (otro hablante o nueva transmisión).
    public func reset() { dvv_decoder_reset(ptr) }

    /// Trama FEC recibida → 160 muestras limitadas a −1 dBFS. La FEC corrige lo que puede; las tramas irrecuperables
    /// se repiten o silencian (mbelib-neo) y quedan contadas.
    public func decode(fec: [UInt8]) -> (pcm: [Int16], info: VocoderFrameInfo)? {
        guard fec.count == kind.fecBytes else { return nil }
        return run { out, info in fec.withUnsafeBufferPointer { dvv_decode_fec(ptr, $0.baseAddress, out, info) } }
    }

    /// Parámetros sin FEC (tramas ya corregidas por la capa de protocolo).
    public func decode(parameters: [UInt8]) -> (pcm: [Int16], info: VocoderFrameInfo)? {
        guard parameters.count == kind.parameterBytes else { return nil }
        return run { out, info in parameters.withUnsafeBufferPointer { dvv_decode_params(ptr, $0.baseAddress, out, info) } }
    }

    /// Trama perdida en la red: repite la anterior y, superado el máximo de repeticiones, ruido de confort.
    public func conceal() -> (pcm: [Int16], info: VocoderFrameInfo)? {
        run { out, info in dvv_conceal(ptr, out, info) }
    }

    public var stats: VocoderStats { VocoderStats(dvv_decoder_stats(ptr)) }

    private func run(_ body: (UnsafeMutablePointer<Int16>, UnsafeMutablePointer<dvv_frame_info>) -> Int32) -> (pcm: [Int16], info: VocoderFrameInfo)? {
        var pcm = [Int16](repeating: 0, count: VocoderKind.samplesPerFrame)
        var info = dvv_frame_info()
        let rc = pcm.withUnsafeMutableBufferPointer { p in body(p.baseAddress!, &info) }
        return rc == 0 ? (pcm, VocoderFrameInfo(info)) : nil
    }
}

public struct VocoderBenchmark: Sendable, Identifiable {
    public var id: VocoderKind { kind }
    public let kind: VocoderKind
    public let frames: Int
    public let encodeAverageMs: Double
    public let decodeAverageMs: Double
    public let encodeMaxMs: Double
    public let decodeMaxMs: Double
    /// Fracción del tiempo real (20 ms por trama) que consume codificar + decodificar un flujo.
    public var realTimeLoad: Double { (encodeAverageMs + decodeAverageMs) / 20.0 }
    /// Flujos simultáneos (codificación + decodificación) que cabrían en un núcleo, con un margen del 50 %.
    public var streamsPerCore: Int { realTimeLoad > 0 ? Int(0.5 / realTimeLoad) : 0 }
}

public enum VocoderEngine {
    public static var libraryVersion: String { String(cString: dvv_library_version()) }
    /// Techo de salida del limitador (int16, −1 dBFS).
    public static var outputCeiling: Int16 { dvv_output_ceiling() }

    /// Codifica y decodifica `frames` tramas de una señal sintética determinista. Bloquea: llamar fuera del hilo principal.
    public static func benchmark(_ kind: VocoderKind, frames: Int = 500) -> VocoderBenchmark? {
        var ea = 0.0, da = 0.0, em = 0.0, dm = 0.0
        guard dvv_benchmark(kind.c, Int32(frames), &ea, &da, &em, &dm) == 0 else { return nil }
        return VocoderBenchmark(kind: kind, frames: frames, encodeAverageMs: ea / 1e6, decodeAverageMs: da / 1e6,
                                encodeMaxMs: em / 1e6, decodeMaxMs: dm / 1e6)
    }
}

/// Métricas del propio proceso (sin privilegios): CPU acumulada y memoria residente.
public enum ProcessMetrics {
    public struct Snapshot: Sendable { public let cpuSeconds: Double; public let residentMB: Double; public let uptime: TimeInterval }

    public static func snapshot() -> Snapshot {
        var ru = rusage()
        getrusage(RUSAGE_SELF, &ru)
        let cpu = Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1e6 + Double(ru.ru_stime.tv_sec) + Double(ru.ru_stime.tv_usec) / 1e6
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        let rss = kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
        return Snapshot(cpuSeconds: cpu, residentMB: rss, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Uso medio de CPU entre dos instantáneas, en % de un núcleo.
    public static func cpuPercent(from a: Snapshot, to b: Snapshot) -> Double {
        let dt = b.uptime - a.uptime
        return dt > 0 ? 100 * (b.cpuSeconds - a.cpuSeconds) / dt : 0
    }
}
