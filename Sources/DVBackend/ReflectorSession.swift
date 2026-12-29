// SPDX-License-Identifier: GPL-3.0-or-later
// Tipos comunes de los modos de reflector «con sondeo» (fase E: YSF DN y NXDN; fase F: YSF VW y P25). Sin red, audio ni AppKit:
// los usan DVYSF, DVNXDN y la app, y son reutilizables en iOS.
import Foundation

public enum ReflectorLinkState: Equatable, Sendable {
    case idle
    case linking
    case linked(reflector: String)
    case retrying(afterMilliseconds: UInt32, reason: String)

    public var isLinked: Bool { if case .linked = self { return true }; return false }
}

/// Una llamada recibida. YSF identifica por indicativo; NXDN por ID numérico (el indicativo lo resuelve la app con
/// la base de datos local, sin inventarlo).
public struct ReflectorCall: Equatable, Sendable {
    public var source: String
    public var sourceID: UInt32?
    public var destination: String
    public var detail: String
    public var dgid: Int?
    public var start: Date
    public var frames: UInt32 = 0, concealed: UInt32 = 0, lost: UInt32 = 0, duplicates: UInt32 = 0
    public var errors: UInt32 = 0          // FICH/LICH/SACCH/FACCH no válidos
    public var corrected: UInt32 = 0       // YSF: tripletes VCH corregidos por mayoría
    public var unsupported: UInt32 = 0     // YSF: data FR frames (not voice); VW is decoded since phase F
    public var terminated = false
    /// true si el silenciador local de DG-ID de RX descartó el audio de esta llamada.
    public var filtered = false
    /// D-STAR (phase I): late packets dropped, corrected FEC errors (48 protected bits per frame), unrepairable frames
    /// and the radio header fields. nil / 0 for the other modes.
    public var outOfOrder: UInt32 = 0
    public var fecErrors: UInt32 = 0
    public var badFrames: UInt32 = 0
    public var dstar: DStarCallFields?
    public init(source: String, sourceID: UInt32? = nil, destination: String, detail: String = "", dgid: Int? = nil, start: Date = Date()) {
        self.source = source; self.sourceID = sourceID; self.destination = destination; self.detail = detail; self.dgid = dgid; self.start = start
    }
    public var duration: TimeInterval { Double(frames + concealed) * 0.02 }
}

/// Contadores de una transmisión (como DMRTXStats): de dónde se pierde el audio si no llega.
public struct ReflectorTXStats: Equatable, Sendable {
    public var destination = ""
    public var micFrames: UInt64 = 0
    public var encodedFrames: UInt64 = 0
    public var rejectedFrames: UInt64 = 0
    public var packetsSent: UInt64 = 0
    public var sendErrors: UInt64 = 0
    public var lastSendError: String?
    public var headerSent = false
    public var terminatorSent = false
    public var started: Date?
    public var ended: Date?
    public init() {}

    public var seconds: Double { guard let s = started else { return 0 }; return (ended ?? Date()).timeIntervalSince(s) }
    public var summary: String {
        "micrófono \(micFrames) tramas · codificadas \(encodedFrames) · paquetes enviados \(packetsSent)"
            + (sendErrors > 0 ? " · errores de envío \(sendErrors)" : "")
    }
    /// Problemas detectables localmente (no dependen de la red remota).
    public var localProblems: [String] {
        var p: [String] = []
        if !headerSent { p.append("no se envió la cabecera") }
        if seconds > 1, micFrames == 0 { p.append("el micrófono no entregó audio") }
        if rejectedFrames > 0 { p.append("\(rejectedFrames) tramas de micrófono con tamaño incorrecto") }
        if micFrames > 0, packetsSent == 0 { p.append("no se envió ningún paquete de voz") }
        if sendErrors > 0 { p.append("errores de envío: \(lastSendError ?? "?")") }
        if ended != nil, !terminatorSent { p.append("no se envió el terminador") }
        return p
    }
}

public enum ReflectorEvent: Sendable {
    case link(ReflectorLinkState)
    case rtt(UInt32)
    case rxStart(ReflectorCall)
    case rxEnd(ReflectorCall)
    case txStarted(destination: String)
    case txProgress(ReflectorTXStats)
    case txEnded(packets: UInt32, reason: String)
    case failure(String)
}

public struct ReflectorDiagnostics: Equatable, Sendable {
    public var state: String
    public var polls: UInt64 = 0, replies: UInt64 = 0, dataIn: UInt64 = 0, dataOut: UInt64 = 0
    public var otherIn: UInt64 = 0, links: UInt64 = 0, losses: UInt64 = 0
    public var rttMilliseconds: UInt32 = 0
    public init(state: String) { self.state = state }
}

/// Sesión de voz con un reflector (YSF, NXDN). Implementaciones en DVYSF y DVNXDN.
public protocol ReflectorVoiceSession: AnyObject, Sendable {
    var events: AsyncStream<ReflectorEvent> { get }
    var audioSink: (@Sendable ([Int16]) -> Void)? { get set }
    /// TOT en segundos (se aplica en la cola de la sesión).
    var timeoutSeconds: TimeInterval { get set }
    /// false = solo recepción: beginTX() se rechaza en el núcleo.
    var txAllowedByPolicy: Bool { get set }
    var destinationText: String { get }
    func connect() throws
    func disconnect()
    func networkRestored()
    func beginTX() throws
    func submitPCM(_ frame: [Int16])
    func endTX(reason: String)
    var isTransmitting: Bool { get }
    func diagnostics() -> ReflectorDiagnostics
}

/// D-STAR radio header fields of a call, as received (8-character fields trimmed; suffix up to 4).
public struct DStarCallFields: Equatable, Sendable {
    public var mycall: String, suffix: String, urcall: String, rpt1: String, rpt2: String
    public var text: String                 // slow data (or DCS) text message, "" if none
    public var gps: String                  // slow data GPS/DPRS text as received, "" if none
    public var lateEntry: Bool
    public var headerFromSlowData: Bool
    public var crcOK: Bool
    public var hasHeader: Bool
    public init(mycall: String = "", suffix: String = "", urcall: String = "", rpt1: String = "", rpt2: String = "", text: String = "",
                gps: String = "", lateEntry: Bool = false, headerFromSlowData: Bool = false, crcOK: Bool = true, hasHeader: Bool = false) {
        self.mycall = mycall; self.suffix = suffix; self.urcall = urcall; self.rpt1 = rpt1; self.rpt2 = rpt2; self.text = text
        self.gps = gps; self.lateEntry = lateEntry; self.headerFromSlowData = headerFromSlowData; self.crcOK = crcOK; self.hasHeader = hasHeader
    }
}

/// Texto de un campo C de longitud fija (tupla de CChar) sin depender de su tamaño.
public func dvCString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw -> String in
        let bytes = raw.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}
