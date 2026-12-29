// SPDX-License-Identifier: GPL-3.0-or-later
// Copiado de HP6ELA Digital Voice 0.4.0 (Sources/DigitalVoiceApp/MicCapture.swift, SHA-256
// 354344c26512aec857a471a2bfac7e5b11a07baa4c7fa59d3d2655b138e9e5fe). Cambios: pasa a ser público, la enumeración de
// dispositivos se trasladó a AudioDevices y TXAudioProcessor viene de este módulo (copia literal de la 0.4.0).
import AVFoundation
import CoreAudio
import os

/// Captura del microfono para TX (0.4.0). AVAudioEngine con el dispositivo elegido -> AVAudioConverter a 8 kHz
/// mono (filtro antialias del sistema) -> DVCore.TXAudioProcessor (ganancia, limitador y tramas de 160 muestras).
/// - El motor solo funciona mientras la TX esta armada o la prueba local de microfono esta activa.
/// - Las tramas se entregan en la cola de captura; los niveles se publican a 10 Hz (no a 50 Hz).
/// - Todo el control del motor va en una cola serie propia: nunca bloquea el hilo principal.
/// Entrega el bufer de entrada una sola vez por llamada a `convert` (el bloque se invoca en el mismo hilo).
private final class FeedOnce: @unchecked Sendable { var done = false }

public final class MicCapture: @unchecked Sendable {

    public typealias FrameHandler = @Sendable ([Int16]) -> Void
    public typealias LevelHandler = @Sendable (_ rmsDB: Double, _ peakDB: Double, _ limitedPct: Double, _ inputClip: Bool) -> Void

    private struct Shared {
        var proc = TXAudioProcessor(gainDB: 0, ceilingDBFS: -3)
        var onFrame: FrameHandler?
        var onLevel: LevelHandler?
        var frames = 0
        var lastClip = 0
    }

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let control = DispatchQueue(label: "net.hp6ela.digitalvoice.native.mic", qos: .userInitiated)
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "net.hp6ela.digitalvoice.native.public", category: "mic")
    private var engine: AVAudioEngine?          // solo en `control`
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8000, channels: 1, interleaved: false)!

    public init() {}

    public var gainDB: Double {
        get { shared.withLock { $0.proc.gainDB } }
        set { shared.withLock { $0.proc.gainDB = newValue } }
    }

    public func setHandlers(frame: FrameHandler?, level: LevelHandler?) {
        shared.withLock { $0.onFrame = frame; $0.onLevel = level }
    }

    /// Arranca la captura con el dispositivo (UID) indicado o el del sistema. `completion` informa del resultado.
    public func start(deviceUID: String?, completion: @escaping @Sendable (String?) -> Void) {
        control.async {
            if let e = self.engine, e.isRunning { completion(nil); return }
            let e = AVAudioEngine()
            if let uid = deviceUID, let dev = AudioDevices.device(uid: uid, input: true),
               let unit = e.inputNode.audioUnit {
                var id = dev.id
                let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                if st != noErr { self.log.error("no se pudo elegir el microfono: \(st)") }
            }
            let inFmt = e.inputNode.outputFormat(forBus: 0)
            guard inFmt.sampleRate > 0, inFmt.channelCount > 0,
                  let conv = AVAudioConverter(from: inFmt, to: self.outFormat) else {
                completion("el dispositivo de entrada no ofrece un formato utilizable")
                return
            }
            conv.downmix = true
            self.converter = conv
            self.shared.withLock { $0.proc.reset() }
            self.installTap(on: e, format: inFmt)
            do {
                e.prepare()
                try e.start()
                self.engine = e
                completion(nil)
            } catch {
                e.inputNode.removeTap(onBus: 0)
                completion("no se pudo abrir el microfono: \(error.localizedDescription)")
            }
        }
    }

    /// Fuera del cierre de `control.async`: la captura débil del bloque de audio no choca con la captura fuerte del
    /// cierre externo (advertencia ImplicitStrongCapture de Swift 6.4) y no hay ciclo de retención motor → tap → self.
    private func installTap(on e: AVAudioEngine, format: AVAudioFormat) {
        e.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            self?.ingest(buf)
        }
    }

    public func stop() {
        control.async {
            guard let e = self.engine else { return }
            e.inputNode.removeTap(onBus: 0)
            e.stop()
            self.engine = nil
            self.converter = nil
        }
        shared.withLock { $0.proc.reset() }
    }

    /// Hilo de audio de Core Audio: conversion a 8 kHz y procesado. Sin reservas en el hilo principal.
    private func ingest(_ buf: AVAudioPCMBuffer) {
        guard let conv = converter else { return }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 8000 / buf.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        let once = FeedOnce()
        var err: NSError?
        let st = conv.convert(to: out, error: &err) { _, status in
            if once.done { status.pointee = .noDataNow; return nil }
            once.done = true
            status.pointee = .haveData
            return buf
        }
        guard st != .error, let ch = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let x = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        let (frames, handler, level, meter) = shared.withLock { s -> ([[Int16]], FrameHandler?, LevelHandler?, (Double, Double, Double, Bool)?) in
            let f = s.proc.process(x)
            s.frames += f.count
            var m: (Double, Double, Double, Bool)?
            if s.frames >= 5 {
                s.frames = 0
                let clip = s.proc.inputClipFrames > s.lastClip
                s.lastClip = s.proc.inputClipFrames
                m = (s.proc.lastRMSDB, s.proc.lastPeakDB, s.proc.limitedPercent, clip)
            }
            return (f, s.onFrame, s.onLevel, m)
        }
        if let handler { for f in frames { handler(f) } }
        if let level, let m = meter { level(m.0, m.1, m.2, m.3) }
    }

    /// Permiso de microfono (TCC). Sin el, macOS entrega silencio: se comprueba antes de armar la TX.
    /// Estado actual del permiso sin preguntar.
    public static var permissionGranted: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    public static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}
