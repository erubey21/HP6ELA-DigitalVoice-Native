// SPDX-License-Identifier: GPL-3.0-or-later
// Gateway Activity (0.3.0): comunicaciones (voz recibida y transmisiones propias) separadas de los eventos técnicos
// (enlace, desenlace, señalización, errores, autenticación), y agrupación de eventos técnicos repetidos.
import Foundation

public extension ActivityEvent.Kind {
    /// Voz recibida o transmisión propia.
    var isCommunication: Bool { self == .voice || self == .ownTX }
    static var communications: Set<ActivityEvent.Kind> { [.voice, .ownTX] }
    static var technical: Set<ActivityEvent.Kind> { Set(allCases).subtracting(communications) }
}

/// Vista de Gateway Activity.
public enum ActivitySection: String, CaseIterable, Sendable, Identifiable {
    case communications = "Comunicaciones", technical = "Eventos técnicos", all = "Todo"
    public var id: String { rawValue }
    public var kinds: Set<ActivityEvent.Kind>? {
        switch self {
        case .communications: return ActivityEvent.Kind.communications
        case .technical: return ActivityEvent.Kind.technical
        case .all: return nil
        }
    }
}

/// Agrupa eventos técnicos idénticos (misma clase, estado y destino) dentro de una ventana: en lugar de una fila por
/// repetición, la primera fila se actualiza con «×N · último hh:mm:ss». Las comunicaciones nunca se agrupan.
public struct ActivityCoalescer: Sendable {
    public enum Decision: Equatable, Sendable {
        case insert
        case update(id: Int64, status: String, count: Int)
    }
    struct Entry: Sendable { var id: Int64; var first: Date; var last: Date; var count: Int; var status: String }

    public let window: TimeInterval
    private var entries: [String: Entry] = [:]

    public init(window: TimeInterval = 600) { self.window = window }

    private static func key(_ kind: ActivityEvent.Kind, _ status: String, _ destination: String) -> String {
        "\(kind.rawValue)\u{1F}\(status)\u{1F}\(destination)"
    }

    public mutating func decide(kind: ActivityEvent.Kind, status: String, destination: String, at now: Date) -> Decision {
        guard !kind.isCommunication else { return .insert }
        let k = Self.key(kind, status, destination)
        guard var e = entries[k], now.timeIntervalSince(e.last) <= window, e.id != 0 else { return .insert }
        e.count += 1
        e.last = now
        entries[k] = e
        let t = now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
        return .update(id: e.id, status: "\(e.status) (×\(e.count) · último \(t))", count: e.count)
    }

    /// Registra la fila recién insertada para poder agruparle las repeticiones.
    public mutating func inserted(id: Int64, kind: ActivityEvent.Kind, status: String, destination: String, at now: Date) {
        guard !kind.isCommunication, id != 0 else { return }
        entries = entries.filter { now.timeIntervalSince($0.value.last) <= window }
        entries[Self.key(kind, status, destination)] = Entry(id: id, first: now, last: now, count: 1, status: status)
    }

    public mutating func reset() { entries.removeAll() }
}

/// Detector de enlace inestable: N caídas dentro de una ventana.
public struct LinkFlapDetector: Sendable {
    public let threshold: Int
    public let window: TimeInterval
    private var drops: [Date] = []
    public init(threshold: Int = 3, window: TimeInterval = 300) { self.threshold = threshold; self.window = window }

    /// Anota una caída; devuelve el número de caídas en la ventana si alcanza el umbral (solo al alcanzarlo, una vez).
    public mutating func noteDrop(at now: Date) -> Int? {
        drops = drops.filter { now.timeIntervalSince($0) <= window }
        drops.append(now)
        return drops.count == threshold ? drops.count : nil
    }
    public var recentDrops: Int { drops.count }
    public mutating func reset() { drops.removeAll() }
}
