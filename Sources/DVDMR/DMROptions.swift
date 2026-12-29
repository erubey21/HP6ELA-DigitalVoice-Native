// SPDX-License-Identifier: GPL-3.0-or-later
// Opciones DMR del cliente (calculadora) y perfiles de master. Modelo puro: sin AppKit ni UIKit (reutilizable en iOS).
//
// Reglas de ADN Systems 7141 (HP3ICC) y del código de ADN DMR Peer Server 2.7.1 (subscription_table.py,
// report/payloads.py, self_service_bridge.py):
//  - PASS solo habilita SelfService, va sola y es la contraseña del master; el servidor ignora las listas estáticas si
//    PASS aparece junto a otras opciones y exige ≥ 6 caracteres.
//  - Enviar opciones locales borra en el servidor la contraseña del autoservicio (solo queda el acceso por IP).
//  - TS1/TS2: listas de TG separadas por comas. El servidor descarta como estáticos 0–5, 9 y 9990–9999. Una lista vacía,
//    «0» o la clave omitida no aportan TG estáticos de este cliente (en 2.7.1 los tres casos son equivalentes; la
//    calculadora web genera «0» para listas vacías y aquí se hace igual).
//  - TIMER: minutos; 0 = sin caducidad (35791394 min en el código). SINGLE y VOICE: 0/1. LANG: carpeta de audio del
//    servidor (es_ES, en_GB, en_US…); el servidor 7141 ofrece español e inglés (HP3ICC) — el código exacto del inglés en
//    7141 está por confirmar.
//  - Simplex: solo TS2 (calculadora ADN). Dúplex: TS1 y TS2.
import Foundation

public enum DMROptionsMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case selfService, local, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .selfService: return "ADN SelfService (PASS)"
        case .local: return "Gestión local (Options)"
        case .none: return "Sin opciones"
        }
    }
}

public enum DMRRadioMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case simplex, duplex
    public var id: String { rawValue }
    /// Campo «slots» de RPTC: '4' simplex (el servidor ADN lo trata como simplex), '3' ambas ranuras.
    public var slotsChar: Character { self == .simplex ? "4" : "3" }
}

public struct DMROptions: Codable, Equatable, Sendable {
    public var radioMode: DMRRadioMode = .simplex
    public var ts1: [Int] = []
    public var ts2: [Int] = []
    public var voice: Bool? = nil      // nil = predeterminado del servidor (no se envía)
    public var single: Bool? = nil
    public var timer: Int? = nil       // minutos
    public var lang: String? = nil

    public static let languages = ["es_ES", "en_GB", "en_US"]
    public static let serverIgnoredStatic: Set<Int> = Set([0, 1, 2, 3, 4, 5, 9]).union(9990...9999)
    public static let maxTG = 16_777_214
    public static let maxLength = 255

    public init() {}

    /// Errores de sintaxis, rango y duplicados. Vacío = válida.
    public func validate() -> [String] {
        var e: [String] = []
        func check(_ list: [Int], _ name: String) {
            var seen = Set<Int>()
            for tg in list {
                if tg < 1 || tg > Self.maxTG { e.append("\(name): TG \(tg) fuera de rango (1–\(Self.maxTG))") }
                else if Self.serverIgnoredStatic.contains(tg) { e.append("\(name): el servidor no admite TG \(tg) como estático") }
                if !seen.insert(tg).inserted { e.append("\(name): TG \(tg) repetido") }
            }
        }
        if radioMode == .simplex && !ts1.isEmpty { e.append("Simplex solo admite TS2") }
        check(ts1, "TS1"); check(ts2, "TS2")
        if let t = timer, t < 0 || t > 1440 { e.append("TIMER fuera de 0–1440 minutos") }
        if let l = lang, !Self.languages.contains(l) { e.append("LANG «\(l)» no está entre los idiomas admitidos") }
        if optionsString.count > Self.maxLength { e.append("la cadena supera \(Self.maxLength) caracteres") }
        return e
    }

    private static func list(_ l: [Int]) -> String { l.isEmpty ? "0" : l.map(String.init).joined(separator: ",") }

    /// Cadena «DMR Options=» (la que se envía en RPTO en la gestión local). Nunca contiene PASS.
    public var optionsString: String {
        var parts: [String] = []
        if radioMode == .duplex { parts.append("TS1=\(Self.list(ts1))") }
        parts.append("TS2=\(Self.list(ts2))")
        if let v = voice { parts.append("VOICE=\(v ? 1 : 0)") }
        if let l = lang { parts.append("LANG=\(l)") }
        if let s = single { parts.append("SINGLE=\(s ? 1 : 0)") }
        if let t = timer { parts.append("TIMER=\(t)") }
        return parts.joined(separator: ";") + ";"
    }

    /// Formato para DMRGateway (como la calculadora de ADN).
    public var dmrGatewayString: String { "Options=\"\(optionsString)\"" }

    /// Interpreta una cadena existente (para editarla). Devuelve nil si contiene PASS o no se reconoce.
    public static func parse(_ s: String) -> DMROptions? {
        var o = DMROptions()
        let clean = s.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "Options=", with: "")
        var sawTS1 = false
        for item in clean.split(separator: ";") {
            let kv = item.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            let k = kv[0].uppercased(), v = kv[1]
            func ints() -> [Int] { v.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 != 0 } }
            switch k {
            case "PASS": return nil
            case "TS1": o.ts1 = ints(); sawTS1 = true
            case "TS2": o.ts2 = ints()
            case "VOICE": o.voice = v == "1"
            case "SINGLE": o.single = v == "1"
            case "TIMER": o.timer = Int(v)
            case "LANG": o.lang = v
            default: break
            }
        }
        o.radioMode = sawTS1 ? .duplex : .simplex
        return o
    }
}

/// Redes Homebrew. Solo ADN se ha probado (en laboratorio con su servidor oficial); el resto queda preparado.
public enum DMRNetworkKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case adn, brandmeister, tgif, freedmr, other
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .adn: return "ADN Systems"
        case .brandmeister: return "BrandMeister"
        case .tgif: return "TGIF"
        case .freedmr: return "FreeDMR"
        case .other: return "Otro master Homebrew"
        }
    }
    public var compatibility: String {
        switch self {
        case .adn: return "Probado en laboratorio contra ADN DMR Peer Server 2.7.1; conexión real a 7141 pendiente de validación controlada."
        default: return "Sin probar: compatibilidad no declarada."
        }
    }
    public var supportsSelfServicePass: Bool { self == .adn }
}

public struct DMRProfile: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var network: DMRNetworkKind
    public var host: String
    public var port: UInt16
    public var callsign: String
    public var dmrID: UInt32
    public var essid: UInt8
    public var colorCode: UInt8 = 1
    public var slot: Int = 2
    public var initialTG: UInt32 = 714
    public var optionsMode: DMROptionsMode = .selfService
    public var options = DMROptions()
    /// ESSIDs that other equipment of the operator already uses on the same master (for example a hotspot): the app
    /// refuses them. 0.9.0-rc4: empty by default (the earlier default held the author's own equipment).
    public var reservedESSIDs: [UInt8] = []

    public init(name: String, network: DMRNetworkKind, host: String, port: UInt16, callsign: String, dmrID: UInt32, essid: UInt8) {
        self.name = name; self.network = network; self.host = host; self.port = port
        self.callsign = callsign; self.dmrID = dmrID; self.essid = essid
    }

    public var repeaterID: UInt32 { dmrID * 100 + UInt32(essid) }
    /// Cuenta del llavero: una por master e ID de repetidor.
    public var keychainAccount: String { "\(host.lowercased())#\(repeaterID)" }
    /// Nombre del elemento del llavero. Se conserva tal cual al cambiar el identificador de la app en 0.5.0 (es un dato,
    /// no el identificador): cambiarlo dejaría huérfana la contraseña ya guardada.
    /// Keychain service of the private edition (kept for compatibility). The app uses StorageIdentity.keychainDMR, which
    /// gives the public edition its own service.
    public static let keychainService = "com.hp6ela.digitalvoice.native.dmr"

    /// Perfil inicial confirmado por HP3ICC (ADN Systems Panamá 7141).
    /// 0.9.0-rc4 (public edition): no operator identity by default. Empty callsign and DMR ID 0 fail validate(), so the
    /// profile cannot connect or transmit until the operator enters their own data.
    public static func adn7141(callsign: String = "", dmrID: UInt32 = 0, essid: UInt8 = 5) -> DMRProfile {
        var p = DMRProfile(name: "ADN Systems Panamá 7141", network: .adn, host: "7141.adn.systems", port: 62031,
                           callsign: callsign, dmrID: dmrID, essid: essid)
        p.colorCode = 1; p.slot = 2; p.initialTG = 714; p.optionsMode = .selfService
        return p
    }
    /// Plantillas sin servidor fijado: el operador introduce el master que le asigne cada red.
    public static func template(_ n: DMRNetworkKind) -> DMRProfile {
        if n == .adn { return adn7141() }
        var p = DMRProfile(name: n.title, network: n, host: "", port: 62031, callsign: "", dmrID: 0, essid: 5)
        p.optionsMode = .none
        return p
    }

    public func validate(passwordLength: Int?) -> [String] {
        var e: [String] = []
        let cs = callsign.trimmingCharacters(in: .whitespaces)
        if cs.isEmpty || cs.count > 8 || cs.range(of: "^[A-Za-z0-9]+$", options: .regularExpression) == nil { e.append("indicativo no válido") }
        if dmrID < 1_000_000 || dmrID > 9_999_999 { e.append("el DMR ID debe tener 7 dígitos") }
        if essid > 99 { e.append("el ESSID debe estar entre 00 y 99") }
        if reservedESSIDs.contains(essid) { e.append(String(format: "el ESSID %02d lo usa otro equipo del operador", Int(essid))) }
        if host.trimmingCharacters(in: .whitespaces).isEmpty { e.append("falta el master") }
        if port == 0 { e.append("puerto no válido") }
        if colorCode > 15 { e.append("color code fuera de 0–15") }
        if slot != 1 && slot != 2 { e.append("ranura no válida") }
        if slot == 1 && options.radioMode == .simplex && optionsMode == .local { e.append("simplex trabaja en TS2") }
        if optionsMode == .selfService && !network.supportsSelfServicePass { e.append("SelfService (PASS) es propio de ADN Systems") }
        if optionsMode == .local { e.append(contentsOf: options.validate()) }
        if let n = passwordLength {
            if n == 0 { e.append("falta la contraseña del master (llavero)") }
            else if optionsMode == .selfService && n < 6 { e.append("SelfService exige una contraseña de al menos 6 caracteres") }
        }
        return e
    }
}

/// Talkgroups habituales. Solo se nombran los confirmados; el resto aparece por número.
public struct DMRTalkgroup: Codable, Hashable, Sendable, Identifiable {
    public var id: UInt32
    public var label: String
    public init(_ id: UInt32, _ label: String) { self.id = id; self.label = label }
    public static let panama: [DMRTalkgroup] = [
        DMRTalkgroup(714, "Panamá (TG inicial)"),
        DMRTalkgroup(7144, "Enlazado con M17-HP3 (HP3ICC)"),
        DMRTalkgroup(7145, "TG 7145"), DMRTalkgroup(7146, "TG 7146"), DMRTalkgroup(7147, "TG 7147"),
        DMRTalkgroup(7148, "TG 7148"), DMRTalkgroup(7149, "TG 7149"), DMRTalkgroup(71442, "TG 71442"),
        DMRTalkgroup(714911, "TG 714911"), DMRTalkgroup(714999, "TG 714999"), DMRTalkgroup(9140, "TG 9140"),
        DMRTalkgroup(9990, "Parrot / eco (ADN, confirmado por HP3ICC)"),
    ]
    /// TG 4000: desvincula los TG dinámicos. Solo por acción deliberada del operador, nunca al reconectar.
    public static let unlink: UInt32 = 4000
    public static let parrot: UInt32 = 9990
}
