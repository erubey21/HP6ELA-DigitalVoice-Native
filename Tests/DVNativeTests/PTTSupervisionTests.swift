// SPDX-License-Identifier: GPL-3.0-or-later
import DVAudioEngine
import DVBackend
import DVLocalBackend
import XCTest

/// 0.5.3: regressions for the M17 PTT lock (separate LSTN preference) and for the shared TOT supervision.
final class PTTSupervisionTests: XCTestCase {

    // MARK: M17 connection mode follows «Solo recepción»

    func testM17LinkModeFollowsReceiveOnly() {
        XCTAssertFalse(M17LinkMode.listenOnly(receiveOnly: false), "PTT available: M17 must connect in CONN mode")
        XCTAssertTrue(M17LinkMode.listenOnly(receiveOnly: true), "«Solo recepción»: M17 connects in LSTN mode")
    }

    func testM17ReconnectOnlyWhenModeMismatches() {
        // A link made in LSTN by an old build must be re-established in CONN once «Solo recepción» is off.
        XCTAssertTrue(M17LinkMode.needsReconnect(connectedListenOnly: true, receiveOnly: false, linkActiveOrWanted: true))
        XCTAssertTrue(M17LinkMode.needsReconnect(connectedListenOnly: false, receiveOnly: true, linkActiveOrWanted: true))
        XCTAssertFalse(M17LinkMode.needsReconnect(connectedListenOnly: false, receiveOnly: false, linkActiveOrWanted: true))
        XCTAssertFalse(M17LinkMode.needsReconnect(connectedListenOnly: true, receiveOnly: true, linkActiveOrWanted: true))
        // No link and none wanted: never connect on our own.
        XCTAssertFalse(M17LinkMode.needsReconnect(connectedListenOnly: true, receiveOnly: false, linkActiveOrWanted: false))
        XCTAssertFalse(M17LinkMode.needsReconnect(connectedListenOnly: nil, receiveOnly: false, linkActiveOrWanted: true))
    }

    /// The exact gate the M17 PTT uses, built the way AppModel builds it with «Solo recepción» off and a public reflector.
    func testM17PublicReflectorPTTAllowedWithoutManualAuthorization() {
        let receiveOnly = false
        let input = TXGateInput(armed: true, link: .linked, listenOnly: M17LinkMode.listenOnly(receiveOnly: receiveOnly),
                                isLabHost: M17TXPolicy.isLabHost("m17-199.example.org"),
                                labTXEnabled: !receiveOnly, publicTXAuthorized: !receiveOnly,
                                micPermission: true, receiving: false, transmitting: false)
        XCTAssertEqual(TXGate.blockers(input), [], "no AUTORIZO-TX, no manual arming, no LSTN with «Solo recepción» off")
        let policy = M17TXPolicy(allowLabHosts: !receiveOnly, authorizedPublicTX: !receiveOnly, codec: 3200, totSeconds: 180)
        XCTAssertNil(policy.decision(host: "m17-199.example.org"))
    }

    func testM17ReceiveOnlyStillBlocksPTT() {
        let receiveOnly = true
        let input = TXGateInput(armed: false, link: .linked, listenOnly: M17LinkMode.listenOnly(receiveOnly: receiveOnly),
                                isLabHost: false, labTXEnabled: !receiveOnly, publicTXAuthorized: !receiveOnly,
                                micPermission: true, receiving: false, transmitting: false)
        XCTAssertFalse(TXGate.allowed(input))
        XCTAssertNotNil(M17TXPolicy(allowLabHosts: false, authorizedPublicTX: false).decision(host: "m17-199.example.org"))
    }

    // MARK: TOT supervision

    func testTOTWarningFiresOnceTenSecondsBeforeLimit() {
        var s = TXSupervisor()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        s.txBegan(at: t0)
        XCTAssertFalse(s.pollWarning(maxSeconds: 60, now: t0.addingTimeInterval(49)))
        XCTAssertTrue(s.pollWarning(maxSeconds: 60, now: t0.addingTimeInterval(50)))
        XCTAssertFalse(s.pollWarning(maxSeconds: 60, now: t0.addingTimeInterval(55)), "only one warning per transmission")
        s.txEnded(byTOT: false, pttStillHeld: false)
        XCTAssertFalse(s.pollWarning(maxSeconds: 60, now: t0.addingTimeInterval(56)), "no warning without TX")
        s.txBegan(at: t0.addingTimeInterval(100))
        XCTAssertTrue(s.pollWarning(maxSeconds: 30, now: t0.addingTimeInterval(121)), "a new transmission re-arms the warning")
    }

    func testReleaseRequiredAfterTOTCutOff() {
        var s = TXSupervisor()
        s.txBegan(at: Date())
        s.txEnded(byTOT: true, pttStillHeld: true)
        XCTAssertEqual(s.blocker, TXSupervisor.releaseBlocker)
        s.pttReleased()
        XCTAssertNil(s.blocker)
    }

    func testNoReleaseObligationForNormalEndOrTOTAfterRelease() {
        var s = TXSupervisor()
        s.txBegan(at: Date()); s.txEnded(byTOT: false, pttStillHeld: false)
        XCTAssertNil(s.blocker)
        s.txBegan(at: Date()); s.txEnded(byTOT: true, pttStillHeld: false)
        XCTAssertNil(s.blocker)
        s.txBegan(at: Date()); s.txEnded(byTOT: false, pttStillHeld: true)   // link loss etc.: no TOT rule
        XCTAssertNil(s.blocker)
    }

    func testTOTReasonMatchesSessionStrings() {
        XCTAssertTrue(TXSupervisor.isTOTReason("TOT 180 s"))
        XCTAssertFalse(TXSupervisor.isTOTReason("PTT soltado"))
        XCTAssertFalse(TXSupervisor.isTOTReason("enlace perdido"))
    }
}
