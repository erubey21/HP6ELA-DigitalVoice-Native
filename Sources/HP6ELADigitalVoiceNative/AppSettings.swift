// SPDX-License-Identifier: GPL-3.0-or-later
import DVAppState
import DVAudioEngine
import DVDMR
import Foundation

/// Preferencias de la app nativa. Dominio propio (com.hp6ela.digitalvoice.native, el del paquete): no comparte nada
/// con la 0.4.0. 0.3.0: se usa UserDefaults.standard; en 0.2.x se abría una «suite» con el mismo identificador del
/// paquete, lo que macOS rechaza con un aviso en el arranque (los datos ya estaban en el dominio estándar).
/// No contiene secretos: las contraseñas DMR están solo en el llavero (DVCredentials).
/// 0.4.0: decodificación tolerante (extensión al final): una versión que añade campos conserva todos los ajustes
/// anteriores en lugar de volver a los valores por defecto.
struct AppSettings: Codable, Equatable {
    var callsign = ""
    // 0.9.0-rc4: Chiriquí-Link M17 reflector (M17-HP3, modules A and B in the official M17 list) as the editable default.
    var reflector = "M17-HP3"           // nombre M17-XXX del directorio
    var module = "A"
    /// Legacy (≤ 0.5.2): no longer used. Since 0.5.3 the M17 CONN/LSTN mode follows `receiveOnly` (M17LinkMode).
    var listenOnly = true
    var autoConnect = false
    var outputUID: String?
    var inputUID: String?
    var volume: Double = 0.8
    var micGainDB: Double = 0
    var pttShortcut = PTTShortcut.default
    /// 0.5.0: «Solo recepción» (general, todos los modos). Sustituye a AUTORIZO-TX y al armado manual: con la opción
    /// desactivada, el PTT funciona en cuanto hay una sesión válida y un destino. Desactivado por defecto.
    var receiveOnly = false
    /// 0.5.0: TOT (tiempo máximo de una transmisión) en segundos, para todos los modos. 180 por defecto.
    var totSeconds = 180
    // Campos de 0.4.x que ya no se usan; se conservan solo para leer ajustes antiguos sin perder nada.
    var labTXEnabled = false            // TX hacia reflectores en red local o privada
    var publicTXAuthorized = false      // TX hacia reflectores públicos: bloqueada por defecto
    var publicTXAuthorizedAt: Date?
    var retentionDays = 90
    var maxActivityRows = 20_000
    var favorites: [String] = ["M17-HP3"]
    var recent: [String] = []
    // 0.4.0 — modos y DMR
    var activeMode = "M17"              // one of NetworkModes.all: a single active network mode at a time
    var dmrProfiles: [DMRProfile] = [DMRProfile.adn7141()]
    var dmrProfileID: UUID?
    var dmrTG: UInt32 = 714
    var dmrPrivateCall = false
    var dmrFavorites: [UInt32] = [714, 7144, 9990]
    var dmrAutoConnect = false
    // 0.5.0 — YSF DN (fase E). Favoritos sugeridos de HP6ELA: Chiriquí Link (24542), ARCA (09140), SOMOS LATINOS
    // (31113), verificados en YSF_Hosts.txt (Pi-Star/DVRef) el 2026-12-10. Nada se conecta ni transmite solo.
    var ysfReflectorID = "24542"
    var ysfTXDGID = 0                   // 00–99; se guarda por reflector en ysfDGIDByReflector
    var ysfRXDGID = 0                   // 00 = abierto (todo); 01–99 = silenciador local
    var ysfDGIDByReflector: [String: Int] = [:]
    var ysfFavorites: [String] = ["24542", "09140", "31113"]
    var ysfAutoConnect = false
    // 0.5.0 — NXDN (fase E). TG 7144 Chiriquí Link (sugerido, sin conexión automática).
    // 0.9.0-rc4 (public edition): no NXDN ID by default; the operator enters it (TX and connection stay blocked until then).
    var nxdnID = 0
    var nxdnTG = 7144
    var nxdnFavorites: [Int] = [7144, 9140]
    var nxdnAutoConnect = false
    // 0.6.0 — P25 (phase F): talkgroup = reflector designator; source ID 0 = the DMR ID of the active DMR profile.
    var p25TG = 10
    var p25ID = 0
    var p25Favorites: [Int] = [7144, 10]   // 7144 Chiriquí-Link (p25-hp3.2ham.link:41000), 10 Parrot
    var p25AutoConnect = false
    // 0.6.0 — YSF transmit mode: false = DN (AMBE+2), true = VW (IMBE). Reception detects DN/VW automatically.
    var ysfTXVW = false
    // 0.6.0 — optional YSFO start room for pYSFReflector3 (0 = not sent)
    var ysfConnectDGID = 0
    // 0.7.0 — FCS (phase G): room FCSnnnmm (server fcsnnn.xreflector.net:62500). TX DN by default (HP3ICC
    // recommendation for YSF), VW selectable; RX detects DN/VW. No suggested room: the operator picks one.
    // 0.9.0 — D-STAR (phase I). Protocol dextra / dplus / dcs; reflector XRF/REF/DCS/XLX + 3 characters; module A–Z.
    // Favourites as "protocol:designator". DPlus to REF registers the callsign with auth.dstargateway.org (no password).
    var dstarProtocol = "dextra"
    var dstarReflector = ""
    var dstarModule = "A"   // Chiriquí-Link DCS744/XRF744 module A (HP3ICC; module not published in the host lists)
    var dstarLocalModule = "B"
    var dstarSuffix = ""
    var dstarMessage = ""
    var dstarFavorites: [String] = ["dcs:DCS744", "dextra:XRF744"]   // Chiriquí-Link, 190.140.37.105 (Pi-Star lists)
    var dstarAutoConnect = false
    var dstarDPlusRegistration = true
    // 0.9.0-rc4: first-launch identity window answered («Guardar» or «Más tarde»).
    var onboardingDone = false
    var fcsRoom = ""
    var fcsFavorites: [String] = ["FCS00444"]   // Chiriquí-Link-Panama (FCS_Hosts.txt)
    var fcsAutoConnect = false
    var fcsTXVW = false
    // 0.7.0 — AllStarLink (phase G). Node number as in the allmondb directory; App Authentication (ASL002) by default.
    // The portal password and IAX Direct secrets are only in the Keychain. Node 2002 = AllStarLink Parrot (suggested).
    var allstarNode = "2002"
    var allstarFavorites: [String] = ["2002"]
    var allstarAutoConnect = false
    var allstarAuth = "appAuth"         // "appAuth" (ASL002) or "iaxDirect"
    var allstarIAXUser = ""             // IAX Direct user given by the node owner
    var allstarAccount = ""             // AllStarLink portal callsign; empty = station callsign
    // 0.5.0 — directorios e identificación
    var hostAutoUpdateHours = 12        // 0 = solo manual
    var dvrefContact = ""               // correo o URL para la API anónima de DVRef (sin él no se consulta)
    var radioIDAutoUpdate = true        // como mucho una descarga al día
    // 0.5.0 — volumen y ganancia por modo (se aplican al cambiar de modo)
    var modeVolume: [String: Double] = [:]
    var modeMicGain: [String: Double] = [:]
    // 0.4.0 — aplicación
    var menuBarExtra = true             // icono en la barra de menús
    var keepRunningInMenuBar = false    // seguir recibiendo con la ventana cerrada

    /// Network modes the app can activate (one at a time).
    static let modes = NetworkModes.all
    var allstarAccountCallsign: String { allstarAccount.isEmpty ? callsign.uppercased() : allstarAccount.uppercased() }

    static let key = "settings.v1"
    static var defaults: UserDefaults { .standard }

    /// 0.5.0: the private edition moved from com.hp6ela.digitalvoice.native to net.hp6ela.digitalvoice.native and copies
    /// its settings once from the old domain (never modified or deleted). 0.9.0-rc5: only the private edition does this;
    /// the public edition (net.hp6ela.digitalvoice.native.public) has no legacy domain and never imports anything.
    static func load() -> AppSettings {
        var data = defaults.data(forKey: key)
        if data == nil, let legacy = StorageIdentity.current.legacyDefaultsDomain, let me = Bundle.main.bundleIdentifier, me != legacy,
           let old = UserDefaults(suiteName: legacy)?.data(forKey: key) {
            defaults.set(old, forKey: key)
            data = old
        }
        guard let d = data, let s = try? JSONDecoder().decode(AppSettings.self, from: d) else { return AppSettings() }
        return s
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { Self.defaults.set(d, forKey: Self.key) }
    }

    /// P25 source ID actually used: the explicit P25 ID, or the DMR ID of the active DMR profile.
    var effectiveP25ID: Int { p25ID > 0 ? p25ID : Int(dmrProfile.dmrID) }
    var dmrProfile: DMRProfile {
        get { dmrProfiles.first { $0.id == dmrProfileID } ?? dmrProfiles.first ?? DMRProfile.adn7141(callsign: callsign) }
        set {
            if let i = dmrProfiles.firstIndex(where: { $0.id == newValue.id }) { dmrProfiles[i] = newValue } else { dmrProfiles.append(newValue) }
            dmrProfileID = newValue.id
        }
    }

    mutating func noteRecent(_ name: String) {
        recent.removeAll { $0 == name }
        recent.insert(name, at: 0)
        if recent.count > 10 { recent.removeLast(recent.count - 10) }
    }
}

extension AppSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? d }
        callsign = v(.callsign, callsign); reflector = v(.reflector, reflector); module = v(.module, module)
        listenOnly = v(.listenOnly, listenOnly); autoConnect = v(.autoConnect, autoConnect)
        outputUID = (try? c.decodeIfPresent(String.self, forKey: .outputUID)) ?? nil
        inputUID = (try? c.decodeIfPresent(String.self, forKey: .inputUID)) ?? nil
        volume = v(.volume, volume); micGainDB = v(.micGainDB, micGainDB); pttShortcut = v(.pttShortcut, pttShortcut)
        receiveOnly = v(.receiveOnly, receiveOnly); totSeconds = min(max(v(.totSeconds, totSeconds), 30), 600)
        labTXEnabled = v(.labTXEnabled, labTXEnabled); publicTXAuthorized = v(.publicTXAuthorized, publicTXAuthorized)
        publicTXAuthorizedAt = (try? c.decodeIfPresent(Date.self, forKey: .publicTXAuthorizedAt)) ?? nil
        retentionDays = v(.retentionDays, retentionDays); maxActivityRows = v(.maxActivityRows, maxActivityRows)
        favorites = v(.favorites, favorites); recent = v(.recent, recent)
        activeMode = v(.activeMode, activeMode); dmrProfiles = v(.dmrProfiles, dmrProfiles)
        if dmrProfiles.isEmpty { dmrProfiles = [DMRProfile.adn7141()] }
        dmrProfileID = (try? c.decodeIfPresent(UUID.self, forKey: .dmrProfileID)) ?? nil
        dmrTG = v(.dmrTG, dmrTG); dmrPrivateCall = v(.dmrPrivateCall, dmrPrivateCall); dmrFavorites = v(.dmrFavorites, dmrFavorites)
        dmrAutoConnect = v(.dmrAutoConnect, dmrAutoConnect)
        menuBarExtra = v(.menuBarExtra, menuBarExtra); keepRunningInMenuBar = v(.keepRunningInMenuBar, keepRunningInMenuBar)
        ysfReflectorID = v(.ysfReflectorID, ysfReflectorID)
        ysfTXDGID = min(max(v(.ysfTXDGID, ysfTXDGID), 0), 99); ysfRXDGID = min(max(v(.ysfRXDGID, ysfRXDGID), 0), 99)
        ysfDGIDByReflector = v(.ysfDGIDByReflector, ysfDGIDByReflector).filter { (0...99).contains($0.value) }
        ysfFavorites = v(.ysfFavorites, ysfFavorites); ysfAutoConnect = v(.ysfAutoConnect, ysfAutoConnect)
        nxdnID = v(.nxdnID, nxdnID); nxdnTG = v(.nxdnTG, nxdnTG); nxdnFavorites = v(.nxdnFavorites, nxdnFavorites)
        nxdnAutoConnect = v(.nxdnAutoConnect, nxdnAutoConnect)
        p25TG = min(max(v(.p25TG, p25TG), 1), 65535); p25ID = min(max(v(.p25ID, p25ID), 0), 0xFFFFFF)
        p25Favorites = v(.p25Favorites, p25Favorites); p25AutoConnect = v(.p25AutoConnect, p25AutoConnect)
        ysfTXVW = v(.ysfTXVW, ysfTXVW)
        ysfConnectDGID = min(max(v(.ysfConnectDGID, ysfConnectDGID), 0), 99)
        hostAutoUpdateHours = v(.hostAutoUpdateHours, hostAutoUpdateHours); dvrefContact = v(.dvrefContact, dvrefContact)
        radioIDAutoUpdate = v(.radioIDAutoUpdate, radioIDAutoUpdate)
        modeVolume = v(.modeVolume, modeVolume); modeMicGain = v(.modeMicGain, modeMicGain)
        fcsRoom = v(.fcsRoom, fcsRoom); fcsFavorites = v(.fcsFavorites, fcsFavorites)
        dstarProtocol = ["dextra", "dplus", "dcs"].contains(v(.dstarProtocol, dstarProtocol)) ? v(.dstarProtocol, dstarProtocol) : "dextra"
        dstarReflector = v(.dstarReflector, dstarReflector); dstarModule = v(.dstarModule, dstarModule)
        dstarLocalModule = v(.dstarLocalModule, dstarLocalModule); dstarSuffix = v(.dstarSuffix, dstarSuffix)
        dstarMessage = v(.dstarMessage, dstarMessage); dstarFavorites = v(.dstarFavorites, dstarFavorites)
        dstarAutoConnect = v(.dstarAutoConnect, dstarAutoConnect); dstarDPlusRegistration = v(.dstarDPlusRegistration, dstarDPlusRegistration)
        onboardingDone = v(.onboardingDone, onboardingDone)
        fcsAutoConnect = v(.fcsAutoConnect, fcsAutoConnect); fcsTXVW = v(.fcsTXVW, fcsTXVW)
        allstarNode = v(.allstarNode, allstarNode); allstarFavorites = v(.allstarFavorites, allstarFavorites)
        allstarAutoConnect = v(.allstarAutoConnect, allstarAutoConnect)
        allstarAuth = ["appAuth", "iaxDirect"].contains(v(.allstarAuth, allstarAuth)) ? v(.allstarAuth, allstarAuth) : "appAuth"
        allstarIAXUser = v(.allstarIAXUser, allstarIAXUser); allstarAccount = v(.allstarAccount, allstarAccount)
        activeMode = NetworkModes.restored(activeMode)
    }
}
