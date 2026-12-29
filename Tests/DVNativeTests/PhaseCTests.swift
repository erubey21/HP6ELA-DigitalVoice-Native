// SPDX-License-Identifier: GPL-3.0-or-later
// Pruebas de la fase C (0.3.0): motor común de vocoders desde Swift, agrupación de Gateway Activity, detector de
// enlace inestable y antirrebote de la reconexión por cambio de red. Deterministas y sin red.
import Foundation
import XCTest
@testable import DVActivity
@testable import DVBackend
@testable import DVVocoder

final class VocoderEngineTests: XCTestCase {
    /// Voz sintética: armónicos con F0 variable y envolvente silábica.
    static func voice(frames: Int, gain: Double = 6000) -> [[Int16]] {
        var ph = 0.0
        return (0..<frames).map { f in
            (0..<160).map { i in
                let t = Double(f * 160 + i) / 8000
                ph += 2 * Double.pi * (110 + 50 * sin(2 * Double.pi * 0.6 * t)) / 8000
                var s = 0.0
                for h in 1...14 { s += sin(Double(h) * ph) / Double(h) }
                return Int16(max(-32768, min(32767, gain * (0.55 + 0.45 * sin(2 * Double.pi * 2.5 * t)) * s)))
            }
        }
    }

    func testSizesForEveryKind() {
        XCTAssertEqual(VocoderKind.dstar2400.parameterBytes, 7)
        XCTAssertEqual(VocoderKind.ambe2450.fecBytes, 9)
        XCTAssertEqual(VocoderKind.imbe4400.parameterBytes, 11)
        XCTAssertEqual(VocoderKind.imbe4400.fecBytes, 18)
        XCTAssertEqual(VocoderKind.samplesPerFrame, 160)
        XCTAssertNil(VocoderEncoder(kind: .ambe2450)?.encode([Int16](repeating: 0, count: 100)), "tamaño de trama incorrecto")
    }

    func testCleanRoundTripHasNoErrorsAndNeverExceedsCeiling() throws {
        let frames = Self.voice(frames: 100)
        for kind in VocoderKind.allCases {
            let enc = try XCTUnwrap(VocoderEncoder(kind: kind)), dec = try XCTUnwrap(VocoderDecoder(kind: kind))
            var errors = 0, peak: Int16 = 0
            for f in frames {
                let e = try XCTUnwrap(enc.encode(f))
                XCTAssertEqual(e.fec.count, kind.fecBytes)
                let d = try XCTUnwrap(dec.decode(fec: e.fec))
                errors += d.info.errors
                peak = max(peak, d.pcm.map { $0 == .min ? Int16.max : abs($0) }.max() ?? 0)
            }
            XCTAssertEqual(errors, 0, kind.name)
            XCTAssertLessThanOrEqual(peak, VocoderEngine.outputCeiling, kind.name)
            XCTAssertEqual(dec.stats.frames, 100)
            XCTAssertGreaterThan(peak, 1000, "\(kind.name): la salida debe tener voz")
        }
    }

    func testIndependentStreamsDoNotShareState() throws {
        let a = Self.voice(frames: 60), b = Self.voice(frames: 60, gain: 2500).reversed().map { $0 }
        let ea = try XCTUnwrap(VocoderEncoder(kind: .ambe2450)), eb = try XCTUnwrap(VocoderEncoder(kind: .ambe2450))
        let fa = a.compactMap { ea.encode($0)?.fec }, fb = b.compactMap { eb.encode($0)?.fec }
        let alone = try XCTUnwrap(VocoderDecoder(kind: .ambe2450))
        let mixA = try XCTUnwrap(VocoderDecoder(kind: .ambe2450)), mixB = try XCTUnwrap(VocoderDecoder(kind: .ambe2450))
        for i in 0..<60 {
            let x = try XCTUnwrap(alone.decode(fec: fa[i])).pcm
            _ = mixB.decode(fec: fb[i])                       // otro flujo intercalado
            XCTAssertEqual(try XCTUnwrap(mixA.decode(fec: fa[i])).pcm, x, "trama \(i)")
        }
    }

    func testCorruptedFramesAndPacketLossAreHandled() throws {
        let frames = Self.voice(frames: 80, gain: 40000)   // entrada saturada
        let enc = try XCTUnwrap(VocoderEncoder(kind: .imbe4400)), dec = try XCTUnwrap(VocoderDecoder(kind: .imbe4400))
        var seed: UInt32 = 12345                         // generador fijo: prueba determinista
        for (i, f) in frames.enumerated() {
            var fec = try XCTUnwrap(enc.encode(f)).fec
            if (30..<50).contains(i) { for j in fec.indices { seed = seed &* 1_103_515_245 &+ 12_345; fec[j] ^= UInt8(truncatingIfNeeded: seed >> 16) } }
            let d = try XCTUnwrap(dec.decode(fec: fec))
            XCTAssertLessThanOrEqual(d.pcm.map { $0 == .min ? Int16.max : abs($0) }.max() ?? 0, VocoderEngine.outputCeiling)
        }
        var muted = 0
        for _ in 0..<20 { muted += try XCTUnwrap(dec.conceal()).info.muted ? 1 : 0 }
        let s = dec.stats
        XCTAssertGreaterThan(enc.stats.inputClipped, 0)
        XCTAssertGreaterThan(s.fecErrors, 0)
        XCTAssertEqual(s.concealed, 20)
        XCTAssertGreaterThan(muted, 0, "tras el máximo de repeticiones solo debe quedar ruido de confort")
    }

    func testBenchmarkIsRealTime() throws {
        for kind in VocoderKind.allCases {
            let b = try XCTUnwrap(VocoderEngine.benchmark(kind, frames: 100))
            XCTAssertGreaterThan(b.encodeAverageMs, 0)
            XCTAssertLessThan(b.realTimeLoad, 0.5, "\(kind.name) debe ir muy por debajo del tiempo real")
        }
        let m = ProcessMetrics.snapshot()
        XCTAssertGreaterThan(m.residentMB, 1)
    }
}

final class ActivityGroupingTests: XCTestCase {
    func testSectionsSplitCommunicationsFromTechnicalEvents() {
        XCTAssertEqual(ActivitySection.communications.kinds, Set<ActivityEvent.Kind>([.voice, .ownTX]))
        XCTAssertEqual(ActivitySection.technical.kinds?.contains(.link), true)
        XCTAssertEqual(ActivitySection.technical.kinds?.contains(.voice), false)
        XCTAssertNil(ActivitySection.all.kinds)
    }

    func testCoalescerGroupsRepeatedTechnicalEventsOnly() {
        var c = ActivityCoalescer(window: 600)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(c.decide(kind: .link, status: "Conectando", destination: "M17-002 A", at: t0), .insert)
        c.inserted(id: 7, kind: .link, status: "Conectando", destination: "M17-002 A", at: t0)
        guard case .update(let id, let status, let n) = c.decide(kind: .link, status: "Conectando", destination: "M17-002 A", at: t0 + 30) else {
            return XCTFail("debía agruparse")
        }
        XCTAssertEqual(id, 7); XCTAssertEqual(n, 2); XCTAssertTrue(status.hasPrefix("Conectando (×2"))
        XCTAssertEqual(c.decide(kind: .link, status: "Conectando", destination: "M17-199 A", at: t0 + 31), .insert, "otro destino")
        XCTAssertEqual(c.decide(kind: .link, status: "Conectando", destination: "M17-002 A", at: t0 + 2000), .insert, "fuera de ventana")
        XCTAssertEqual(c.decide(kind: .voice, status: "en curso", destination: "x", at: t0), .insert, "la voz nunca se agrupa")
    }

    func testFlapDetectorFiresOnceAtThreshold() {
        var f = LinkFlapDetector(threshold: 3, window: 300)
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertNil(f.noteDrop(at: t)); XCTAssertNil(f.noteDrop(at: t + 60))
        XCTAssertEqual(f.noteDrop(at: t + 120), 3)
        XCTAssertNil(f.noteDrop(at: t + 130), "solo avisa al alcanzar el umbral")
        f.reset(); XCTAssertEqual(f.recentDrops, 0)
    }

    func testPathGateIgnoresBriefBouncesAndRateLimits() {
        var g = PathReconnectGate(minDown: 2, minInterval: 10)
        XCTAssertFalse(g.update(satisfied: true, at: 0, wantConnected: true, waitingRetry: true), "sin caída previa")
        XCTAssertFalse(g.update(satisfied: false, at: 1, wantConnected: true, waitingRetry: true))
        XCTAssertFalse(g.update(satisfied: true, at: 1.2, wantConnected: true, waitingRetry: true), "rebote de 0,2 s")
        XCTAssertFalse(g.update(satisfied: false, at: 5, wantConnected: true, waitingRetry: true))
        XCTAssertTrue(g.update(satisfied: true, at: 8, wantConnected: true, waitingRetry: true), "caída real de 3 s")
        XCTAssertFalse(g.update(satisfied: false, at: 9, wantConnected: true, waitingRetry: true))
        XCTAssertFalse(g.update(satisfied: true, at: 12, wantConnected: true, waitingRetry: true), "menos de 10 s desde la anterior")
        XCTAssertFalse(g.update(satisfied: false, at: 30, wantConnected: true, waitingRetry: false))
        XCTAssertFalse(g.update(satisfied: true, at: 40, wantConnected: true, waitingRetry: false), "enlazado: no se toca")
    }
}
