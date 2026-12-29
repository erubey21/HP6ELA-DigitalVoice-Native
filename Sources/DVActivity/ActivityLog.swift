// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): Last Heard en memoria con persistencia en segundo plano.
//
// Hasta 0.7.3 cada inicio y fin de comunicación hacía, en el hilo principal, un INSERT/UPDATE en SQLite seguido de una
// consulta de 1000 filas para refrescar la tabla (operaciones de disco bloqueantes durante RX/TX). Ahora:
//  - las últimas `cacheLimit` filas viven en memoria y la vista se filtra ahí (búsqueda instantánea, sin SQL);
//  - la app asigna los identificadores (el siguiente al mayor guardado) y cada cambio se agrupa durante `flushDelay`
//    y se escribe en una cola de E/S propia, en una transacción;
//  - una entrada por comunicación: se crea al empezar, se actualiza en vivo (sin escribir en disco cada vez) y se
//    cierra al terminar; dos comunicaciones que coinciden en el tiempo (TS1 y TS2, o dos modos) quedan marcadas.
import DVBackend
import Foundation

/// Filtros de Last Heard. Vacío = sin filtro.
public struct ActivityFilter: Equatable, Sendable {
    public var section: ActivitySection = .communications
    public var kinds: Set<ActivityEvent.Kind> = []
    public var query = ""
    public var protocols: Set<String> = []
    public var slot = ""                     // "", "TS1" o "TS2"
    public var destination = ""
    public init() {}

    /// Clases efectivas: las de la vista, intersecadas con el filtro manual (si no comparten ninguna, la vista).
    public var effectiveKinds: Set<ActivityEvent.Kind>? {
        let s = section.kinds
        if kinds.isEmpty { return s }
        guard let s else { return kinds }
        let both = s.intersection(kinds)
        return both.isEmpty ? s : both
    }

    private static func has(_ hay: String, _ needle: String) -> Bool {
        hay.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    public func matches(_ e: ActivityEvent) -> Bool {
        if let k = effectiveKinds, !k.contains(e.kind) { return false }
        if !protocols.isEmpty, !protocols.contains(e.proto) { return false }
        if !slot.isEmpty, e.timeslot != slot { return false }
        let d = destination.trimmingCharacters(in: .whitespaces)
        if !d.isEmpty, !Self.has(e.destination, d), !Self.has(e.talkgroup, d), !Self.has(e.module, d) { return false }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, !Self.has(e.callsign, q), !Self.has(e.name, q), !Self.has(e.digitalID, q), !Self.has(e.destination, q),
           !Self.has(e.status, q), !Self.has(e.via, q) { return false }
        return true
    }

    /// Las primeras `limit` entradas (ya ordenadas, la más reciente primero) que cumplen el filtro.
    public func apply<C: Sequence>(_ entries: C, limit: Int = 1000) -> [ActivityEvent] where C.Element == ActivityEvent {
        var out: [ActivityEvent] = []
        out.reserveCapacity(min(limit, entries.underestimatedCount))
        for e in entries where matches(e) {
            out.append(e)
            if out.count >= limit { break }
        }
        return out
    }
}

@MainActor
public final class ActivityLog {
    /// Filas en memoria, de la más antigua a la más reciente: añadir y buscar las recientes no desplaza el vector.
    private var storage: [ActivityEvent] = []
    /// La más reciente primero; como mucho `cacheLimit` filas (vista sin copia).
    public var entries: ReversedCollection<ArraySlice<ActivityEvent>> { storage.suffix(cacheLimit).reversed() }
    public var cacheLimit: Int { didSet { trim() } }
    /// Se llama tras cada cambio (la app refresca su vista filtrada).
    public var onChange: (() -> Void)?
    public private(set) var loaded = false
    /// Escrituras pendientes y realizadas (diagnóstico y pruebas).
    public private(set) var writesQueued = 0, writesDone = 0

    private let store: ActivityStore?
    private let io = DispatchQueue(label: "net.hp6ela.activity.io", qos: .utility)
    private let flushDelay: TimeInterval
    private var nextID: Int64
    private var pending: [Int64: ActivityEvent] = [:]
    private var flushScheduled = false

    public init(store: ActivityStore?, cacheLimit: Int = 20_000, flushDelay: TimeInterval = 0.25) {
        self.store = store
        self.cacheLimit = max(100, cacheLimit)
        self.flushDelay = flushDelay
        nextID = (store?.maxID() ?? 0) + 1          // una consulta mínima al iniciar la app (no durante RX/TX)
    }

    /// Carga en segundo plano las filas guardadas y las une con las creadas desde el arranque.
    public func loadRecent() async {
        guard let store else { loaded = true; return }
        let limit = cacheLimit
        let rows: [ActivityEvent] = await withCheckedContinuation { cont in
            io.async { cont.resume(returning: store.recent(limit: limit)) }
        }
        let mine = Set(storage.map(\.id))
        storage.append(contentsOf: rows.filter { !mine.contains($0.id) })
        storage.sort { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
        trim()
        loaded = true
        onChange?()
    }

    public func event(_ id: Int64) -> ActivityEvent? { storage.last { $0.id == id } }

    /// Comunicaciones en el aire ahora mismo (la más reciente primero).
    public var onAir: [ActivityEvent] { storage.suffix(64).reversed().filter(\.onAir) }

    // MARK: cambios

    /// Crea una entrada (asigna el identificador) y devuelve su id.
    @discardableResult
    public func begin(_ event: ActivityEvent) -> Int64 {
        var e = event
        e.id = nextID
        nextID += 1
        if e.kind.isCommunication {
            for i in storage.indices.suffix(64) where storage[i].onAir {
                e.concurrent = true
                if !storage[i].concurrent { storage[i].concurrent = true; queue(storage[i]) }
            }
        }
        storage.append(e)
        trim()
        queue(e)
        onChange?()
        return e.id
    }

    /// Cambia una entrada en memoria. `persist`: también en disco (las métricas en vivo no lo necesitan). `notify`:
    /// avisar a la vista; las métricas en vivo se guardan sin redibujar la tabla (la duración en el aire se dibuja sola
    /// cada segundo), lo que evita recalcular la vista dos veces por segundo durante una recepción.
    public func update(_ id: Int64, persist: Bool = false, notify: Bool = true, _ f: (inout ActivityEvent) -> Void) {
        guard let i = storage.lastIndex(where: { $0.id == id }) else { return }
        f(&storage[i])
        if persist { queue(storage[i]) }
        if notify { onChange?() }
    }

    /// Cierra una entrada (fin y cambios finales) y la guarda.
    public func finish(_ id: Int64, end: Date = Date(), _ f: (inout ActivityEvent) -> Void = { _ in }) {
        guard let i = storage.lastIndex(where: { $0.id == id }) else { return }
        storage[i].end = end
        f(&storage[i])
        queue(storage[i])
        onChange?()
    }

    /// Recorta las más antiguas por tandas (holgura de un 10 %), para no desplazar el vector en cada inserción.
    private func trim() {
        if storage.count > cacheLimit + max(64, cacheLimit / 10) { storage.removeFirst(storage.count - cacheLimit) }
    }

    // MARK: persistencia

    private func queue(_ e: ActivityEvent) {
        guard store != nil else { return }
        pending[e.id] = e
        writesQueued += 1
        guard !flushScheduled else { return }
        flushScheduled = true
        let delay = flushDelay
        Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(Int(delay * 1000))) }
            self?.flush()
        }
    }

    private func flush() {
        flushScheduled = false
        guard let store, !pending.isEmpty else { return }
        let batch = pending.values.sorted { $0.id < $1.id }
        pending.removeAll()
        let n = batch.count
        io.async { [weak self] in
            store.save(batch)
            Task { @MainActor in self?.writesDone += n }
        }
    }

    /// Escribe lo pendiente y espera a que la cola de E/S termine (cierre de la app y pruebas).
    public func flushNow() async {
        flush()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in io.async { cont.resume() } }
    }

    /// Cierre de la app: escribe lo pendiente y espera (como mucho lo que tarde una transacción).
    public func flushBlocking() {
        flushScheduled = false
        guard let store else { return }
        let batch = pending.values.sorted { $0.id < $1.id }
        pending.removeAll()
        io.sync { store.save(batch) }     // la cola de E/S nunca espera al hilo principal: sin interbloqueo
    }

    /// Retención en disco (cola de E/S) y en memoria.
    public func prune(days: Int, maxRows: Int) {
        let cutoff = Date().addingTimeInterval(-Double(max(1, days)) * 86_400)
        storage.removeAll { $0.start < cutoff && !$0.onAir }
        trim()
        if let store { io.async { store.prune(days: days, maxRows: maxRows) } }
        onChange?()
    }

    /// Todas las filas guardadas que cumplen el filtro (para exportar), leídas en la cola de E/S.
    public func exportRows(_ filter: ActivityFilter, limit: Int = 500_000) async -> [ActivityEvent] {
        await flushNow()
        guard let store else { return filter.apply(entries, limit: limit) }
        let rows: [ActivityEvent] = await withCheckedContinuation { cont in
            io.async { cont.resume(returning: store.recent(limit: limit, kinds: filter.effectiveKinds)) }
        }
        return filter.apply(rows, limit: limit)
    }
}
