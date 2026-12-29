// SPDX-License-Identifier: GPL-3.0-or-later
// Gateway Activity / Last Heard persistente (SQLite del sistema, sin dependencias). Un registro unificado para los modos
// autónomo, remoto e híbrido. No inventa métricas: BER y RSSI solo si el protocolo o el equipo de origen los aportan.
//
// 0.8.0 (fase H.1): columnas nuevas (origen, vía, tramas ocultadas, duplicadas, jitter, nivel, RSSI informado, RTT y
// marca de comunicación simultánea) añadidas con ALTER TABLE a una base existente sin tocar sus filas; `save` guarda una
// fila completa con su identificador (la app asigna los identificadores y escribe fuera del hilo principal, véase
// ActivityLog); la pérdida se calcula con las tramas por paquete de cada protocolo.
import DVBackend
import Foundation
import SQLite3

public struct ActivityEvent: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case voice = "voz", signalling = "señalización", link = "enlace",
        unlink = "desenlace", error = "error", auth = "autenticación", ownTX = "transmisión propia" }
    public enum Direction: String, Sendable { case rx = "RX", tx = "TX", unspecified = "—" }
    public var id: Int64
    public var start: Date
    public var end: Date?
    public var direction: Direction
    public var proto: String          // "M17", "DMR"…
    public var backend: String        // "autónomo" / "remoto"
    public var callsign: String
    public var name: String
    public var digitalID: String
    public var destination: String
    public var talkgroup: String
    public var timeslot: String
    public var module: String
    public var kind: Kind
    public var status: String
    public var frames: Int?
    public var lostFrames: Int?       // paquetes perdidos (nombre histórico de la columna)
    public var ber: Double?           // nil = no calculable (se muestra «—»)
    // 0.8.0
    public var origin: TrafficOrigin = .unknown
    public var via: String = ""       // reflector, master o nodo
    public var concealed: Int?
    public var duplicates: Int?
    public var jitterMs: Double?
    public var levelDBFS: Double?
    public var rssiDBm: Int?          // informado por el equipo de origen
    public var rttMs: Double?
    public var concurrent = false     // coincidió en el tiempo con otra comunicación

    public init(id: Int64 = 0, start: Date, end: Date? = nil, direction: Direction, proto: String, backend: String,
                callsign: String = "", name: String = "", digitalID: String = "", destination: String = "",
                talkgroup: String = "", timeslot: String = "", module: String = "", kind: Kind, status: String = "",
                frames: Int? = nil, lostFrames: Int? = nil, ber: Double? = nil) {
        self.id = id; self.start = start; self.end = end; self.direction = direction; self.proto = proto
        self.backend = backend; self.callsign = callsign; self.name = name; self.digitalID = digitalID
        self.destination = destination; self.talkgroup = talkgroup; self.timeslot = timeslot; self.module = module
        self.kind = kind; self.status = status; self.frames = frames; self.lostFrames = lostFrames; self.ber = ber
    }

    public var duration: TimeInterval? { end.map { $0.timeIntervalSince(start) } }
    /// Comunicación (voz o TX propia) todavía en el aire.
    public var onAir: Bool { kind.isCommunication && end == nil }

    /// Pérdida de paquetes de red (no es BER de RF): perdidos / (perdidos + recibidos). Los recibidos se estiman con las
    /// tramas por paquete del protocolo (DMR 3, YSF/FCS 5, NXDN 4; antes se mezclaban tramas y paquetes, lo que
    /// infravaloraba la pérdida de DMR, YSF y NXDN).
    public var lossPercent: Double? {
        guard let f = frames, let l = lostFrames else { return nil }
        let fpp = Double(max(1, RXCapabilities.of(proto).framesPerPacket))
        let total = Double(f) / fpp + Double(l)
        return total > 0 ? 100 * Double(l) / total : nil
    }

    /// Aplica las métricas de una comunicación (solo los campos con dato).
    public mutating func apply(_ m: RXMetrics) {
        if let f = m.frames { frames = Int(f) }
        if let l = m.lostPackets { lostFrames = Int(l) }
        if let c = m.concealed { concealed = Int(c) }
        if let d = m.duplicates { duplicates = Int(d) + Int(m.outOfSequence ?? 0) }
        jitterMs = m.jitterMs ?? jitterMs
        levelDBFS = m.levelDBFS ?? levelDBFS
        ber = m.ber ?? ber
        rssiDBm = m.rssiDBm ?? rssiDBm
        rttMs = m.rttMs ?? rttMs
    }
}

public enum ActivityError: Error { case sqlite(String) }

/// Acceso serializado; seguro desde cualquier hilo.
public final class ActivityStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)   // SQLITE_TRANSIENT

    /// Columnas añadidas en 0.8.0 (nombre, tipo SQL).
    static let addedColumns: [(String, String)] = [
        ("origin", "TEXT"), ("via", "TEXT"), ("concealed", "INTEGER"), ("duplicates", "INTEGER"), ("jitter", "REAL"),
        ("level", "REAL"), ("rssi", "INTEGER"), ("rtt", "REAL"), ("concurrent", "INTEGER"),
    ]
    static let columns = "id,start,end,direction,proto,backend,callsign,name,digital_id,destination,talkgroup,timeslot,module,kind,status,frames,lost,ber,"
        + "origin,via,concealed,duplicates,jitter,level,rssi,rtt,concurrent"

    public init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "no se pudo abrir"
            sqlite3_close(db); db = nil
            throw ActivityError.sqlite(msg)
        }
        try exec("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS activity(
              id INTEGER PRIMARY KEY AUTOINCREMENT, start REAL NOT NULL, end REAL, direction TEXT, proto TEXT, backend TEXT,
              callsign TEXT, name TEXT, digital_id TEXT, destination TEXT, talkgroup TEXT, timeslot TEXT, module TEXT,
              kind TEXT, status TEXT, frames INTEGER, lost INTEGER, ber REAL);
            CREATE INDEX IF NOT EXISTS activity_start ON activity(start);
            """)
        try migrate()
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? "error"
            sqlite3_free(err)
            throw ActivityError.sqlite(m)
        }
    }

    /// Añade las columnas que falten (bases de 0.2–0.7). Las filas existentes quedan con NULL en ellas.
    private func migrate() throws {
        var have = Set<String>()
        var st: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(activity)", -1, &st, nil) == SQLITE_OK {
            while sqlite3_step(st) == SQLITE_ROW { if let c = sqlite3_column_text(st, 1) { have.insert(String(cString: c)) } }
        }
        sqlite3_finalize(st)
        for (name, type) in Self.addedColumns where !have.contains(name) {
            try exec("ALTER TABLE activity ADD COLUMN \(name) \(type);")
        }
    }

    /// Mayor identificador guardado (0 si está vacía).
    public func maxID() -> Int64 {
        lock.withLock {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(id),0) FROM activity", -1, &st, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(st) }
            return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : 0
        }
    }

    @discardableResult
    public func insert(_ e: ActivityEvent) -> Int64 {
        lock.withLock {
            let sql = "INSERT INTO activity(start,end,direction,proto,backend,callsign,name,digital_id,destination,talkgroup,timeslot,module,kind,status,frames,lost,ber,"
                + "origin,via,concealed,duplicates,jitter,level,rssi,rtt,concurrent) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(st) }
            bind(st, e, from: 1)
            guard sqlite3_step(st) == SQLITE_DONE else { return 0 }
            return sqlite3_last_insert_rowid(db)
        }
    }

    /// Guarda la fila completa con su identificador (inserta o sustituye). `e.id` debe ser > 0.
    @discardableResult
    public func save(_ e: ActivityEvent) -> Bool {
        guard e.id > 0 else { return false }
        return lock.withLock {
            let sql = "INSERT OR REPLACE INTO activity(\(Self.columns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_int64(st, 1, e.id)
            bind(st, e, from: 2)
            return sqlite3_step(st) == SQLITE_DONE
        }
    }

    /// Varias filas en una transacción (escrituras agrupadas de ActivityLog).
    public func save(_ events: [ActivityEvent]) {
        guard !events.isEmpty else { return }
        _ = try? lock.withLock { try exec("BEGIN") }
        for e in events { save(e) }
        _ = try? lock.withLock { try exec("COMMIT") }
    }

    /// Cierra un evento (fin, estado y contadores).
    public func finish(id: Int64, end: Date, status: String, frames: Int?, lost: Int?) {
        lock.withLock {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE activity SET end=?, status=?, frames=?, lost=? WHERE id=?", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_double(st, 1, end.timeIntervalSince1970)
            sqlite3_bind_text(st, 2, status, -1, Self.transient)
            if let f = frames { sqlite3_bind_int64(st, 3, Int64(f)) } else { sqlite3_bind_null(st, 3) }
            if let l = lost { sqlite3_bind_int64(st, 4, Int64(l)) } else { sqlite3_bind_null(st, 4) }
            sqlite3_bind_int64(st, 5, id)
            _ = sqlite3_step(st)
        }
    }

    private func bindInt(_ st: OpaquePointer?, _ i: Int32, _ v: Int?) {
        if let v { sqlite3_bind_int64(st, i, Int64(v)) } else { sqlite3_bind_null(st, i) }
    }
    private func bindDouble(_ st: OpaquePointer?, _ i: Int32, _ v: Double?) {
        if let v, v.isFinite { sqlite3_bind_double(st, i, v) } else { sqlite3_bind_null(st, i) }
    }

    /// Enlaza las 26 columnas (todas salvo id) empezando en el parámetro `k`.
    private func bind(_ st: OpaquePointer?, _ e: ActivityEvent, from k: Int32) {
        sqlite3_bind_double(st, k, e.start.timeIntervalSince1970)
        bindDouble(st, k + 1, e.end?.timeIntervalSince1970)
        let texts = [e.direction.rawValue, e.proto, e.backend, e.callsign, e.name, e.digitalID, e.destination, e.talkgroup,
                     e.timeslot, e.module, e.kind.rawValue, e.status]
        for (i, t) in texts.enumerated() { sqlite3_bind_text(st, k + 2 + Int32(i), t, -1, Self.transient) }
        bindInt(st, k + 14, e.frames)
        bindInt(st, k + 15, e.lostFrames)
        bindDouble(st, k + 16, e.ber)
        sqlite3_bind_text(st, k + 17, e.origin.rawValue, -1, Self.transient)
        sqlite3_bind_text(st, k + 18, e.via, -1, Self.transient)
        bindInt(st, k + 19, e.concealed)
        bindInt(st, k + 20, e.duplicates)
        bindDouble(st, k + 21, e.jitterMs)
        bindDouble(st, k + 22, e.levelDBFS)
        bindInt(st, k + 23, e.rssiDBm)
        bindDouble(st, k + 24, e.rttMs)
        sqlite3_bind_int64(st, k + 25, e.concurrent ? 1 : 0)
    }

    /// Los más recientes primero. `query` filtra por indicativo, nombre, ID, destino o estado.
    public func recent(limit: Int = 500, query: String = "", kinds: Set<ActivityEvent.Kind>? = nil) -> [ActivityEvent] {
        lock.withLock {
            var sql = "SELECT \(Self.columns) FROM activity"
            var conds: [String] = []
            if !query.isEmpty { conds.append("(callsign LIKE ?1 OR destination LIKE ?1 OR status LIKE ?1 OR name LIKE ?1 OR digital_id LIKE ?1)") }
            if let k = kinds, !k.isEmpty { conds.append("kind IN (" + k.map { "'\($0.rawValue)'" }.joined(separator: ",") + ")") }
            if !conds.isEmpty { sql += " WHERE " + conds.joined(separator: " AND ") }
            sql += " ORDER BY start DESC, id DESC LIMIT \(max(1, min(limit, 500_000)))"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            if !query.isEmpty { sqlite3_bind_text(st, 1, "%\(query)%", -1, Self.transient) }
            var out: [ActivityEvent] = []
            func text(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
            func optInt(_ i: Int32) -> Int? { sqlite3_column_type(st, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, i)) }
            func optDouble(_ i: Int32) -> Double? { sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_double(st, i) }
            while sqlite3_step(st) == SQLITE_ROW {
                var e = ActivityEvent(
                    id: sqlite3_column_int64(st, 0), start: Date(timeIntervalSince1970: sqlite3_column_double(st, 1)),
                    end: optDouble(2).map { Date(timeIntervalSince1970: $0) },
                    direction: ActivityEvent.Direction(rawValue: text(3)) ?? .unspecified, proto: text(4), backend: text(5),
                    callsign: text(6), name: text(7), digitalID: text(8), destination: text(9), talkgroup: text(10),
                    timeslot: text(11), module: text(12), kind: ActivityEvent.Kind(rawValue: text(13)) ?? .error,
                    status: text(14), frames: optInt(15), lostFrames: optInt(16), ber: optDouble(17))
                e.origin = TrafficOrigin(rawValue: text(18)) ?? .unknown
                e.via = text(19)
                e.concealed = optInt(20); e.duplicates = optInt(21); e.jitterMs = optDouble(22); e.levelDBFS = optDouble(23)
                e.rssiDBm = optInt(24); e.rttMs = optDouble(25); e.concurrent = (optInt(26) ?? 0) != 0
                out.append(e)
            }
            return out
        }
    }

    /// Retención: borra lo anterior a `days` días y deja como máximo `maxRows` filas.
    public func prune(days: Int, maxRows: Int) {
        let cutoff = Date().addingTimeInterval(-Double(max(1, days)) * 86_400).timeIntervalSince1970
        lock.withLock {
            _ = try? exec("DELETE FROM activity WHERE start < \(cutoff);")
            _ = try? exec("DELETE FROM activity WHERE id NOT IN (SELECT id FROM activity ORDER BY start DESC LIMIT \(max(100, maxRows)));")
        }
    }

    /// CSV (RFC 4180, separador coma, UTF-8). Fecha y hora locales. Una métrica no disponible queda vacía.
    public static func csv(_ events: [ActivityEvent], timeZone: TimeZone = .current) -> String {
        let df = DateFormatter(); df.locale = Locale(identifier: "es_PA"); df.timeZone = timeZone; df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.locale = df.locale; tf.timeZone = timeZone; tf.dateFormat = "HH:mm:ss"
        func q(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        func f1(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "" }
        var lines = ["fecha,hora,rx_tx,protocolo,indicativo,nombre,id_digital,destino,tg,ts,modulo,backend,duracion_s,perdida_pct,ber,tipo,estado,"
                     + "origen,via,ocultadas,duplicadas,jitter_ms,nivel_dbfs,rssi_dbm,rtt_ms,simultanea,en_el_aire"]
        for e in events {
            let f: [String] = [df.string(from: e.start), tf.string(from: e.start), e.direction.rawValue, e.proto, e.callsign, e.name,
                               e.digitalID, e.destination, e.talkgroup, e.timeslot, e.module, e.backend,
                               f1(e.duration), f1(e.lossPercent), e.ber.map { String(format: "%.4f", $0) } ?? "", e.kind.rawValue, e.status,
                               e.origin.rawValue, e.via, e.concealed.map(String.init) ?? "", e.duplicates.map(String.init) ?? "",
                               f1(e.jitterMs), f1(e.levelDBFS), e.rssiDBm.map(String.init) ?? "", f1(e.rttMs),
                               e.concurrent ? "sí" : "no", e.onAir ? "sí" : "no"]
            lines.append(f.map(q).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
