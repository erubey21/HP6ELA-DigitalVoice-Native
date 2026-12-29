// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): índice compacto e inmutable de identificaciones digitales (RadioID DMR y NXDN).
//
// Antes (0.5–0.7): `RadioIDParser.parse` convertía el CSV completo en `String`, lo partía en líneas y campos de
// `Character` y guardaba cada registro (cuatro `String`) en un `[UInt32: RadioIDRecord]`. La consulta por ID ya era
// O(1) y en memoria, pero no había búsqueda por indicativo, y la carga y la huella de memoria eran las de ~300 000
// diccionarios de cadenas.
// Ahora: el CSV se recorre una sola vez como bytes UTF-8; los textos de todos los registros van a un único bloque de
// bytes («pool») y cada registro ocupa 4 + 20 bytes de índices. Consulta por ID: búsqueda binaria sobre un vector
// ordenado (≈ 19 comparaciones con 300 000 registros). Consulta por indicativo: segundo vector ordenado por indicativo
// (varios ID por indicativo es lo normal en RadioID). El índice es inmutable (`Sendable`): se construye fuera del hilo
// principal y se sustituye entero bajo un cerrojo, así que las consultas nunca ven un índice a medio construir.
//
// Reglas de validez idénticas a `RadioIDParser.parse` (las pruebas comparan ambos): ID > 0 que cabe en UInt32;
// indicativo recortado, en mayúsculas, 1–12 caracteres ASCII letra/dígito/«/»/«-»; nombre = nombre + apellido
// recortados; nombre, ciudad y país hasta 40 caracteres. Con ID repetido vale el último registro (como el diccionario
// anterior) y se cuenta como duplicado. Diferencia documentada: el recorte a 40 caracteres cuenta escalares Unicode, no
// grafemas (solo difiere con letras compuestas por varios escalares, raras en RadioID), y solo se recortan espacios y
// tabuladores ASCII.
import Foundation

public final class DigitalIDIndex: Sendable {
    public let count: Int
    /// Filas rechazadas (ID o indicativo no válidos, menos de 7 campos).
    public let invalid: Int
    /// Filas con un ID ya visto (se conserva la última).
    public let duplicates: Int
    public let header: Bool

    private let ids: [UInt32]             // ordenado ascendente
    private let fields: [UInt32]          // 5 desplazamientos por registro: indicativo, nombre, ciudad, país, fin
    private let pool: [UInt8]
    private let byCallsign: [Int32]       // posiciones de registro ordenadas por indicativo (bytes) y luego por ID

    public static let empty = DigitalIDIndex(ids: [], fields: [], pool: [], byCallsign: [], invalid: 0, duplicates: 0, header: false)

    private init(ids: [UInt32], fields: [UInt32], pool: [UInt8], byCallsign: [Int32], invalid: Int, duplicates: Int, header: Bool) {
        self.ids = ids; self.fields = fields; self.pool = pool; self.byCallsign = byCallsign
        self.count = ids.count; self.invalid = invalid; self.duplicates = duplicates; self.header = header
    }

    /// Bytes ocupados por el índice (vectores, sin la cabecera de los objetos). Para el informe de rendimiento.
    public var approximateBytes: Int { ids.count * 4 + fields.count * 4 + pool.count + byCallsign.count * 4 }

    // MARK: consulta

    private func position(of id: UInt32) -> Int? {
        var lo = 0, hi = ids.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let v = ids[mid]
            if v == id { return mid }
            if v < id { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    private func text(_ i: Int, _ f: Int) -> String {
        let a = Int(fields[i * 5 + f]), b = Int(fields[i * 5 + f + 1])
        return a == b ? "" : String(decoding: pool[a..<b], as: UTF8.self)
    }

    private func record(at i: Int) -> RadioIDRecord {
        RadioIDRecord(id: ids[i], callsign: text(i, 0), name: text(i, 1), country: text(i, 3), city: text(i, 2))
    }

    public func contains(_ id: UInt32) -> Bool { position(of: id) != nil }

    /// Registro de un ID; nil si no está en la base (el ID se muestra tal cual, sin inventar nada).
    public func record(id: UInt32) -> RadioIDRecord? { position(of: id).map(record(at:)) }

    /// Compara el indicativo del registro `i` con `key` (bytes en mayúsculas): <0, 0, >0. Con `prefix`, un indicativo
    /// que empieza por `key` cuenta como igual.
    private func compareCallsign(_ i: Int, _ key: [UInt8], prefix: Bool = false) -> Int {
        let a = Int(fields[i * 5]), b = Int(fields[i * 5 + 1])
        let n = b - a
        let m = key.count
        var k = 0
        while k < n && k < m {
            let x = pool[a + k], y = key[k]
            if x != y { return x < y ? -1 : 1 }
            k += 1
        }
        if prefix && k == m { return 0 }
        return n == m ? 0 : (n < m ? -1 : 1)
    }

    /// Primer elemento de `byCallsign` cuyo indicativo no es menor que `key` (o que no lo tiene como prefijo).
    private func lowerBound(_ key: [UInt8], prefix: Bool) -> Int {
        var lo = 0, hi = byCallsign.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if compareCallsign(Int(byCallsign[mid]), key, prefix: prefix) < 0 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private static func key(_ s: String) -> [UInt8] { Array(s.trimmingCharacters(in: .whitespaces).uppercased().utf8) }

    /// Todos los registros de un indicativo exacto, por ID ascendente.
    public func records(callsign: String) -> [RadioIDRecord] {
        let k = Self.key(callsign)
        guard !k.isEmpty else { return [] }
        var out: [RadioIDRecord] = []
        var p = lowerBound(k, prefix: false)
        while p < byCallsign.count, compareCallsign(Int(byCallsign[p]), k) == 0 {
            out.append(record(at: Int(byCallsign[p]))); p += 1
        }
        return out
    }

    /// Búsqueda rápida: un número busca el ID; un texto, los indicativos que empiezan por él (hasta `limit`).
    public func search(_ text: String, limit: Int = 50) -> [RadioIDRecord] {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let id = UInt32(t) { return record(id: id).map { [$0] } ?? [] }
        let k = Self.key(t)
        guard !k.isEmpty, limit > 0 else { return [] }
        var out: [RadioIDRecord] = []
        var p = lowerBound(k, prefix: true)
        while p < byCallsign.count, out.count < limit, compareCallsign(Int(byCallsign[p]), k, prefix: true) == 0 {
            out.append(record(at: Int(byCallsign[p]))); p += 1
        }
        return out
    }

    // MARK: construcción

    /// Construye el índice desde el CSV de RadioID («RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY»).
    public static func build(_ data: Data, limit: Int = 2_000_000) -> DigitalIDIndex {
        data.withUnsafeBytes { raw -> DigitalIDIndex in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress, raw.count > 0 else { return .empty }
            return build(base, raw.count, limit: limit)
        }
    }

    private struct Row { var id: UInt32; var start: UInt32 }      // ID y primer desplazamiento de sus 5 campos

    private static func build(_ p: UnsafePointer<UInt8>, _ n: Int, limit: Int) -> DigitalIDIndex {
        var pool: [UInt8] = []
        pool.reserveCapacity(n / 2)
        var fields: [UInt32] = []
        fields.reserveCapacity(n / 8)
        var rows: [Row] = []
        rows.reserveCapacity(n / 60)
        var invalid = 0, header = false, line = 0

        // Campos de la fila en curso, ya sin comillas: (inicio, fin) en `scratch`.
        var scratch: [UInt8] = []
        scratch.reserveCapacity(256)
        var bounds: [(Int, Int)] = []
        bounds.reserveCapacity(12)

        var i = 0
        while i < n {
            // 1. Una línea: hasta \n o \r (las líneas vacías no cuentan, como split(whereSeparator: \.isNewline)).
            var j = i
            while j < n && p[j] != 0x0A && p[j] != 0x0D { j += 1 }
            if j > i {
                line += 1
                if line > limit { break }
                scratch.removeAll(keepingCapacity: true)
                bounds.removeAll(keepingCapacity: true)
                var quoted = false, fs = 0
                for k in i..<j {
                    let c = p[k]
                    if c == 0x22 { quoted.toggle() }
                    else if c == 0x2C && !quoted { bounds.append((fs, scratch.count)); fs = scratch.count }
                    else { scratch.append(c) }
                }
                bounds.append((fs, scratch.count))
                if line == 1, isHeader(scratch, bounds) { header = true }
                else if let row = parseRow(scratch, bounds, pool: &pool, fields: &fields) { rows.append(row) }
                else { invalid += 1 }
            }
            i = j + 1
        }

        // 2. Orden por ID (estable: a igual ID gana la última fila, como en el diccionario anterior).
        var order = Array(0..<rows.count)
        order.sort { rows[$0].id != rows[$1].id ? rows[$0].id < rows[$1].id : $0 < $1 }
        var ids: [UInt32] = []
        ids.reserveCapacity(rows.count)
        var outFields: [UInt32] = []
        outFields.reserveCapacity(rows.count * 5)
        var duplicates = 0
        var k = 0
        while k < order.count {
            var last = k
            while last + 1 < order.count && rows[order[last + 1]].id == rows[order[k]].id { last += 1 }
            duplicates += last - k
            let r = rows[order[last]]
            ids.append(r.id)
            let s = Int(r.start)
            outFields.append(contentsOf: fields[s..<(s + 5)])
            k = last + 1
        }
        // 3. Índice secundario por indicativo.
        var byCall = (0..<Int32(ids.count)).map { $0 }
        byCall.sort { a, b in
            let a0 = Int(outFields[Int(a) * 5]), a1 = Int(outFields[Int(a) * 5 + 1])
            let b0 = Int(outFields[Int(b) * 5]), b1 = Int(outFields[Int(b) * 5 + 1])
            let c = pool[a0..<a1].lexicographicallyPrecedes(pool[b0..<b1])
            if c { return true }
            if pool[b0..<b1].lexicographicallyPrecedes(pool[a0..<a1]) { return false }
            return ids[Int(a)] < ids[Int(b)]
        }
        return DigitalIDIndex(ids: ids, fields: outFields, pool: pool, byCallsign: byCall, invalid: invalid,
                              duplicates: duplicates, header: header)
    }

    private static func isHeader(_ s: [UInt8], _ b: [(Int, Int)]) -> Bool {
        guard let f = b.first else { return false }
        let word = Array("RADIO_ID".utf8)
        guard f.1 - f.0 == word.count else { return false }
        for k in 0..<word.count {
            var c = s[f.0 + k]
            if c >= 0x61 && c <= 0x7A { c -= 0x20 }
            if c != word[k] { return false }
        }
        return true
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 }

    private static func trimmed(_ s: [UInt8], _ r: (Int, Int)) -> (Int, Int) {
        var a = r.0, b = r.1
        while a < b && isSpace(s[a]) { a += 1 }
        while b > a && isSpace(s[b - 1]) { b -= 1 }
        return (a, b)
    }

    /// Fin del prefijo de hasta `maxScalars` escalares UTF-8 que empieza en `a`.
    private static func prefixEnd(_ s: [UInt8], _ a: Int, _ b: Int, maxScalars: Int) -> Int {
        var k = a, scalars = 0
        while k < b {
            if s[k] & 0xC0 != 0x80 {               // byte inicial de un escalar
                if scalars == maxScalars { return k }
                scalars += 1
            }
            k += 1
        }
        return b
    }

    private static func parseRow(_ s: [UInt8], _ b: [(Int, Int)], pool: inout [UInt8], fields: inout [UInt32]) -> Row? {
        guard b.count >= 7 else { return nil }
        // ID: dígitos ASCII que caben en UInt32 (UInt32("…") no admite espacios ni signos).
        let (i0, i1) = b[0]
        guard i1 > i0 else { return nil }
        var id: UInt64 = 0
        for k in i0..<i1 {
            let c = s[k]
            guard c >= 0x30 && c <= 0x39 else { return nil }
            id = id * 10 + UInt64(c - 0x30)
            if id > UInt64(UInt32.max) { return nil }
        }
        guard id > 0 else { return nil }
        // Indicativo.
        let (c0, c1) = trimmed(s, b[1])
        guard c1 > c0, c1 - c0 <= 12 else { return nil }
        for k in c0..<c1 {
            let c = s[k]
            let ok = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x2F || c == 0x2D
            guard ok else { return nil }
        }
        let start = UInt32(fields.count)
        fields.append(UInt32(pool.count))
        for k in c0..<c1 { let c = s[k]; pool.append(c >= 0x61 && c <= 0x7A ? c - 0x20 : c) }
        // Nombre: nombre y apellido recortados, unidos por un espacio si ambos existen; hasta 40 escalares.
        fields.append(UInt32(pool.count))
        let f = trimmed(s, b[2]), l = trimmed(s, b[3])
        let n0 = pool.count
        if f.1 > f.0 { pool.append(contentsOf: s[f.0..<f.1]) }
        if l.1 > l.0 { if pool.count > n0 { pool.append(0x20) }; pool.append(contentsOf: s[l.0..<l.1]) }
        let cut = prefixEnd(pool, n0, pool.count, maxScalars: 40)
        if cut < pool.count { pool.removeSubrange(cut..<pool.count) }
        // Ciudad (campo 5) y país (campo 7), sin recortar espacios (como antes), hasta 40 escalares.
        fields.append(UInt32(pool.count))
        let ci = b[4]
        pool.append(contentsOf: s[ci.0..<prefixEnd(s, ci.0, ci.1, maxScalars: 40)])
        fields.append(UInt32(pool.count))
        let co = b[6]
        pool.append(contentsOf: s[co.0..<prefixEnd(s, co.0, co.1, maxScalars: 40)])
        fields.append(UInt32(pool.count))
        return Row(id: UInt32(id), start: start)
    }

    /// Validación previa a sustituir la caché (mismas reglas que `RadioIDParser.validate`).
    public static func validated(_ data: Data, kind: RadioIDKind, previous: Int) throws -> DigitalIDIndex {
        guard data.count <= 64 * 1_048_576 else { throw DirectoryError.tooLarge(data.count) }
        if HostParser.looksLikeHTML(data) { throw DirectoryError.html }
        let x = build(data)
        guard x.header else { throw DirectoryError.network("cabecera CSV inesperada") }
        let minimum = previous > 0 ? min(kind.minRecords, previous) : kind.minRecords
        guard x.count >= minimum else { throw DirectoryError.tooFew(x.count) }
        if Double(x.invalid) > 0.05 * Double(x.count + x.invalid) { throw DirectoryError.tooManyInvalid(x.invalid, x.count + x.invalid) }
        if previous > 0 && Double(x.count) < 0.5 * Double(previous) { throw DirectoryError.suddenDrop(x.count, previous) }
        return x
    }
}
