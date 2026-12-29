// SPDX-License-Identifier: GPL-3.0-or-later
// AllStarLink connection profile (phase G). Two ways in, both documented by AllStarLink:
//  - App Authentication (ASL002, asl-standards 34be0335): a one-time token from api.allstarlink.org is sent in
//    CALLERID(name) as "TOKEN/CALLSIGN" to the node's [allstar-public] IAX user (secret "allstar", published in the
//    ASL3 iax.conf); CALLERID(num) carries the node number the dialplan passes to Rpt(…,X). The NEW names the
//    extension "s" in CALLED NUMBER (0.7.2): it is the only extension of the ASL3 [allstar-public] context, where an
//    absent CALLED NUMBER means "s" anyway, and the AllStarLink Parrot (node 2002) rejects a NEW without the element
//    ("Called number missing", packet capture of 17 December 2026).
//  - IAX Direct: a user/secret that the node owner created from the [iaxrpt] template; the extension is the node.
// The deprecated WebTransceiver credential is not implemented. No secret is stored in the profile: the portal
// password and IAX Direct secrets live only in the Keychain (service `keychainService`). No AppKit (reusable on iOS).
import Foundation

public enum AllStarAuthMode: String, Codable, Sendable, CaseIterable {
    case appAuth
    case iaxDirect
    public var title: String { self == .appAuth ? "App Authentication (ASL002)" : "IAX directo (usuario del nodo)" }
}

public struct AllStarProfile: Codable, Equatable, Sendable {
    public var callsign: String
    public var node: String
    public var nodeName: String
    public var host: String
    public var port: UInt16
    public var auth: AllStarAuthMode
    public var iaxUser: String
    /// CALLED NUMBER of an App Authentication call: `defaultAppAuthExtension` ("s"). Empty omits the element, as
    /// 0.7.1 did (kept only to reproduce that behaviour in tests and for nodes that would require it).
    public var appAuthExtension: String

    public init(callsign: String, node: String, nodeName: String = "", host: String, port: UInt16 = 4569,
                auth: AllStarAuthMode = .appAuth, iaxUser: String = "", appAuthExtension: String = AllStarProfile.defaultAppAuthExtension) {
        self.callsign = callsign; self.node = node; self.nodeName = nodeName; self.host = host; self.port = port
        self.auth = auth; self.iaxUser = iaxUser; self.appAuthExtension = appAuthExtension
    }

    private enum CodingKeys: String, CodingKey { case callsign, node, nodeName, host, port, auth, iaxUser, appAuthExtension }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        callsign = try c.decode(String.self, forKey: .callsign)
        node = try c.decode(String.self, forKey: .node)
        nodeName = try c.decodeIfPresent(String.self, forKey: .nodeName) ?? ""
        host = try c.decode(String.self, forKey: .host)
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? 4569
        auth = try c.decodeIfPresent(AllStarAuthMode.self, forKey: .auth) ?? .appAuth
        iaxUser = try c.decodeIfPresent(String.self, forKey: .iaxUser) ?? ""
        appAuthExtension = try c.decodeIfPresent(String.self, forKey: .appAuthExtension) ?? Self.defaultAppAuthExtension
    }

    /// Extension of the ASL3 [allstar-public] context (app_rpt configs/rpt/extensions.conf: `exten => s,1,…`).
    public static let defaultAppAuthExtension = "s"
    public static func isValidExtension(_ s: String) -> Bool {
        s.count <= 20 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "*" || $0 == "#") }
    }

    /// The public IAX user of every ASL3 node (app_rpt configs/rpt/iax.conf). Its secret is published, not a credential.
    public static let publicUser = "allstar-public"
    public static let publicSecret = "allstar"
    /// Keychain service of the private edition (kept for compatibility). The app uses StorageIdentity.keychainAllStar.
    public static let keychainService = "com.hp6ela.digitalvoice.native.allstar"

    /// Keychain account of the AllStarLink portal password (App Authentication).
    public var portalAccount: String { "portal#" + callsign.uppercased() }
    /// Keychain account of an IAX Direct secret: one per user and node.
    public var iaxAccount: String { "iax#" + iaxUser + "@" + node }

    /// true when the address comes from the AllStarLink DNS (SRV _iax._udp.<node>.nodes.allstarlink.org).
    public var usesNodeDNS: Bool { host.lowercased() == "\(node).nodes.allstarlink.org" }

    public static func isValidNode(_ s: String) -> Bool {
        (4...7).contains(s.count) && s.allSatisfy { $0.isASCII && $0.isNumber } && s.first != "0"
    }
    /// ASL002: the account callsign is 1 to 64 letters and digits.
    public static func isValidCallsign(_ s: String) -> Bool {
        (1...64).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
    public static func isValidIAXUser(_ s: String) -> Bool {
        (1...40).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
    }

    public func validate() -> [String] {
        var p: [String] = []
        let c = callsign.trimmingCharacters(in: .whitespaces)
        if c.isEmpty { p.append("indique el indicativo") }
        else if !Self.isValidCallsign(c) { p.append("el indicativo de AllStarLink admite solo letras y cifras") }
        if !Self.isValidNode(node) { p.append("número de nodo no válido (4 a 7 cifras)") }
        if host.isEmpty || host.count > 253 { p.append("dirección del nodo no válida") }
        if port == 0 { p.append("puerto no válido") }
        if auth == .iaxDirect && !Self.isValidIAXUser(iaxUser) { p.append("indique el usuario IAX que le asignó el dueño del nodo") }
        if auth == .appAuth && !Self.isValidExtension(appAuthExtension) { p.append("extensión de App Authentication no válida") }
        return p
    }

    public var destinationText: String { "Nodo \(node)" + (nodeName.isEmpty ? "" : " · \(nodeName)") }
}
