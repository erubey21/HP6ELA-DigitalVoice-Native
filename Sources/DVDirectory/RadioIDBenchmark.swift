// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): medición reproducible del antes y el después de la base de identificaciones, con datos sintéticos
// de la forma de RadioID user.csv (no se descarga nada ni se usan datos personales reales). La usan la prueba de
// arranque (compilación Release, en el Mac del operador) y XCTest. Los números son de la máquina donde se ejecuta.
import Darwin
import Foundation

public enum RadioIDBenchmark {
    static let first = ["Test", "José", "María", "Ana Lucía", "John", "Zoë", "Björn", "Chen", "Pedro", "Ñusta"]
    static let last = ["Operator", "Pérez", "Smith", "O'Brien", "Müller", "Nakamura", "González Ruiz", "", "Silva", "Kowalski"]
    static let city = ["Springfield", "Panamá", "David", "Chitré", "Boston", "São Paulo", "Zürich", "Tokyo"]
    static let country = ["Panama", "United States", "Brazil", "Switzerland", "Japan", "Germany"]
    static let prefix = ["HP", "HO", "HP6", "K", "W", "PY", "HB9", "JA", "DL", "EA"]

    /// CSV sintético determinista (generador congruencial): mismo contenido en cada ejecución.
    public static func syntheticCSV(rows: Int, seed: UInt64 = 0x48503645) -> Data {
        var x = seed
        func next() -> Int { x = x &* 6364136223846793005 &+ 1442695040888963407; return Int((x >> 33) & 0x7FFF_FFFF) }
        var s = "RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY\r\n"
        s.reserveCapacity(rows * 64)
        var id: UInt32 = 1_000_000
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for i in 0..<rows {
            id += UInt32(1 + next() % 20)
            let call = prefix[next() % prefix.count] + String(next() % 10) + String(letters[next() % 26]) + String(letters[next() % 26])
            let f = first[next() % first.count], l = last[next() % last.count]
            let c = city[next() % city.count], k = country[next() % country.count]
            let quoted = i % 7 == 0
            s += "\(id),\(call),\(quoted ? "\"\(f)\"" : f),\(l),\(quoted ? "\"\(c), PA\"" : c),,\(k)\r\n"
        }
        return Data(s.utf8)
    }

    /// Huella de memoria del proceso (phys_footprint, la que muestra el Monitor de Actividad), en bytes.
    public static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : nil
    }

    public struct Result: Sendable {
        public var rows: Int
        public var legacyBuildMs: Double, indexBuildMs: Double
        public var legacyLookupNs: Double, indexLookupNs: Double      // por consulta, por ID
        public var callsignLookupNs: Double                           // por consulta exacta de indicativo (solo índice)
        public var legacyFootprintMB: Double?, indexFootprintMB: Double?
        public var indexBytes: Int
        public var identical: Bool

        public var line: String {
            func mb(_ v: Double?) -> String { v.map { String(format: "%.1f MB", $0) } ?? "N/D" }
            return String(format: "filas %d · carga: antes %.0f ms, ahora %.0f ms · consulta por ID: antes %.0f ns, ahora %.0f ns · por indicativo %.0f ns · memoria: antes %@, ahora %@ (índice %.1f MB) · resultados idénticos: %@",
                          rows, legacyBuildMs, indexBuildMs, legacyLookupNs, indexLookupNs, callsignLookupNs,
                          mb(legacyFootprintMB), mb(indexFootprintMB), Double(indexBytes) / 1_048_576, identical ? "sí" : "NO")
        }
    }

    private static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    /// Construye las dos estructuras con el mismo CSV y mide carga, consultas y memoria. Ambas siguen vivas mientras se
    /// mide la segunda, para que el asignador no reutilice la memoria de una en la otra. Se mide primero la estructura
    /// anterior: si reutiliza memoria liberada al generar el CSV, su cifra sale menor (sesgo a favor del «antes»).
    public static func run(rows: Int) -> Result {
        let data = syntheticCSV(rows: rows)
        _ = malloc_zone_pressure_relief(nil, 0)          // devuelve al sistema lo liberado al generar el CSV
        let m0 = footprint()
        var t = now()
        let legacy = RadioIDParser.parse(data).records
        let legacyMs = Double(now() - t) / 1e6
        let m1 = footprint()
        t = now()
        let index = DigitalIDIndex.build(data)
        let indexMs = Double(now() - t) / 1e6
        let m2 = footprint()

        var ids = Array(legacy.keys)
        ids.sort()
        let probe = stride(from: 0, to: ids.count, by: max(1, ids.count / 50_000)).map { ids[$0] }
        var same = index.count == legacy.count
        var hits = 0
        t = now()
        for id in probe where legacy[id] != nil { hits += 1 }
        let legacyNs = Double(now() - t) / Double(max(1, probe.count))
        t = now()
        for id in probe where index.contains(id) { hits += 1 }
        let indexNs = Double(now() - t) / Double(max(1, probe.count))
        let calls = probe.prefix(5_000).compactMap { legacy[$0]?.callsign }
        t = now()
        for c in calls where index.records(callsign: c).isEmpty { same = false }
        let callNs = Double(now() - t) / Double(max(1, calls.count))
        for id in probe.prefix(2_000) where index.record(id: id) != legacy[id] { same = false }
        if hits != 2 * probe.count { same = false }

        func mb(_ a: UInt64?, _ b: UInt64?) -> Double? {
            guard let a, let b, b >= a else { return nil }
            return Double(b - a) / 1_048_576
        }
        let r = Result(rows: rows, legacyBuildMs: legacyMs, indexBuildMs: indexMs, legacyLookupNs: legacyNs, indexLookupNs: indexNs,
                       callsignLookupNs: callNs, legacyFootprintMB: mb(m0, m1), indexFootprintMB: mb(m1, m2),
                       indexBytes: index.approximateBytes, identical: same)
        withExtendedLifetime((index, legacy)) {}
        return r
    }
}
