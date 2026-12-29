// SPDX-License-Identifier: GPL-3.0-or-later
// Abstracción común de backends (autónomo/remoto). Sin dependencias de red ni de audio.
import Foundation

public enum DVProtocol: String, CaseIterable, Codable, Sendable, Identifiable {
    case m17, dmr, ysfDN, ysfVW, fcs, dstarREF, dstarXRF, dstarDCS, nxdn, p25
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .m17: return "M17"
        case .dmr: return "DMR"
        case .ysfDN: return "YSF DN"
        case .ysfVW: return "YSF VW"
        case .fcs: return "FCS"
        case .dstarREF: return "D-STAR REF"
        case .dstarXRF: return "D-STAR XRF"
        case .dstarDCS: return "D-STAR DCS"
        case .nxdn: return "NXDN"
        case .p25: return "P25"
        }
    }
    /// Familia de red que comparte enlace y destino (una sesión por familia en la red).
    public var family: String {
        switch self {
        case .ysfDN, .ysfVW, .fcs: return "ysf"
        case .dstarREF, .dstarXRF, .dstarDCS: return "dstar"
        default: return rawValue
        }
    }
}

public enum DVBackendKind: String, Codable, Sendable, CaseIterable {
    case autonomous, remote
}

public enum DVLinkState: Equatable, Sendable {
    case idle
    case connecting
    case linked
    case retrying(afterMilliseconds: UInt32, reason: String)
    case refused(reason: String)
    case disconnecting
}

/// Fases de TX. `acceptedByNetwork` solo se usa si el protocolo ofrece una confirmación verificable;
/// M17 sobre IP no la ofrece, de modo que su backend nunca emite esa fase.
public enum DVTXPhase: Equatable, Sendable {
    case idle
    case requested
    case localActive(streamID: UInt16)
    case acceptedByNetwork
    case ended(DVTXEndReason)
}

public enum DVTXEndReason: String, Equatable, Sendable {
    case released, timeout, linkLost, disconnected, refused, suspended
}

public struct DVRXStreamInfo: Equatable, Sendable {
    public var streamID: UInt16
    public var source: String
    public var destination: String
    public var codec: String
    public var encrypted: Bool
    public init(streamID: UInt16, source: String, destination: String, codec: String, encrypted: Bool) {
        self.streamID = streamID; self.source = source; self.destination = destination; self.codec = codec; self.encrypted = encrypted
    }
}

public struct DVRXStreamStats: Equatable, Sendable {
    public var frames: UInt32, lost: UInt32, duplicates: UInt32, late: UInt32
    public var endedByFlag: Bool
    public init(frames: UInt32, lost: UInt32, duplicates: UInt32, late: UInt32, endedByFlag: Bool) {
        self.frames = frames; self.lost = lost; self.duplicates = duplicates; self.late = late; self.endedByFlag = endedByFlag
    }
}

public enum DVBackendEvent: Sendable {
    case link(DVLinkState)
    case rxStart(DVRXStreamInfo)
    /// PCM 8 kHz mono, 16 bits.
    case rxAudio(streamID: UInt16, samples: [Int16])
    case rxEnd(streamID: UInt16, stats: DVRXStreamStats)
    case tx(DVTXPhase)
    case keepalive
    case warning(String)
}

public struct DVTarget: Equatable, Codable, Sendable {
    public var host: String
    public var port: UInt16
    public var reflector: String      // p. ej. "M17-XXX"
    public var module: Character
    public var listenOnly: Bool
    /// Destino de trama distinto del módulo (p. ej. "#PARROT" en mrefd). Se muestra siempre al usuario.
    public var destinationOverride: String?
    public init(host: String, port: UInt16, reflector: String, module: Character, listenOnly: Bool, destinationOverride: String? = nil) {
        self.host = host; self.port = port; self.reflector = reflector; self.module = module; self.listenOnly = listenOnly
        self.destinationOverride = destinationOverride
    }
    enum CodingKeys: String, CodingKey { case host, port, reflector, module, listenOnly, destinationOverride }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host); port = try c.decode(UInt16.self, forKey: .port)
        reflector = try c.decode(String.self, forKey: .reflector)
        let m = try c.decode(String.self, forKey: .module)
        guard m.count == 1, let ch = m.first else { throw DVBackendError.invalidArgument("módulo") }
        module = ch; listenOnly = try c.decode(Bool.self, forKey: .listenOnly)
        destinationOverride = try c.decodeIfPresent(String.self, forKey: .destinationOverride)
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(host, forKey: .host); try c.encode(port, forKey: .port); try c.encode(reflector, forKey: .reflector)
        try c.encode(String(module), forKey: .module); try c.encode(listenOnly, forKey: .listenOnly)
        try c.encodeIfPresent(destinationOverride, forKey: .destinationOverride)
    }
    /// Destino de transmisión mostrado y usado en la trama (reflector + módulo).
    public var transmitDestination: String { destinationOverride ?? "\(reflector) \(module)" }
}

public enum DVBackendError: Error, Equatable, Sendable, LocalizedError {
    case invalidArgument(String)
    case notLinked
    case listenOnly
    case txBusy
    case channelBusy
    case txNotAuthorized(String)
    case unavailable(String)
    public var errorDescription: String? {
        switch self {
        case .invalidArgument(let s): return "Argumento no válido: \(s)"
        case .notLinked: return "No hay enlace activo."
        case .listenOnly: return "Conexión solo de escucha: la transmisión está deshabilitada."
        case .txBusy: return "Ya hay una transmisión en curso."
        case .channelBusy: return "Otro flujo ocupa el módulo."
        case .txNotAuthorized(let s): return "Transmisión no autorizada: \(s)"
        case .unavailable(let s): return "No disponible: \(s)"
        }
    }
}

/// Contrato de un backend de un protocolo. Las implementaciones serializan su estado interno.
public protocol DVBackend: AnyObject, Sendable {
    var kind: DVBackendKind { get }
    var proto: DVProtocol { get }
    var events: AsyncStream<DVBackendEvent> { get }
    func connect(_ target: DVTarget, callsign: String) async throws
    func disconnect() async
    /// Abre una transmisión. No cambia el destino de enlace; falla si no hay enlace o el canal está ocupado.
    func beginTX() async throws
    /// PCM 8 kHz mono 16 bits, de cualquier longitud.
    func sendPCM(_ samples: [Int16]) async
    func endTX() async
    /// Suspensión del Mac, pérdida de autorización o cierre: termina TX y desconecta.
    func suspend() async
}
