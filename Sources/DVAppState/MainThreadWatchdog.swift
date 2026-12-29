// SPDX-License-Identifier: GPL-3.0-or-later
// Vigilante del hilo principal (0.4.2) para la prueba de arranque.
//
// En 0.4.1 el script solo veía «la app no se cerró en 25 s» y smoke.log vacío (salida con búfer, perdida al matar el
// proceso). Este vigilante, en un hilo propio, envía un latido a la cola principal cada `interval` segundos. Si el
// latido no vuelve en `threshold` segundos, informa una vez por bloqueo con la etapa en curso. Así el informe distingue:
//   - hilo principal sin respuesta (bloqueo o bucle activo): marca SMOKE-HILO-PRINCIPAL-SIN-RESPUESTA;
//   - prueba terminada (SMOKE-OK) pero proceso que no sale: servicios o tareas pendientes en el cierre.
// No termina el proceso: el script conserva su límite y toma la muestra con `sample` para el diagnóstico.
import Dispatch
import Foundation

public final class MainThreadWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "hp6ela.watchdog", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let threshold: TimeInterval
    private let interval: TimeInterval
    private let report: @Sendable (_ seconds: TimeInterval, _ stage: String) -> Void
    private var pendingSince: Date?
    private var reportedThisStall = false
    private var stage = "inicio"
    private var stalls = 0
    private var beats = 0

    public init(threshold: TimeInterval, interval: TimeInterval = 0.25,
                report: @escaping @Sendable (_ seconds: TimeInterval, _ stage: String) -> Void) {
        self.threshold = threshold
        self.interval = interval
        self.report = report
    }

    public func setStage(_ s: String) { lock.withLock { stage = s } }
    public var stallsDetected: Int { lock.withLock { stalls } }
    public var beatsReceived: Int { lock.withLock { beats } }

    public func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in self?.tick() }
        lock.withLock { timer = t }
        t.resume()
    }

    public func stop() {
        let t = lock.withLock { () -> DispatchSourceTimer? in let x = timer; timer = nil; return x }
        t?.cancel()
    }

    private func tick() {
        let now = Date()
        var fire: (TimeInterval, String)?
        var send = false
        lock.withLock {
            if let since = pendingSince {
                let waited = now.timeIntervalSince(since)
                if waited >= threshold && !reportedThisStall {
                    reportedThisStall = true
                    stalls += 1
                    fire = (waited, stage)
                }
            } else {
                pendingSince = now
                send = true
            }
        }
        if let f = fire { report(f.0, f.1) }
        if send {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    self.pendingSince = nil
                    self.reportedThisStall = false
                    self.beats += 1
                }
            }
        }
    }
}
