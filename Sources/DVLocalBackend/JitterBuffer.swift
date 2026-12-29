// SPDX-License-Identifier: GPL-3.0-or-later
// Búfer de fluctuación por flujo, ordenado por número de trama (módulo 2^15, como M17).
// Sin reservas en la ruta de salida más allá del arreglo de salida. Propiedad de una sola cola.
import Foundation

public struct JitterBuffer<Payload: Sendable>: Sendable {
    public enum Output: Sendable { case frame(Payload), missing }

    public let modulus: Int
    public private(set) var targetDepth: Int
    public let maxDepth: Int
    private var slots: [Int: Payload] = [:]
    private var nextOut: Int?
    private var primed = false
    public private(set) var duplicates = 0
    public private(set) var late = 0
    public private(set) var overflowDrops = 0

    public init(targetDepth: Int = 3, maxDepth: Int = 25, modulus: Int = 0x8000) {
        precondition(targetDepth >= 1 && maxDepth > targetDepth && modulus > maxDepth * 2)
        self.targetDepth = targetDepth; self.maxDepth = maxDepth; self.modulus = modulus
    }

    public var count: Int { slots.count }

    private func distance(_ from: Int, _ to: Int) -> Int { ((to - from) % modulus + modulus) % modulus }

    /// Inserta una trama. Descarta duplicados y tramas que ya pasaron por la salida.
    public mutating func push(seq: Int, _ p: Payload) {
        let s = ((seq % modulus) + modulus) % modulus
        if let n = nextOut {
            let d = distance(n, s)
            if d >= modulus / 2 { late += 1; return }           // anterior a la salida
            if d >= maxDepth {                                    // salto grande: reinicia en la nueva posición
                overflowDrops += slots.count; slots.removeAll(); nextOut = s; primed = false
            }
        } else {
            nextOut = s
        }
        if slots[s] != nil { duplicates += 1; return }
        slots[s] = p
    }

    /// Una llamada por intervalo de trama (p. ej. 40 ms en M17). Devuelve nil mientras se llena.
    public mutating func pop() -> Output? {
        guard let n = nextOut else { return nil }
        if !primed {
            guard slots.count >= targetDepth else { return nil }
            primed = true
        }
        if slots.isEmpty { primed = false; return nil }            // flujo agotado: volver a llenar
        nextOut = (n + 1) % modulus
        if let p = slots.removeValue(forKey: n) { return .frame(p) }
        return .missing
    }

    /// Vacía todo al terminar el flujo.
    public mutating func flush() -> [Payload] {
        guard var n = nextOut else { return [] }
        var out: [Payload] = []
        var guardCount = 0
        while !slots.isEmpty && guardCount < maxDepth * 2 {
            if let p = slots.removeValue(forKey: n) { out.append(p) }
            n = (n + 1) % modulus; guardCount += 1
        }
        slots.removeAll(); nextOut = nil; primed = false
        return out
    }
}
