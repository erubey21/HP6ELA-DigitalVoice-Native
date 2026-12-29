// SPDX-License-Identifier: GPL-3.0-or-later
// Regresión del PTT por teclado. 0.4.3: barra espaciadora en DMR. 0.5.0 (sin armado manual): con un campo de texto
// activo la tecla escribe y nunca transmite; fuera de él, transmite si el PTT está disponible.
import DVAppState
import XCTest

final class PTTKeyPolicyTests: XCTestCase {
    private func act(match: Bool = true, down: Bool, repeatKey: Bool = false, armed: Bool, held: Bool = false, field: Bool = false) -> PTTKeyAction {
        PTTKeyPolicy.action(PTTKeyContext(matchesShortcut: match, isKeyDown: down, isRepeat: repeatKey, armed: armed, pttHeld: held, textFieldFocused: field))
    }

    func testAvailablePressesButNeverFromTextField() {
        XCTAssertEqual(act(down: true, armed: true), .press)
        XCTAssertEqual(act(down: true, armed: true, field: true), .passThrough, "0.5.0: escribir un espacio nunca transmite")
        XCTAssertEqual(act(down: false, armed: true, field: true), .passThrough)
    }

    func testReleaseAlwaysEndsHeldPTT() {
        XCTAssertEqual(act(down: false, armed: true, held: true), .release)
        XCTAssertEqual(act(down: false, armed: false, held: true), .release, "desarmado durante la TX: se suelta igualmente")
        XCTAssertEqual(act(down: false, armed: true, held: true, field: true), .release)
    }

    func testRepeatsAreSwallowedWhileArmed() {
        XCTAssertEqual(act(down: true, repeatKey: true, armed: true, held: true), .consume)
        XCTAssertEqual(act(down: true, repeatKey: true, armed: true, held: true, field: true), .consume, "durante la TX no se escriben espacios")
        XCTAssertEqual(act(down: true, repeatKey: true, armed: true, held: false), .consume)
    }

    func testNotArmedLeavesKeyAlone() {
        XCTAssertEqual(act(down: true, armed: false, field: true), .passThrough, "se puede escribir con la TX desarmada")
        XCTAssertEqual(act(down: true, armed: false), .notArmed, "sin campo activo: se informa del motivo")
        XCTAssertEqual(act(down: false, armed: false), .passThrough)
    }

    func testOtherKeysUntouched() {
        XCTAssertEqual(act(match: false, down: true, armed: true), .passThrough)
        XCTAssertEqual(act(match: false, down: false, armed: true, held: true), .passThrough)
    }
}
