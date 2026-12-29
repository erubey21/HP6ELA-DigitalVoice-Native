// SPDX-License-Identifier: GPL-3.0-or-later
// Decisión del PTT por teclado (0.4.3), separada de AppKit para probarla con XCTest.
//
// Defectos de 0.4.2 que corrige:
//   1. El monitor de teclado solo actuaba si estaba armada la TX de M17 (`model.armed`); en DMR el armado es
//      `model.dmr.armed`, así que la barra espaciadora no transmitía nunca en DMR.
//   2. Con un campo de texto activo (por ejemplo «TG o ID» después de escribir un TG), la tecla se entregaba al
//      campo: escribía un espacio y no transmitía.
// Regla (0.5.0, sin armado manual): `armed` significa ahora «el PTT está disponible» (sesión conectada, destino y sin
// «Solo recepción»). Con un campo de texto activo la tecla SIEMPRE escribe y nunca transmite (para no transmitir al
// teclear un espacio); al salir del campo (Intro, Esc o clic fuera) vuelve a ser PTT. Si el PTT ya estaba pulsado, soltar
// la tecla siempre termina la TX. Las autorrepeticiones no reinician el PTT.
public enum PTTKeyAction: Equatable, Sendable {
    case press            // iniciar PTT (consumir la tecla)
    case release          // soltar PTT (consumir la tecla)
    case consume          // tragar la tecla sin hacer nada (autorrepetición o suelta sin PTT activo estando armada)
    case passThrough      // no es asunto del PTT
    case notArmed         // dejar pasar la tecla e informar del motivo por el que el PTT no está disponible
}

public struct PTTKeyContext: Equatable, Sendable {
    public var matchesShortcut: Bool
    public var isKeyDown: Bool
    public var isRepeat: Bool
    public var armed: Bool
    public var pttHeld: Bool
    public var textFieldFocused: Bool

    public init(matchesShortcut: Bool, isKeyDown: Bool, isRepeat: Bool = false, armed: Bool, pttHeld: Bool, textFieldFocused: Bool) {
        self.matchesShortcut = matchesShortcut; self.isKeyDown = isKeyDown; self.isRepeat = isRepeat
        self.armed = armed; self.pttHeld = pttHeld; self.textFieldFocused = textFieldFocused
    }
}

public enum PTTKeyPolicy {
    public static func action(_ c: PTTKeyContext) -> PTTKeyAction {
        guard c.matchesShortcut else { return .passThrough }
        if !c.isKeyDown {
            if c.pttHeld { return .release }               // soltar siempre, aunque el PTT haya dejado de estar disponible
            return (c.armed && !c.textFieldFocused) ? .consume : .passThrough
        }
        if c.pttHeld { return .consume }                   // autorrepetición durante la TX
        if c.textFieldFocused { return .passThrough }      // escribiendo: nunca transmite
        if c.isRepeat { return c.armed ? .consume : .passThrough }
        return c.armed ? .press : .notArmed
    }
}
