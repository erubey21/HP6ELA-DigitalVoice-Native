// SPDX-License-Identifier: GPL-3.0-or-later
// Identificación de radioaficionados por ID digital (DMR y NXDN) con caché local (fase E).
//
// Fuente: RadioID (https://radioid.net/database/dumps), revisada el 2026-12-10:
//  - user.csv (DMR) y nxdn.csv (NXDN), CSV «RADIO_ID,CALLSIGN,FIRST_NAME,LAST_NAME,CITY,STATE,COUNTRY», actualizados a
//    diario;
//  - uso personal permitido; las claves personales son gratuitas y recomendadas («X-API-Token»), las peticiones anónimas
//    siguen funcionando; prohibido reflejar, republicar o usar comercialmente los datos sin permiso. Por eso la app
//    solo descarga para su propio uso, como mucho una vez al día, no reexporta la base y nunca incluye una clave en el
//    paquete: si el usuario tiene una, la guarda en el llavero y se envía en la cabecera (nunca en la URL).
// La búsqueda nunca bloquea el audio: la tabla se carga en segundo plano y la consulta es una lectura bajo cerrojo.
// Un ID no registrado no se «resuelve»: se muestra el número tal cual.
// 0.8.0: el almacén usa `DigitalIDIndex` (índice compacto por ID y por indicativo). `RadioIDParser` se conserva como
// referencia de las reglas y para medir el «antes» en las pruebas de rendimiento.
import Foundation

public struct RadioIDRecord: Equatable, Sendable {
    public var id: UInt32
    public var callsign: String
    public var name: String
    public var country: String
    public var city: String
}

public enum RadioIDKind: String, CaseIterable, Sendable {
    case dmr, nxdn
    public var fileName: String { self == .dmr ? "user.csv" : "nxdn.csv" }
    public var url: URL { URL(string: "https://radioid.net/static/\(fileName)")! }
    var minRecords: Int { self == .dmr ? 50_000 : 2_000 }
}

public enum RadioIDParser {
    /// Analiza el CSV de RadioID (con o sin comillas). Devuelve los registros válidos y el número de líneas inválidas.
    public static func parse(_ data: Data, limit: Int = 2_000_000) -> (records: [UInt32: RadioIDRecord], invalid: Int, header: Bool) {
        var out: [UInt32: RadioIDRecord] = [:]
        var bad = 0, header = false, n = 0
        let text = String(decoding: data, as: UTF8.self)
        for raw in text.split(whereSeparator: \.isNewline) {
            n += 1
            if n > limit { break }
            let f = fields(raw)
            if n == 1, f.first?.uppercased() == "RADIO_ID" { header = true; continue }
            guard f.count >= 7, let id = UInt32(f[0]), id > 0 else { bad += 1; continue }
            let call = f[1].trimmingCharacters(in: .whitespaces).uppercased()
            guard !call.isEmpty, call.count <= 12, call.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/" || $0 == "-") }) else { bad += 1; continue }
            let name = [f[2], f[3]].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            out[id] = RadioIDRecord(id: id, callsign: call, name: String(name.prefix(40)), country: String(f[6].prefix(40)), city: String(f[4].prefix(40)))
        }
        return (out, bad, header)
    }

    static func fields(_ line: Substring) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        for ch in line {
            if ch == "\"" { quoted.toggle() } else if ch == ",", !quoted { out.append(cur); cur = "" } else if ch != "\r" { cur.append(ch) }
        }
        out.append(cur)
        return out
    }

    /// Validación previa a sustituir la caché (como los directorios): cabecera esperada, sin HTML, mínimo de registros,
    /// pocas líneas inválidas y sin caídas bruscas frente a la copia anterior.
    public static func validate(_ data: Data, kind: RadioIDKind, previous: Int) throws -> [UInt32: RadioIDRecord] {
        guard data.count <= 64 * 1_048_576 else { throw DirectoryError.tooLarge(data.count) }
        if HostParser.looksLikeHTML(data) { throw DirectoryError.html }
        let (r, bad, header) = parse(data)
        guard header else { throw DirectoryError.network("cabecera CSV inesperada") }
        let minimum = previous > 0 ? min(kind.minRecords, previous) : kind.minRecords
        guard r.count >= minimum else { throw DirectoryError.tooFew(r.count) }
        if Double(bad) > 0.05 * Double(r.count + bad) { throw DirectoryError.tooManyInvalid(bad, r.count + bad) }
        if previous > 0 && Double(r.count) < 0.5 * Double(previous) { throw DirectoryError.suddenDrop(r.count, previous) }
        return r
    }
}

public final class RadioIDStore: @unchecked Sendable {
    public struct Status: Equatable, Sendable {
        public var dmrRecords = 0, nxdnRecords = 0
        /// Filas rechazadas y con ID repetido en la última carga (0.8.0).
        public var dmrInvalid = 0, dmrDuplicates = 0, nxdnInvalid = 0, nxdnDuplicates = 0
        /// Duración de la última construcción del índice, en milisegundos (0.8.0).
        public var lastBuildMilliseconds: Double?
        public var dmrUpdated: Date?, nxdnUpdated: Date?
        public var lastError: String?
        public var loading = false
        public init() {}
    }

    private let dir: URL
    private let lock = NSLock()
    private var tables: [RadioIDKind: DigitalIDIndex] = [:]
    private var _status = Status()
    private let loadQueue = DispatchQueue(label: "net.hp6ela.radioid.load", qos: .utility)

    public init(directory: URL) {
        dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        loadCachesInBackground()
    }

    func cacheURL(_ k: RadioIDKind) -> URL { dir.appendingPathComponent("radioid-\(k.rawValue).csv") }
    func previousURL(_ k: RadioIDKind) -> URL { dir.appendingPathComponent("radioid-\(k.rawValue).last-known-good.csv") }

    public var status: Status { lock.withLock { _status } }

    /// Índice vigente (inmutable): las consultas siguientes no toman el cerrojo.
    public func index(_ kind: RadioIDKind) -> DigitalIDIndex { lock.withLock { tables[kind] ?? .empty } }

    /// Consulta inmediata (nunca espera a la carga). nil si el ID no está en la base local.
    public func lookup(_ id: UInt32, kind: RadioIDKind) -> RadioIDRecord? { index(kind).record(id: id) }

    /// Registros de un indicativo (un indicativo puede tener varios ID).
    public func lookup(callsign: String, kind: RadioIDKind) -> [RadioIDRecord] { index(kind).records(callsign: callsign) }

    /// Búsqueda rápida por ID (número) o por prefijo de indicativo.
    public func search(_ text: String, kind: RadioIDKind, limit: Int = 50) -> [RadioIDRecord] { index(kind).search(text, limit: limit) }

    /// Sustituye el índice de un tipo (pruebas y carga). La sustitución es atómica: una consulta concurrente ve el
    /// índice anterior o el nuevo, nunca uno parcial.
    public func install(_ k: RadioIDKind, index t: DigitalIDIndex, date: Date?) { install(k, t, date: date) }

    private func loadCachesInBackground() {
        lock.withLock { _status.loading = true }
        loadQueue.async { [weak self] in
            guard let self else { return }
            for k in RadioIDKind.allCases {
                guard let d = try? Data(contentsOf: self.cacheURL(k)) else { continue }
                let t0 = DispatchTime.now().uptimeNanoseconds
                let t = DigitalIDIndex.build(d)
                let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
                let date = (try? FileManager.default.attributesOfItem(atPath: self.cacheURL(k).path)[.modificationDate]) as? Date
                self.install(k, t, date: date)
                self.lock.withLock { self._status.lastBuildMilliseconds = ms }
            }
            self.lock.withLock { self._status.loading = false }
        }
    }

    private func install(_ k: RadioIDKind, _ t: DigitalIDIndex, date: Date?) {
        lock.withLock {
            tables[k] = t
            if k == .dmr {
                _status.dmrRecords = t.count; _status.dmrUpdated = date; _status.dmrInvalid = t.invalid; _status.dmrDuplicates = t.duplicates
            } else {
                _status.nxdnRecords = t.count; _status.nxdnUpdated = date; _status.nxdnInvalid = t.invalid; _status.nxdnDuplicates = t.duplicates
            }
        }
    }

    /// true si la copia local tiene más de `maxAge` (por defecto 24 h; RadioID publica a diario).
    public func needsUpdate(_ k: RadioIDKind, maxAge: TimeInterval = 86_400) -> Bool {
        let s = status
        guard let d = (k == .dmr ? s.dmrUpdated : s.nxdnUpdated) else { return true }
        return Date().timeIntervalSince(d) > maxAge
    }

    /// Descarga y valida; solo entonces sustituye la caché (atómica, con copia anterior). `token` opcional (llavero).
    public func update(_ k: RadioIDKind, token: String? = nil, session: URLSession = .shared, version: String = "0.5") async throws {
        var req = URLRequest(url: k.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        req.setValue("HP6ELA-DigitalVoice-Native/\(version) (uso personal)", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-API-Token") }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw DirectoryError.http(code) }
            let previous = lock.withLock { tables[k]?.count ?? 0 }
            let t = try DigitalIDIndex.validated(data, kind: k, previous: previous)
            let fm = FileManager.default
            if fm.fileExists(atPath: cacheURL(k).path) {
                _ = try? fm.removeItem(at: previousURL(k))
                try? fm.copyItem(at: cacheURL(k), to: previousURL(k))
            }
            try data.write(to: cacheURL(k), options: .atomic)
            install(k, t, date: Date())
            lock.withLock { _status.lastError = nil }
        } catch {
            lock.withLock { _status.lastError = "RadioID \(k.rawValue.uppercased()): \(error.localizedDescription)" }
            throw error
        }
    }
}
