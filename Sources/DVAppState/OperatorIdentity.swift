// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Operator identity rules of the public edition (0.9.0-rc4). The app ships with no callsign, DMR ID or NXDN ID: each
/// mode asks only for what it needs, and TX stays blocked while that is missing. Credentials are never part of this
/// identity: each network keeps its own in the macOS keychain.
public enum OperatorIdentity {
    /// Amateur callsign as the modes accept it: 3–10 characters, letters and digits, at least one of each.
    public static func isValidCallsign(_ raw: String) -> Bool {
        let c = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard (3...10).contains(c.count), c.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        return c.contains(where: \.isLetter) && c.contains(where: \.isNumber)
    }

    public static func isValidDMRID(_ id: UInt32) -> Bool { (1_000_000...9_999_999).contains(id) }
    public static func isValidNXDNID(_ id: Int) -> Bool { (1...65519).contains(id) }

    /// TX blockers caused by missing operator data for `mode` (one of NetworkModes.all). Empty when the mode can transmit
    /// as far as identity goes; the other conditions (link, «Solo recepción», microphone…) are checked separately.
    public static func missing(mode: String, callsign: String, dmrID: UInt32 = 0, nxdnID: Int = 0, p25ID: Int = 0) -> [String] {
        var b: [String] = []
        if !isValidCallsign(callsign) { b.append("falta el indicativo del operador (Ajustes → Identidad)") }
        switch mode {
        case "DMR": if !isValidDMRID(dmrID) { b.append("falta el DMR ID del perfil DMR") }
        case "NXDN": if !isValidNXDNID(nxdnID) { b.append("falta el NXDN ID (Ajustes → Identidad)") }
        case "P25": if p25ID <= 0 { b.append("falta el ID P25 o el DMR ID") }
        default: break
        }
        return b
    }

    /// The first-launch window is shown until the operator saves a valid callsign or chooses «Más tarde».
    public static func needsOnboarding(callsign: String, completed: Bool) -> Bool { !completed && !isValidCallsign(callsign) }
}

/// Public links of the project. Donations are voluntary and unlock nothing: the app opens the official PayPal page in
/// the browser; there are no payments inside the app.
public enum ProjectLinks {
    public static let donation = URL(string: "https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD")!
    public static let supportEmail = "erubey21@hotmail.com"
    public static let supportMail = URL(string: "mailto:erubey21@hotmail.com?subject=HP6ELA%20Digital%20Voice%20Native")!
    public static let author = "Erubey L. Agudo Arenas (HP6ELA), Panamá"
}
