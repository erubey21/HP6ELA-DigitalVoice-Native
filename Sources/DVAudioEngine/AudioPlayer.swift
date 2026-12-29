// SPDX-License-Identifier: GPL-3.0-or-later
// Reproducción RX a 8 kHz mono. Adaptado de HP6ELA Digital Voice 0.4.0 (Sources/DigitalVoiceApp/AudioOutput.swift,
// SHA-256 eee2244e5600b86be3684883dd7370836e879ff2cac2e2bf518155321399bb44): mismo motor (AVAudioSourceNode →
// mezclador, que remuestrea al dispositivo), misma cola de control y mismo cerrojo breve en el hilo de audio.
// Cambios: el reordenamiento y la ocultación de pérdidas los hace el JitterBuffer del backend, así que aquí basta una
// cola FIFO acotada; el dispositivo de salida se elige por UID; el nivel se calcula al encolar.
import AVFoundation
import CoreAudio
import os

public final class AudioPlayer: @unchecked Sendable {
    public static let sampleRate: Double = 8000
    /// Tope de cola: 400 ms. Si la red entrega en ráfagas, se descarta lo más antiguo en vez de acumular retardo.
    public static let maxQueued = 3200

    private struct State {
        var fifo: [Float] = []
        var head = 0
        var volume: Float = 0.8
        var muted = false
        var duck = false          // TX propia: la recepción no suena (protección contra realimentación)
        var monitoring = false    // prueba local de micrófono
        var dropped = 0
        var underruns = 0
        var wasPlaying = false
        var queued: Int { fifo.count - head }
        mutating func clear() { fifo.removeAll(keepingCapacity: true); head = 0 }
        mutating func push(_ x: [Float]) {
            if head > 4096 { fifo.removeFirst(head); head = 0 }
            fifo.append(contentsOf: x)
            let over = queued - AudioPlayer.maxQueued
            if over > 0 { head += over; dropped += over }
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let control = DispatchQueue(label: "net.hp6ela.digitalvoice.native.audio", qos: .userInitiated)
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "net.hp6ela.digitalvoice.native.public", category: "audio")
    private var engine: AVAudioEngine?          // solo en `control`
    private var wantRunning = false
    private var deviceUID: String?
    private var configObserver: NSObjectProtocol?

    public init() {}

    deinit { if let o = configObserver { NotificationCenter.default.removeObserver(o) } }

    public var volume: Float {
        get { state.withLock { $0.volume } }
        set { state.withLock { $0.volume = max(0, min(1, newValue)) } }
    }
    public var muted: Bool {
        get { state.withLock { $0.muted } }
        set { state.withLock { s in s.muted = newValue; if newValue { s.clear() } } }
    }
    public var duck: Bool {
        get { state.withLock { $0.duck } }
        set { state.withLock { s in s.duck = newValue; if newValue { s.clear() } } }
    }
    public var monitoring: Bool {
        get { state.withLock { $0.monitoring } }
        set { state.withLock { s in s.monitoring = newValue; s.clear() } }
    }
    public var queuedMilliseconds: Int { state.withLock { $0.queued } / 8 }
    public var counters: (dropped: Int, underruns: Int) { state.withLock { ($0.dropped, $0.underruns) } }

    /// Encola PCM recibido (cualquier hilo). Devuelve (RMS, pico) en dBFS de la trama, o nil si no se reproduce.
    @discardableResult
    public func enqueue(_ pcm: [Int16]) -> (rmsDB: Double, peakDB: Double)? {
        let x = pcm.map { Float($0) / 32768 }
        let accepted = state.withLock { s -> Bool in
            guard !s.muted, !s.duck, !s.monitoring else { return false }
            s.push(x); return true
        }
        return accepted ? Self.levels(x) : nil
    }

    /// Prueba local de micrófono: reproduce la señal acondicionada que se transmitiría.
    public func enqueueMonitor(_ pcm: [Int16]) {
        let x = pcm.map { Float($0) / 32768 }
        state.withLock { s in if s.monitoring && !s.muted { s.push(x) } }
    }

    public func flush() { state.withLock { $0.clear() } }

    static func levels(_ x: [Float]) -> (Double, Double) {
        var sum: Float = 0, pk: Float = 0
        for v in x { sum += v * v; pk = max(pk, abs(v)) }
        let rms = x.isEmpty ? 0 : (sum / Float(x.count)).squareRoot()
        return (rms <= 1e-6 ? -120 : 20 * log10(Double(rms)), pk <= 1e-6 ? -120 : 20 * log10(Double(pk)))
    }

    // MARK: motor (cola `control`)

    public func start(deviceUID uid: String?) {
        control.async {
            self.wantRunning = true
            self.deviceUID = uid
            let e = self.makeEngineIfNeeded()
            if !e.isRunning {
                self.applyDevice(uid, on: e)
                do { e.prepare(); try e.start() } catch {
                    self.log.error("no se pudo iniciar el audio: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    public func stop() {
        control.async { self.wantRunning = false; self.engine?.stop() }
        flush()
    }

    /// Cambia la salida (nil = predeterminada del sistema). Se aplica de inmediato si el motor existe.
    public func setOutputDevice(uid: String?) {
        control.async {
            self.deviceUID = uid
            guard let e = self.engine else { return }
            let running = e.isRunning
            e.stop()
            self.applyDevice(uid, on: e)
            if running { try? e.start() }
        }
    }

    private func makeEngineIfNeeded() -> AVAudioEngine {
        if let e = engine { return e }
        let e = AVAudioEngine()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)!
        let src = AVAudioSourceNode(format: fmt) { [weak self] _, _, frameCount, abl -> OSStatus in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard let out = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.state.withLockUnchecked { s in          // hilo de audio: solo copia, sin reservas
                let n = Int(frameCount)
                let avail = s.queued
                let g = s.volume
                if avail == 0 && s.wasPlaying { s.underruns += 1 }
                s.wasPlaying = avail > 0
                for i in 0..<n {
                    if i < avail { out[i] = s.fifo[s.head + i] * g } else { out[i] = 0 }
                }
                s.head += min(n, avail)
            }
            return noErr
        }
        e.attach(src)
        e.connect(src, to: e.mainMixerNode, format: fmt)
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e,
                                                                queue: nil) { [weak self] _ in
            guard let self else { return }
            self.control.async {                         // cambio de dispositivo del sistema: reinicio si debía sonar
                guard self.wantRunning, let e = self.engine, !e.isRunning else { return }
                self.log.info("cambio de configuración de audio: reiniciando")
                self.applyDevice(self.deviceUID, on: e)
                try? e.start()
            }
        }
        engine = e
        return e
    }

    /// Solo en `control`, con el motor detenido. Si el UID ya no existe se usa la salida del sistema.
    private func applyDevice(_ uid: String?, on e: AVAudioEngine) {
        guard let uid, let dev = AudioDevices.device(uid: uid, input: false), let unit = e.outputNode.audioUnit else { return }
        var id = dev.id
        let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                      &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        if st != noErr { log.error("no se pudo cambiar la salida: \(st)") }
    }
}
