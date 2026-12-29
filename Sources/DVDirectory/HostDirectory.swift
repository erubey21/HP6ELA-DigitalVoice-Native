// SPDX-License-Identifier: GPL-3.0-or-later
// Gestor de directorios de reflectores multiprotocolo (fase E). Operativos: YSF, NXDN y, desde 0.6.0, P25. P25, D-STAR (DCS) y FCS quedan
// definidos (formato y validación) para sus fases, sin presentarse como disponibles.
//
// Reglas (las de HostGuard, como el directorio M17):
//  - descarga a memoria; HTTP 200; tamaño acotado; rechazo de HTML y páginas de error; mínimo de registros; límite de
//    líneas inválidas; rechazo de caídas bruscas frente a la última copia válida;
//  - sustitución atómica por fuente con copia «last-known-good»; una fuente que falla no afecta a las demás;
//  - las entradas manuales y los favoritos nunca se tocan al actualizar;
//  - fusión por prioridad (HTTPS oficial > otra HTTPS > HTTP): una fuente de menor prioridad no cambia la dirección de
//    otra ni la de un destino ya verificado; la discrepancia queda anotada como conflicto (sin sustitución silenciosa);
//  - cada entrada muestra su procedencia; cada fuente, su fecha de descarga y la de generación del listado.
//
// Fuentes verificadas el 2026-12-10 (ver Documentation/SOURCES.md):
//  - Pi-Star (HTTPS): https://www.pistar.uk/downloads/YSF_Hosts.txt y NXDN_Hosts.txt, generados cada hora desde la API
//    de DVRef (licencia de datos CC-BY-4.0, atribución obligatoria).
//  - DVRef API (HTTPS): https://dvref.com/api/v2/{ysf,nxdn}/reflectors/ — acceso anónimo con User-Agent, indicativo y
//    contacto; una consulta por recurso cada 6 h (se respeta Retry-After).
//  - HP3ICC (HTTP, recomendadas como alternativa): http://datafiles.ddns.net:8888/ y su espejo
//    http://datafiles.2ham.link:8888/downloads/. No fue posible inspeccionarlas desde el entorno de desarrollo (no
//    respondieron); por eso NO se fijan nombres de archivo: la app lee el índice del servidor y elige el archivo cuyo
//    nombre corresponde al protocolo (p. ej. YSF_Hosts.txt / YSFHosts.txt), lo valida igual que cualquier otra fuente y
//    muestra qué archivo usó. Se marcan «HTTP sin cifrar».
// La antigua hostfiles.refcheck.radio cierra el 1 de enero de 2027 y exige token: no se usa.
import Foundation

public enum HostProtocol: String, Codable, CaseIterable, Sendable, Identifiable {
    case ysf, nxdn, p25, dcs, fcs, allstar
    /// Phase I: D-STAR DExtra (XRF, and XLX over DExtra) and DPlus (REF, and XLX over DPlus). DCS lists DCS and XLX.
    case dextra, dplus
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ysf: return "YSF"; case .nxdn: return "NXDN"; case .p25: return "P25"; case .dcs: return "D-STAR DCS"; case .fcs: return "FCS"
        case .dextra: return "D-STAR DExtra"; case .dplus: return "D-STAR DPlus"
        case .allstar: return "AllStarLink"
        }
    }
    /// Operativo en esta versión (YSF, NXDN, P25 desde 0.6.0; FCS y AllStarLink desde 0.7.0). DCS se prepara para la fase de D-STAR.
    /// Directories whose mode is enabled (they download and update). An exhaustive switch, so a protocol added later
    /// must be enabled explicitly. 0.9.0 (phase I) enables the D-STAR lists: DCS, DExtra and DPlus.
    public var operational: Bool {
        switch self {
        case .ysf, .nxdn, .p25, .fcs, .allstar: return true
        case .dcs, .dextra, .dplus: return true
        }
    }
    /// D-STAR families (phase I): designators of 3 letters + 3 characters, strict address validation.
    public var isDStar: Bool { self == .dextra || self == .dplus || self == .dcs }
    /// UDP port of the D-STAR protocol (fixed, as in ircDDBGateway).
    public var dstarPort: UInt16 { self == .dextra ? 30001 : self == .dplus ? 20001 : 30051 }
    /// Designator prefixes accepted in the D-STAR lists (XLX reflectors speak all three protocols).
    public var dstarPrefixes: [String] { self == .dextra ? ["XRF", "XLX"] : self == .dplus ? ["REF", "XLX"] : self == .dcs ? ["DCS", "XLX"] : [] }
    public var minRecords: Int { switch self { case .ysf: return 100; case .nxdn, .p25: return 30; case .dcs, .fcs, .dextra, .dplus: return 30; case .allstar: return 1000 } }
    /// Largest accepted download. allmondb lists every AllStarLink node (tens of thousands of lines).
    public var maxBytes: Int { self == .allstar ? 16_777_216 : 4_194_304 }
    /// Patrones de nombre de archivo para descubrir el listado en un índice HTTP (sin presuponer el nombre exacto).
    public var filePatterns: [String] {
        switch self {
        case .ysf: return ["^ysf[_-]?hosts\\.(txt|json)$"]
        case .nxdn: return ["^nxdn[_-]?hosts\\.(txt|json)$"]
        case .p25: return ["^p25[_-]?hosts\\.(txt|json)$"]
        case .dcs: return ["^dcs[_-]?hosts\\.txt$"]
        case .dextra: return ["^dextra[_-]?hosts\\.txt$"]
        case .dplus: return ["^dplus[_-]?hosts\\.txt$"]
        case .fcs: return ["^fcs[_-]?(hosts|rooms)\\.txt$"]
        case .allstar: return ["^astdb\\.txt$"]
        }
    }
}

public struct HostEntry: Identifiable, Hashable, Codable, Sendable {
    public var proto: HostProtocol
    public var designator: String       // YSF: 5 cifras; NXDN/P25: TG; DCS: DCSnnn
    public var name: String
    public var info: String
    public var host: String
    public var port: UInt16
    public var country: String?
    public var source: String?
    public var manual: Bool
    public var insecureOnly: Bool?
    public var conflict: String?
    public var id: String { "\(proto.rawValue):\(designator)" }
    public init(proto: HostProtocol, designator: String, name: String = "", info: String = "", host: String, port: UInt16,
                country: String? = nil, source: String? = nil, manual: Bool = false) {
        self.proto = proto; self.designator = designator; self.name = name; self.info = info; self.host = host; self.port = port
        self.country = country; self.source = source; self.manual = manual
    }
    /// Texto para listas: «24542 PA-Chiriqui-Link · Chiriqui-Link».
    public var label: String {
        let n = name.isEmpty ? "" : " \(name)"
        let i = info.isEmpty || info == name ? "" : " · \(info)"
        return "\(proto == .nxdn || proto == .p25 ? "TG " : "")\(designator)\(n)\(i)"
    }
}

public enum HostFormat: String, Codable, Sendable {
    case ysfText          // designator;name;description;host;port;… (Pi-Star / G4KLX)
    case tgHostPort       // designator host port (NXDN, P25)
    case dcsText          // D-STAR «NAME host [L]» (DCS_Hosts, DExtra_Hosts, DPlus_Hosts); port by protocol
    case xlxText          // XLXHosts.txt «nnn;host;default» → XLXnnn, port of the D-STAR protocol
    case fcsText          // FCSnnnmm;nombre;descripción;;; (servidor fcsnnn.xreflector.net:62500, como YSFGateway)
    case allmonText       // node|callsign|description|location (allmondb / astdb.txt); address resolved by DNS SRV
    case dvrefJSON        // API v2 de DVRef
    case indexDiscovery   // índice HTTP: se busca el archivo del protocolo y se valida según su contenido
}

public struct HostSource: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var url: String
    public var proto: HostProtocol
    public var format: HostFormat
    public var official: Bool
    public var enabled: Bool
    public var userDefined: Bool
    public var id: String { "\(proto.rawValue)|\(url)" }
    public init(name: String, url: String, proto: HostProtocol, format: HostFormat, official: Bool = false, enabled: Bool = true, userDefined: Bool = false) {
        self.name = name; self.url = url; self.proto = proto; self.format = format; self.official = official; self.enabled = enabled; self.userDefined = userDefined
    }
    public var isHTTPS: Bool { url.lowercased().hasPrefix("https://") }
    public var rank: Int { isHTTPS ? (official ? 0 : 1) : 2 }
    var key: String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        return String(String((proto.rawValue + "-" + url.lowercased()).map { allowed.contains($0) ? $0 : "-" }).suffix(90))
    }
}

// MARK: análisis y validación

public enum HostParser {
    static let hostRx = try! NSRegularExpression(pattern: "^[A-Za-z0-9.:-]{1,253}$")
    static let htmlRx = try! NSRegularExpression(pattern: "<\\s*(!doctype|html|head|body|title|center|h1|hr|script|meta)\\b|403 forbidden|404 not found|502 bad gateway",
                                                 options: [.caseInsensitive])
    public static func isValidHost(_ s: String) -> Bool { hostRx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    public static func looksLikeHTML(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        return htmlRx.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil
    }

    /// AllStarLink node → its DNS name (SRV, TXT and A records are published for every active node).
    public static func allstarHost(_ node: String) -> String { node + ".nodes.allstarlink.org" }
    /// FCS room FCSnnnmm → server fcsnnn.xreflector.net (YSFGateway CFCSNetwork::writeLink).
    public static func fcsHost(_ room: String) -> String { String(room.prefix(6)).lowercased() + ".xreflector.net" }

    static func validDesignator(_ p: HostProtocol, _ d: String) -> Bool {
        switch p {
        case .ysf: return d.count == 5 && d.allSatisfy(\.isASCII) && d.allSatisfy(\.isNumber)
        case .nxdn, .p25: if let v = Int(d) { return v >= 1 && v <= 65535 }; return false
        case .dcs, .dextra, .dplus:
            return d.count == 6 && p.dstarPrefixes.contains(String(d.prefix(3))) && d.dropFirst(3).allSatisfy { $0.isASCII && ($0.isNumber || $0.isUppercase) }
        case .fcs: return d.count == 8 && d.hasPrefix("FCS") && d.dropFirst(3).allSatisfy { $0.isASCII && $0.isNumber }
        case .allstar: return (4...7).contains(d.count) && d.allSatisfy { $0.isASCII && $0.isNumber } && d.first != "0"
        }
    }

    /// País a partir del prefijo «PA-» de los nombres YSF (convención de los listados; «XX-» = internacional).
    static func countryPrefix(_ name: String) -> String? {
        let parts = name.split(separator: "-", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 2, parts[0].allSatisfy({ $0.isLetter && $0.isUppercase }), parts[0] != "XX" else { return nil }
        return String(parts[0])
    }

    /// Devuelve entradas válidas (gana la primera aparición de cada designador) y el número de líneas inválidas.
    public static func parse(_ text: String, proto: HostProtocol, format: HostFormat) -> (entries: [HostEntry], invalid: Int) {
        var seen = Set<String>(), out: [HostEntry] = [], bad = 0
        func add(_ e: HostEntry) { if seen.insert(e.designator).inserted { out.append(e) } }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let first = line.first, first != "#" else { continue }
            switch format {
            case .ysfText:
                let f = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard f.count >= 5, validDesignator(.ysf, f[0]), isValidHost(f[3]), let p = UInt16(f[4]), p > 0 else { bad += 1; continue }
                add(HostEntry(proto: .ysf, designator: f[0], name: String(f[1].prefix(16)), info: String(f[2].prefix(20)), host: f[3], port: p,
                              country: countryPrefix(f[1])))
            case .tgHostPort:
                let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard f.count >= 3, validDesignator(proto, f[0]), isValidHost(f[1]), let p = UInt16(f[2]), p > 0 else { bad += 1; continue }
                add(HostEntry(proto: proto, designator: String(Int(f[0]) ?? 0), host: f[1], port: p))
            case .dcsText:
                guard proto.isDStar else { bad += 1; continue }
                let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                let d = f.first?.uppercased() ?? ""
                // DPlus_Hosts also lists gateways of repeaters (plain callsigns): not reflectors, skipped without counting.
                guard proto.dstarPrefixes.contains(String(d.prefix(3))) else { continue }
                guard f.count >= 2, validDesignator(proto, d), let h = M17HostValidator.normalize(f[1]) else { bad += 1; continue }
                add(HostEntry(proto: proto, designator: d, host: h, port: proto.dstarPort))
            case .xlxText:
                guard proto.isDStar else { bad += 1; continue }
                let f = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard f.count >= 2, f[0].count == 3, f[0].allSatisfy({ $0.isASCII && ($0.isNumber || $0.isUppercase) }),
                      let h = M17HostValidator.normalize(f[1]) else { bad += 1; continue }
                add(HostEntry(proto: proto, designator: "XLX" + f[0], name: "XLX" + f[0], info: "XLX vía \(proto.title)", host: h, port: proto.dstarPort))
            case .fcsText:
                let f = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard f.count >= 2, validDesignator(.fcs, f[0]) else { bad += 1; continue }
                // FCS_Hosts.txt carries no address: as YSFGateway does, the server of room FCSnnnmm is
                // fcsnnn.xreflector.net, UDP 62500 (phase G).
                add(HostEntry(proto: .fcs, designator: f[0], name: String(f[1].prefix(16)), info: f.count > 2 ? String(f[2].prefix(24)) : "",
                              host: Self.fcsHost(f[0]), port: 62500))
            case .allmonText:
                let f = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard f.count >= 2, validDesignator(.allstar, f[0]) else { bad += 1; continue }
                let desc = [f.count > 2 ? f[2] : "", f.count > 3 ? f[3] : ""].filter { !$0.isEmpty }.joined(separator: ", ")
                // No address in the list: a public node is reached through DNS (SRV _iax._udp.<node>.nodes.allstarlink.org,
                // which also gives the port). The entry carries the node's DNS name and the default IAX port.
                add(HostEntry(proto: .allstar, designator: f[0], name: String(f[1].prefix(16)), info: String(desc.prefix(40)),
                              host: Self.allstarHost(f[0]), port: 4569))
            case .dvrefJSON, .indexDiscovery:
                bad += 1
            }
        }
        return (out, bad)
    }

    /// API de DVRef: {"status":"success","generated_at":…,"data":{"reflectors":[{designator,name,description,dns,ipv4,ipv6,port,country}]}}
    public static func parseDVRef(_ data: Data, proto: HostProtocol) throws -> (entries: [HostEntry], invalid: Int, generated: String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DirectoryError.html }
        guard (obj["status"] as? String) == "success", let d = obj["data"] as? [String: Any], let list = d["reflectors"] as? [[String: Any]] else {
            throw DirectoryError.network((obj["message"] as? String) ?? (obj["detail"] as? String) ?? "respuesta de DVRef sin datos")
        }
        var seen = Set<String>(), out: [HostEntry] = [], bad = 0
        for r in list {
            var des: String
            if let s = r["designator"] as? String { des = s } else if let n = r["designator"] as? Int { des = String(n) } else { bad += 1; continue }
            if proto == .ysf, des.count < 5, des.allSatisfy(\.isNumber) { des = String(repeating: "0", count: 5 - des.count) + des }
            let host = (r["dns"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (r["ipv4"] as? String) ?? ""
            let port: UInt16? = (r["port"] as? Int).flatMap { UInt16(exactly: $0) }
            guard validDesignator(proto, des), isValidHost(host), let p = port, p > 0 else { bad += 1; continue }
            if seen.insert(des).inserted {
                out.append(HostEntry(proto: proto, designator: proto == .nxdn ? String(Int(des) ?? 0) : des,
                                     name: String(((r["name"] as? String) ?? "").prefix(50)), info: String(((r["description"] as? String) ?? "").prefix(30)),
                                     host: host, port: p, country: r["country"] as? String))
            }
        }
        return (out, bad, obj["generated_at"] as? String)
    }

    /// Validación de HostGuard. `previous`: entradas de la última copia válida (0 si no hay).
    public static func validate(_ data: Data, proto: HostProtocol, format: HostFormat, previous: Int, invalidRatio: Double = 0.10,
                                dropRatio: Double = 0.5, maxBytes: Int = 4_194_304) throws -> (entries: [HostEntry], generated: String?) {
        guard data.count <= maxBytes else { throw DirectoryError.tooLarge(data.count) }
        guard !data.isEmpty else { throw DirectoryError.tooFew(0) }
        var entries: [HostEntry], bad: Int, generated: String?
        if format == .dvrefJSON {
            (entries, bad, generated) = try parseDVRef(data, proto: proto)
        } else {
            if looksLikeHTML(data) { throw DirectoryError.html }
            (entries, bad) = parse(String(decoding: data, as: UTF8.self), proto: proto, format: format)
            generated = generatedHeader(data)
        }
        // Sin copia previa se exige el mínimo del protocolo; con copia, el menor entre ese mínimo y la copia.
        let minimum = previous > 0 ? min(proto.minRecords, previous) : proto.minRecords
        guard entries.count >= minimum else { throw DirectoryError.tooFew(entries.count) }
        if Double(bad) > invalidRatio * Double(entries.count + bad) { throw DirectoryError.tooManyInvalid(bad, entries.count + bad) }
        if previous > 0 && Double(entries.count) < dropRatio * Double(previous) { throw DirectoryError.suddenDrop(entries.count, previous) }
        return (entries, generated)
    }

    static func generatedHeader(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        for line in head.split(whereSeparator: \.isNewline) where line.hasPrefix("#") {
            let t = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix("generated:") { return String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces) }
            if t.lowercased().hasPrefix("file updated on") { return String(t.dropFirst(15)).trimmingCharacters(in: .whitespaces) }
            if t.lowercased().hasPrefix("updated on") { return String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// Formato de un archivo descubierto en un índice HTTP, decidido por su contenido (no por la URL).
    public static func sniffFormat(_ data: Data, proto: HostProtocol) -> HostFormat? {
        let text = String(decoding: data.prefix(8192), as: UTF8.self)
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("{") { return .dvrefJSON }
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.isEmpty }.prefix(20)
        guard !lines.isEmpty else { return nil }
        switch proto {
        case .ysf: return lines.allSatisfy { $0.contains(";") } ? .ysfText : nil
        case .nxdn, .p25: return lines.allSatisfy { !$0.contains(";") } ? .tgHostPort : nil
        case .dcs, .dextra, .dplus: return lines.allSatisfy { $0.contains(";") } ? .xlxText : .dcsText
        case .fcs: return .fcsText
        case .allstar: return lines.allSatisfy { $0.contains("|") } ? .allmonText : nil
        }
    }

    /// Enlaces de un índice HTML («Index of /downloads»): solo nombres de archivo relativos, sin subir de directorio.
    public static func indexLinks(_ html: String) -> [String] {
        let rx = try! NSRegularExpression(pattern: "href\\s*=\\s*\"([^\"?#]+)\"", options: [.caseInsensitive])
        let ns = html as NSString
        return rx.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let s = ns.substring(with: m.range(at: 1))
            guard !s.hasPrefix("/"), !s.contains(".."), !s.contains("://"), !s.hasSuffix("/") else { return nil }
            return s.removingPercentEncoding ?? s
        }
    }

    public static func pickFile(_ links: [String], proto: HostProtocol) -> String? {
        let rxs = proto.filePatterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
        let hits = links.filter { l in rxs.contains { $0.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil } }
        return hits.sorted { ($0.lowercased().hasSuffix(".txt") ? 0 : 1, $0.count) < ($1.lowercased().hasSuffix(".txt") ? 0 : 1, $1.count) }.first
    }
}

// MARK: almacén

public final class HostDirectoryStore: @unchecked Sendable {
    public static let builtinSources: [HostSource] = [
        HostSource(name: "Pi-Star (datos DVRef)", url: "https://www.pistar.uk/downloads/YSF_Hosts.txt", proto: .ysf, format: .ysfText, official: true),
        HostSource(name: "DVRef API", url: "https://dvref.com/api/v2/ysf/reflectors/", proto: .ysf, format: .dvrefJSON, official: true),
        HostSource(name: "HP3ICC datafiles (HTTP)", url: "http://datafiles.ddns.net:8888/", proto: .ysf, format: .indexDiscovery),
        HostSource(name: "HP3ICC espejo 2ham (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/", proto: .ysf, format: .indexDiscovery),
        HostSource(name: "Pi-Star (datos DVRef)", url: "https://www.pistar.uk/downloads/NXDN_Hosts.txt", proto: .nxdn, format: .tgHostPort, official: true),
        HostSource(name: "DVRef API", url: "https://dvref.com/api/v2/nxdn/reflectors/", proto: .nxdn, format: .dvrefJSON, official: true),
        HostSource(name: "HP3ICC datafiles (HTTP)", url: "http://datafiles.ddns.net:8888/", proto: .nxdn, format: .indexDiscovery),
        HostSource(name: "HP3ICC espejo 2ham (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/", proto: .nxdn, format: .indexDiscovery),
        // Preparadas para fases posteriores (no se descargan mientras el protocolo no sea operativo):
        HostSource(name: "Pi-Star (datos DVRef)", url: "https://www.pistar.uk/downloads/P25_Hosts.txt", proto: .p25, format: .tgHostPort, official: true),
        // Phase I (D-STAR): Pi-Star lists over HTTPS; the HP3ICC mirror (same files) over HTTP, within the existing ATS
        // exception for datafiles.2ham.link and always behind HTTPS. XLX reflectors come with DCS_Hosts; for DExtra and
        // DPlus they come from XLXHosts.txt (number;address;module) with the protocol's port.
        HostSource(name: "Pi-Star", url: "https://www.pistar.uk/downloads/DCS_Hosts.txt", proto: .dcs, format: .dcsText, official: true),
        HostSource(name: "HP3ICC espejo 2ham (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/DCS_Hosts.txt", proto: .dcs, format: .dcsText),
        HostSource(name: "Pi-Star", url: "https://www.pistar.uk/downloads/DExtra_Hosts.txt", proto: .dextra, format: .dcsText, official: true),
        HostSource(name: "Pi-Star XLX", url: "https://www.pistar.uk/downloads/XLXHosts.txt", proto: .dextra, format: .xlxText, official: true),
        HostSource(name: "HP3ICC espejo 2ham (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/DExtra_Hosts.txt", proto: .dextra, format: .dcsText),
        HostSource(name: "Pi-Star", url: "https://www.pistar.uk/downloads/DPlus_Hosts.txt", proto: .dplus, format: .dcsText, official: true),
        HostSource(name: "Pi-Star XLX", url: "https://www.pistar.uk/downloads/XLXHosts.txt", proto: .dplus, format: .xlxText, official: true),
        HostSource(name: "HP3ICC espejo 2ham (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/DPlus_Hosts.txt", proto: .dplus, format: .dcsText),
        HostSource(name: "Pi-Star", url: "https://www.pistar.uk/downloads/FCS_Hosts.txt", proto: .fcs, format: .fcsText, official: true),
        HostSource(name: "AllStarLink allmondb", url: "https://allmondb.allstarlink.org/", proto: .allstar, format: .allmonText, official: true),
    ]

    public struct SourceStatus: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String, url: String, proto: HostProtocol
        public var https: Bool, official: Bool, enabled: Bool, userDefined: Bool
        public var entries = 0
        public var fetched: Date?
        public var generated: String?
        public var resolvedFile: String?          // archivo elegido en un índice HTTP
        public var nextAllowed: Date?             // DVRef: no antes de (6 h / Retry-After)
        public var lastError: String?
    }
    public struct Status: Equatable, Sendable {
        public var entries = 0, manual = 0, conflicts = 0
        public var lastUpdate: Date?
        public var lastSource: String?
        public var sources: [SourceStatus] = []
        public init() {}
    }

    private let dir: URL
    private let seeds: [HostProtocol: URL]
    private let lock = NSLock()
    private var _items: [HostProtocol: [HostEntry]] = [:]
    private var _status: [HostProtocol: Status] = [:]
    private var errors: [String: String] = [:]

    /// Identificación para DVRef (anónima): indicativo y contacto que el usuario configura. Sin ellos, DVRef no se consulta.
    public var dvrefCallsign = ""
    public var dvrefContact = ""

    public init(directory: URL, seeds: [HostProtocol: URL] = [:]) {
        self.dir = directory; self.seeds = seeds
        try? FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        for p in HostProtocol.allCases { reload(p) }
    }

    var sourcesDir: URL { dir.appendingPathComponent("fuentes-hosts") }
    func manualURL(_ p: HostProtocol) -> URL { dir.appendingPathComponent("\(p.rawValue.uppercased())Hosts.manual.json") }
    var disabledURL: URL { dir.appendingPathComponent("HostSources.disabled.json") }
    var userSourcesURL: URL { dir.appendingPathComponent("HostSources.user.json") }
    var verifiedURL: URL { dir.appendingPathComponent("Hosts.verified.json") }
    func cacheURL(_ s: HostSource) -> URL { sourcesDir.appendingPathComponent(s.key + ".data") }
    func previousURL(_ s: HostSource) -> URL { sourcesDir.appendingPathComponent(s.key + ".last-known-good.data") }
    func metaURL(_ s: HostSource) -> URL { sourcesDir.appendingPathComponent(s.key + ".meta.json") }

    public func items(_ p: HostProtocol) -> [HostEntry] { lock.withLock { _items[p] ?? [] } }
    public func status(_ p: HostProtocol) -> Status { lock.withLock { _status[p] ?? Status() } }
    public func find(_ p: HostProtocol, designator: String) -> HostEntry? { items(p).first { $0.designator == designator } }

    // MARK: fuentes

    public func allSources(_ p: HostProtocol) -> [HostSource] {
        let disabled = Set((try? Data(contentsOf: disabledURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
        let user = (try? Data(contentsOf: userSourcesURL)).flatMap { try? JSONDecoder().decode([HostSource].self, from: $0) } ?? []
        return (Self.builtinSources + user.map { var u = $0; u.userDefined = true; u.official = false; return u })
            .filter { $0.proto == p }
            .map { var x = $0; x.enabled = !disabled.contains(x.id); return x }
            .enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }

    public func setEnabled(_ s: HostSource, _ on: Bool) throws {
        var d = Set((try? Data(contentsOf: disabledURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
        if on { d.remove(s.id) } else { d.insert(s.id) }
        try JSONEncoder().encode(d.sorted()).write(to: disabledURL, options: .atomic)
        reload(s.proto)
    }

    public func addSource(name: String, url: String, proto: HostProtocol) throws {
        if let e = M17DirectorySource.validateURL(url) { throw DirectoryError.network(e) }
        var user = (try? Data(contentsOf: userSourcesURL)).flatMap { try? JSONDecoder().decode([HostSource].self, from: $0) } ?? []
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !allSources(proto).contains(where: { $0.url == u }) else { return }
        user.append(HostSource(name: name.isEmpty ? (URL(string: u)?.host ?? u) : name, url: u, proto: proto, format: .indexDiscovery, userDefined: true))
        try JSONEncoder().encode(user).write(to: userSourcesURL, options: .atomic)
        reload(proto)
    }

    // MARK: destinos verificados

    private func verified() -> [String: String] {
        (try? Data(contentsOf: verifiedURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    /// Tras un enlace correcto, la dirección queda fijada frente a fuentes HTTP.
    public func markVerified(_ e: HostEntry) {
        var v = verified(); v[e.id] = "\(e.host)|\(e.port)"
        try? JSONEncoder().encode(v).write(to: verifiedURL, options: .atomic)
    }

    // MARK: carga y fusión

    struct Meta: Codable { var date: Date; var source: String; var entries: Int; var generated: String?; var resolvedFile: String?; var nextAllowed: Date? }

    private func readMeta(_ s: HostSource) -> Meta? { (try? Data(contentsOf: metaURL(s))).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) } }

    private func cachedEntries(_ s: HostSource) -> [HostEntry] {
        guard let d = try? Data(contentsOf: cacheURL(s)) else { return [] }
        let fmt = s.format == .indexDiscovery ? (HostParser.sniffFormat(d, proto: s.proto) ?? .ysfText) : s.format
        if fmt == .dvrefJSON { return (try? HostParser.parseDVRef(d, proto: s.proto).entries) ?? [] }
        return HostParser.parse(String(decoding: d, as: UTF8.self), proto: s.proto, format: fmt).entries
    }

    public func reload(_ p: HostProtocol) {
        var map: [String: HostEntry] = [:], order: [String] = []
        var conflicts = 0
        let ver = verified()
        func add(_ list: [HostEntry], insecure: Bool) {
            for e in list {
                if var have = map[e.designator] {
                    if !have.host.isEmpty, have.host.lowercased() != e.host.lowercased() || have.port != e.port {
                        if have.conflict == nil { conflicts += 1 }
                        have.conflict = "\(e.source ?? "otra fuente"): \(e.host):\(e.port) (no aplicado)"
                        map[e.designator] = have
                    }
                    if have.name.isEmpty && !e.name.isEmpty { have.name = e.name; have.info = e.info; map[e.designator] = have }
                    if have.country == nil, let c = e.country { have.country = c; map[e.designator] = have }
                    continue
                }
                var n = e
                if insecure, let v = ver[e.id], v.lowercased() != "\(e.host.lowercased())|\(e.port)" {
                    let parts = v.split(separator: "|")
                    if parts.count == 2, let port = UInt16(parts[1]) {
                        n.conflict = "\(e.source ?? "HTTP"): \(e.host):\(e.port) (no aplicado: destino verificado)"
                        n.host = String(parts[0]); n.port = port; conflicts += 1
                    }
                }
                n.insecureOnly = insecure ? true : nil
                map[e.designator] = n; order.append(e.designator)
            }
        }
        let manual = manualEntries(p)
        add(manual, insecure: false)
        var statuses: [SourceStatus] = []
        var lastDate: Date?, lastSource: String?
        let errs = lock.withLock { errors }
        var anyCache = false
        for s in allSources(p) {
            let meta = readMeta(s)
            var st = SourceStatus(id: s.id, name: s.name, url: s.url, proto: p, https: s.isHTTPS, official: s.official, enabled: s.enabled, userDefined: s.userDefined)
            st.fetched = meta?.date; st.generated = meta?.generated; st.resolvedFile = meta?.resolvedFile; st.nextAllowed = meta?.nextAllowed
            st.lastError = errs[s.id]
            if s.enabled {
                let e = cachedEntries(s).map { var x = $0; x.source = s.name + (s.isHTTPS ? "" : " (HTTP)"); return x }
                st.entries = e.count
                if !e.isEmpty {
                    anyCache = true
                    add(e, insecure: !s.isHTTPS)
                    if let m = meta, lastDate == nil || m.date > lastDate! { lastDate = m.date; lastSource = s.name }
                }
            }
            statuses.append(st)
        }
        if !anyCache, let sd = seeds[p], let d = try? Data(contentsOf: sd) {
            let fmt: HostFormat = p == .ysf ? .ysfText : p == .fcs ? .fcsText : p == .allstar ? .allmonText : .tgHostPort
            add(HostParser.parse(String(decoding: d, as: UTF8.self), proto: p, format: fmt).entries.map { var x = $0; x.source = "semilla incluida"; return x },
                insecure: false)
        }
        let sorted = order.compactMap { map[$0] }.sorted { (Int($0.designator) ?? 0, $0.designator) < (Int($1.designator) ?? 0, $1.designator) }
        lock.withLock {
            _items[p] = sorted
            var st = Status()
            st.entries = sorted.count; st.manual = manual.count; st.conflicts = conflicts
            st.lastUpdate = lastDate; st.lastSource = lastSource; st.sources = statuses
            _status[p] = st
        }
    }

    /// Valida datos ya descargados de una fuente y, si pasan, sustituye SOLO su copia de forma atómica.
    public func accept(_ data: Data, from s: HostSource, resolvedFile: String? = nil, nextAllowed: Date? = nil) throws {
        let prev = cachedEntries(s).count
        let fmt: HostFormat
        if s.format == .indexDiscovery {
            guard let f = HostParser.sniffFormat(data, proto: s.proto) else { throw DirectoryError.html }
            fmt = f
        } else { fmt = s.format }
        let (entries, generated) = try HostParser.validate(data, proto: s.proto, format: fmt, previous: prev, maxBytes: s.proto.maxBytes)
        let fm = FileManager.default
        if fm.fileExists(atPath: cacheURL(s).path) {
            _ = try? fm.removeItem(at: previousURL(s))
            try? fm.copyItem(at: cacheURL(s), to: previousURL(s))
        }
        try data.write(to: cacheURL(s), options: .atomic)
        let meta = Meta(date: Date(), source: s.name, entries: entries.count, generated: generated, resolvedFile: resolvedFile, nextAllowed: nextAllowed)
        try JSONEncoder().encode(meta).write(to: metaURL(s), options: .atomic)
        lock.withLock { errors[s.id] = nil }
        reload(s.proto)
    }

    private func noteError(_ s: HostSource, _ text: String) { lock.withLock { errors[s.id] = "\(s.name): \(text)" } }

    private func saveNextAllowed(_ s: HostSource, _ date: Date) {
        var m = readMeta(s) ?? Meta(date: .distantPast, source: s.name, entries: 0)
        m.nextAllowed = date
        try? JSONEncoder().encode(m).write(to: metaURL(s), options: .atomic)
    }

    /// Descarga las fuentes activas de un protocolo operativo. Devuelve true si al menos una se actualizó.
    public func update(_ p: HostProtocol, session: URLSession = .shared, version: String = "0.5") async -> Bool {
        guard p.operational else { return false }
        var any = false
        let ua = "HP6ELA-DigitalVoice-Native/\(version)"
        for s in allSources(p) where s.enabled {
            guard let url = URL(string: s.url) else { continue }
            do {
                switch s.format {
                case .dvrefJSON:
                    let call = dvrefCallsign.trimmingCharacters(in: .whitespaces), contact = dvrefContact.trimmingCharacters(in: .whitespaces)
                    guard !call.isEmpty, !contact.isEmpty else { throw DirectoryError.network("DVRef exige indicativo y contacto (Ajustes → Directorios)") }
                    if let next = readMeta(s)?.nextAllowed, next > Date() {
                        throw DirectoryError.network("DVRef: siguiente consulta permitida a las \(next.formatted(date: .omitted, time: .shortened))")
                    }
                    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                    req.setValue(ua, forHTTPHeaderField: "User-Agent")
                    req.setValue(call, forHTTPHeaderField: "X-DVRef-Callsign")
                    req.setValue(contact, forHTTPHeaderField: "X-DVRef-Contact")
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    let (data, resp) = try await session.data(for: req)
                    let http = resp as? HTTPURLResponse
                    let code = http?.statusCode ?? 0
                    if code == 429 {
                        let secs = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 6 * 3600
                        saveNextAllowed(s, Date().addingTimeInterval(secs))
                        throw DirectoryError.http(429)
                    }
                    guard code == 200 else { throw DirectoryError.http(code) }
                    try accept(data, from: s, nextAllowed: Date().addingTimeInterval(6 * 3600))
                case .indexDiscovery:
                    let (idx, r1) = try await fetch(url, session: session, ua: ua)
                    guard (r1 as? HTTPURLResponse)?.statusCode == 200 else { throw DirectoryError.http((r1 as? HTTPURLResponse)?.statusCode ?? 0) }
                    let links = HostParser.indexLinks(String(decoding: idx.prefix(1_048_576), as: UTF8.self))
                    guard let file = HostParser.pickFile(links, proto: p), let fileURL = URL(string: file, relativeTo: url)?.absoluteURL else {
                        throw DirectoryError.network("el índice no contiene un listado \(p.title) reconocible")
                    }
                    let (data, r2) = try await fetch(fileURL, session: session, ua: ua)
                    guard (r2 as? HTTPURLResponse)?.statusCode == 200 else { throw DirectoryError.http((r2 as? HTTPURLResponse)?.statusCode ?? 0) }
                    try accept(data, from: s, resolvedFile: file)
                default:
                    let (data, r) = try await fetch(url, session: session, ua: ua)
                    guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw DirectoryError.http((r as? HTTPURLResponse)?.statusCode ?? 0) }
                    try accept(data, from: s)
                }
                any = true
            } catch {
                noteError(s, DirectoryError.describe(error))
            }
        }
        reload(p)
        return any
    }

    private func fetch(_ url: URL, session: URLSession, ua: String) async throws -> (Data, URLResponse) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        return try await session.data(for: req)
    }

    // MARK: entradas manuales

    public func manualEntries(_ p: HostProtocol) -> [HostEntry] {
        guard let d = try? Data(contentsOf: manualURL(p)), let e = try? JSONDecoder().decode([HostEntry].self, from: d) else { return [] }
        return e.map { var x = $0; x.manual = true; x.source = "manual"; return x }
    }

    public func saveManual(_ e: HostEntry) throws {
        guard HostParser.validDesignator(e.proto, e.designator), HostParser.isValidHost(e.host), e.port > 0 else { throw DirectoryError.invalidEntry }
        var all = manualEntries(e.proto).filter { $0.designator != e.designator }
        var n = e; n.manual = true
        all.append(n)
        try JSONEncoder().encode(all).write(to: manualURL(e.proto), options: .atomic)
        reload(e.proto)
    }

    public func removeManual(_ p: HostProtocol, designator: String) throws {
        let all = manualEntries(p).filter { $0.designator != designator }
        try JSONEncoder().encode(all).write(to: manualURL(p), options: .atomic)
        reload(p)
    }

    /// Búsqueda por designador, nombre, descripción, país o dirección (sin mayúsculas ni acentos).
    public func search(_ p: HostProtocol, _ q: String) -> [HostEntry] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return items(p) }
        let o: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return items(p).filter {
            $0.designator.range(of: t, options: o) != nil || $0.name.range(of: t, options: o) != nil || $0.info.range(of: t, options: o) != nil
                || ($0.country ?? "").range(of: t, options: o) != nil || $0.host.range(of: t, options: o) != nil
        }
    }

    /// Orden sugerido para listas: Panamá, Latinoamérica, España y el resto.
    public static func regionRank(_ e: HostEntry) -> Int {
        let latam: Set<String> = ["AR", "BO", "BR", "CL", "CO", "CR", "CU", "DO", "EC", "GT", "HN", "MX", "NI", "PE", "PR", "PY", "SV", "UY", "VE"]
        let up = (e.country ?? "").uppercased()
        if up == "PA" { return 0 }
        if latam.contains(up) { return 1 }
        if up == "ES" { return 2 }
        return 3
    }
}
