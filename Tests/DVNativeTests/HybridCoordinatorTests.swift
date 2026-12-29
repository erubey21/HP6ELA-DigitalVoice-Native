// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import DVBackend

final class HybridCoordinatorTests: XCTestCase {
    func testDefaultIsRemote() {
        let c = HybridCoordinator(policy: HybridPolicy())
        for p in DVProtocol.allCases { XCTAssertEqual(c.policy.backend(for: p), .remote) }
    }
    func testReassignNeedsConfirmationAndNoSession() {
        var c = HybridCoordinator(policy: HybridPolicy())
        XCTAssertNotEqual(c.reassign(.m17, to: .autonomous, userConfirmed: false), .allowed)
        XCTAssertEqual(c.openSession(.m17), .allowed)
        XCTAssertNotEqual(c.reassign(.m17, to: .autonomous, userConfirmed: true), .allowed)
        c.closeSession(.m17)
        XCTAssertEqual(c.reassign(.m17, to: .autonomous, userConfirmed: true), .allowed)
        XCTAssertEqual(c.policy.backend(for: .m17), .autonomous)
    }
    func testNoDuplicateFamilySessions() {
        var c = HybridCoordinator(policy: HybridPolicy(assignment: [.ysfDN: .autonomous]))
        XCTAssertEqual(c.openSession(.ysfDN), .allowed)
        XCTAssertNotEqual(c.openSession(.ysfVW), .allowed)     // misma familia YSF
        XCTAssertNotEqual(c.openSession(.fcs), .allowed)
        XCTAssertEqual(c.openSession(.dmr), .allowed)
    }
    func testExclusiveTXAndAuthorization() {
        var c = HybridCoordinator(policy: HybridPolicy(assignment: [.m17: .autonomous]))
        _ = c.openSession(.m17); _ = c.openSession(.dmr)
        XCTAssertNotEqual(c.requestTX(.m17, authorized: false), .allowed)
        XCTAssertEqual(c.requestTX(.m17, authorized: true), .allowed)
        XCTAssertNotEqual(c.requestTX(.dmr, authorized: true), .allowed)
        XCTAssertNotEqual(c.reassign(.nxdn, to: .autonomous, userConfirmed: true), .allowed)  // nada cambia durante TX
        c.endTX(.m17)
        XCTAssertEqual(c.requestTX(.dmr, authorized: true), .allowed)
    }
    func testUnavailableBackendDenied() {
        var c = HybridCoordinator(policy: HybridPolicy())
        c.available[.dstarREF] = [.remote]
        XCTAssertNotEqual(c.reassign(.dstarREF, to: .autonomous, userConfirmed: true), .allowed)
    }
    func testTargetCodableRoundTrip() throws {
        let t = DVTarget(host: "127.0.0.1", port: 17000, reflector: "M17-HPL", module: "C", listenOnly: true, destinationOverride: "#PARROT")
        let d = try JSONDecoder().decode(DVTarget.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(d, t); XCTAssertEqual(d.transmitDestination, "#PARROT")
    }
}
