// SPDX-License-Identifier: GPL-3.0-or-later
// M17 reflector directory with the HostGuard rules (HP6ELA-M17 1.0.2) carried over to the client:
//  - download to memory, require HTTP 200, bounded size, reject HTML/error pages, empty lists, too many invalid
//    records and sudden drops in the record count;
//  - only then replace that source's cache atomically, keeping the last known good copy;
//  - load priority: user entries > valid caches > seed bundled with the app.
//
// 0.8.1 (directory audit, 2026-12-19):
//  - Designators: the official M17 Project list (DVRef) combines three families: mrefd "M17-XXX", URFD reflectors with
//    M17 enabled "URFxxx" and Vexillium instances "VEXx…" (1–6 characters). Up to 0.8.0 only "M17-XXX" was accepted,
//    so the 64 URF + 5 VEX lines of the official list (69 of 250) were rejected and the whole source was discarded.
//  - Two independent parsers: plain text (G4KLX/DVRef/Pi-Star: "NAME  ADDRESS  PORT [description]") and the official
//    JSON (`_metadata` + `reflectors[]`, with dns/ipv4/ipv6 for each reflector).
//  - Strict address validation: IPv4 (dotted quad 0–255), IPv6 (inet_pton, no zone), DNS names (RFC 1123 labels) and
//    ports 1–65535. Every rejected record keeps its line number and a reason.
//  - Merge: two sources agree when the port is the same and one of the known addresses matches (the JSON carries both
//    the DNS name and its IP). A source whose list was generated more than `staleAfter` ago is demoted below the
//    fresh ones, but an HTTP mirror never goes ahead of an HTTPS source. Manual entries and verified destinations are
//    never overwritten: the difference is recorded as a discrepancy.
import Foundation

// MARK: - Model

public enum M17DesignatorFamily: String, Codable, Sendable, CaseIterable {
    case mrefd, urfd, vex
    public var title: String {
        switch self {
        case .mrefd: return "mrefd"
        case .urfd: return "URFD (M17)"
        case .vex: return "VEX"
        }
    }
}

public struct M17Reflector: Identifiable, Hashable, Codable, Sendable {
    public enum Origin: String, Codable, Sendable { case user, cache, seed }
    public var name: String         // M17-XXX, URFxxx or VEXx…
    public var host: String
    public var port: UInt16
    public var info: String
    public var origin: Origin
    /// List it comes from (source name); nil in old entries.
    public var source: String?
    /// Only an unencrypted HTTP source publishes it.
    public var insecureOnly: Bool?
    /// Another source publishes a different destination (not applied).
    public var conflict: String?
    /// Other addresses known to be the same destination (the official JSON publishes DNS name, IPv4 and IPv6).
    public var addresses: [String]?
    public var country: String?
    /// Only a source whose list is out of date publishes it.
    public var staleOnly: Bool?
    /// The port is not published by DVRef for URFD reflectors: 17000 is the default assumed by the official list.
    public var assumedPort: Bool?
    public var id: String { name }
    public var family: M17DesignatorFamily? { M17Designator.family(name) }
    public init(name: String, host: String, port: UInt16, info: String = "", origin: Origin, source: String? = nil) {
        self.name = name; self.host = host; self.port = port; self.info = info; self.origin = origin; self.source = source
    }
    /// Every address that identifies this destination (lowercased).
    public var knownAddresses: Set<String> { Set(([host] + (addresses ?? [])).map { $0.lowercased() }) }
}

public enum DirectoryError: Error, Equatable, LocalizedError {
    case http(Int), tooLarge(Int), html, tooFew(Int), tooManyInvalid(Int, Int), suddenDrop(Int, Int), network(String), invalidEntry
    case malformed(String)
    public var errorDescription: String? {
        switch self {
        case .http(let c): return "respuesta HTTP \(c)"
        case .tooLarge(let n): return "respuesta demasiado grande (\(n) bytes)"
        case .html: return "la respuesta es una página HTML o de error, no un directorio"
        case .tooFew(let n): return "solo \(n) reflectores válidos"
        case .tooManyInvalid(let bad, let total): return "\(bad) líneas inválidas de \(total)"
        case .suddenDrop(let n, let prev): return "caída brusca: \(n) reflectores frente a \(prev) de la copia válida"
        case .network(let s): return "red: \(s)"
        case .invalidEntry: return "entrada no válida (designador M17-XXX, URFxxx o VEXxxx, dirección IPv4/IPv6/DNS y puerto 1–65535)"
        case .malformed(let s): return "formato no válido: \(s)"
        }
    }

    /// Readable text for a download error. App Transport Security and TLS failures get their own wording, because
    /// "the resource could not be loaded" does not tell the operator that the source needs HTTPS or a valid certificate.
    public static func describe(_ error: Error) -> String {
        if let d = error as? DirectoryError { return d.localizedDescription }
        if let u = error as? URLError {
            switch u.code {
            case .appTransportSecurityRequiresSecureConnection:
                return "bloqueada por App Transport Security: el dominio no admite HTTP sin cifrar en esta app (use HTTPS)"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                return "certificado TLS no válido para este servidor (\(u.code.rawValue))"
            case .timedOut: return "tiempo de espera agotado"
            case .cannotFindHost, .dnsLookupFailed: return "no se pudo resolver el nombre del servidor"
            case .notConnectedToInternet, .networkConnectionLost: return "sin conexión a Internet"
            default: break
            }
        }
        return error.localizedDescription
    }
}

// MARK: - Validation

public enum M17Designator {
    static let rx = try! NSRegularExpression(pattern: "^(M17-[A-Z0-9]{3}|URF[A-Z0-9]{3}|VEX[A-Z0-9]{1,6})$")
    public static func family(_ s: String) -> M17DesignatorFamily? {
        guard rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil else { return nil }
        if s.hasPrefix("M17-") { return .mrefd }
        return s.hasPrefix("URF") ? .urfd : .vex
    }
}

public enum M17HostKind: String, Codable, Sendable { case ipv4, ipv6, dns }

public enum M17HostValidator {
    /// Trims, removes IPv6 brackets and a final dot, lowercases. nil if it is not a valid address.
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("["), s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
        if s.hasSuffix("."), !s.contains(":") { s = String(s.dropLast()) }
        s = s.lowercased()
        return kind(s) == nil ? nil : s
    }

    public static func kind(_ s: String) -> M17HostKind? {
        guard !s.isEmpty, s.utf8.count <= 253 else { return nil }
        if s.contains(":") { return isIPv6(s) ? .ipv6 : nil }
        if isIPv4(s) { return .ipv4 }
        return isDNSName(s) ? .dns : nil
    }

    public static func isIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for p in parts {
            guard (1...3).contains(p.count), p.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(p), v <= 255 else { return false }
            if p.count > 1 && p.first == "0" { return false }     // "010" is ambiguous (octal in some resolvers)
        }
        return true
    }

    public static func isIPv6(_ s: String) -> Bool {
        guard !s.contains("%"), s.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return false }
        var a = in6_addr()
        return s.withCString { inet_pton(AF_INET6, $0, &a) } == 1
    }

    /// RFC 1123 host name: labels of 1–63 letters, digits or hyphens, no hyphen at either end. The last label may
    /// not be all digits, so "1.2.3.999" is a malformed IPv4 address and not a host name.
    public static func isDNSName(_ s: String) -> Bool {
        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        for l in labels {
            guard (1...63).contains(l.count), l.first != "-", l.last != "-",
                  l.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
        }
        return !(labels.last!.allSatisfy { $0.isNumber })
    }

    public static func isValidPort(_ p: Int) -> Bool { (1...65535).contains(p) }
}

// MARK: - Parse report

public enum M17HostsFormat: String, Codable, Sendable { case text, json
    public var title: String { self == .json ? "JSON" : "TXT" }
}

public enum M17RejectReason: String, Codable, Sendable, CaseIterable {
    case fields, designator, host, port, noAddress, record, duplicate
    public var title: String {
        switch self {
        case .fields: return "faltan campos"
        case .designator: return "designador no reconocido"
        case .host: return "dirección no válida"
        case .port: return "puerto no válido"
        case .noAddress: return "sin dirección"
        case .record: return "registro mal formado"
        case .duplicate: return "designador repetido"
        }
    }
}

public struct M17Rejection: Codable, Hashable, Sendable {
    /// Line in the text file, or record number (1-based) in the JSON.
    public var line: Int
    public var text: String
    public var reason: M17RejectReason
    public init(line: Int, text: String, reason: M17RejectReason) {
        self.line = line; self.text = String(text.prefix(120)); self.reason = reason
    }
}

public struct M17ParseReport: Sendable {
    public var format: M17HostsFormat
    public var entries: [M17Reflector] = []
    /// Records discarded as invalid (they count against the HostGuard ratio).
    public var rejected: [M17Rejection] = []
    /// Repeated designators (the first occurrence wins; not counted as invalid).
    public var duplicates: [M17Rejection] = []
    public var generated: String?
    public var generatedDate: Date?
    public var invalid: Int { rejected.count }
    public var total: Int { entries.count + rejected.count }
    public var reasonCounts: [M17RejectReason: Int] { rejected.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 } }
    /// "designador no reconocido: 64 · puerto no válido: 2"
    public var reasonSummary: String {
        reasonCounts.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map { "\($0.key.title): \($0.value)" }
            .joined(separator: " · ")
    }

    static func parseDate(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        for p in ["yyyy-MM-dd HH:mm:ss 'UTC'", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            f.dateFormat = p
            if let d = f.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }
}

/// Plain-text parser (G4KLX/DVRef and Pi-Star): "NAME  ADDRESS  PORT [description]"; '#' and ';' start comments.
public enum M17TextHostsParser {
    public static func parse(_ text: String, origin: M17Reflector.Origin) -> M17ParseReport {
        var r = M17ParseReport(format: .text)
        var seen = Set<String>()
        var lineNo = 0
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            lineNo += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let first = line.first else { continue }
            if first == "#" || first == ";" {
                let t = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if r.generated == nil, t.lowercased().hasPrefix("generated:") {
                    r.generated = String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces)
                    r.generatedDate = M17ParseReport.parseDate(r.generated)
                }
                continue
            }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 3 else { r.rejected.append(.init(line: lineNo, text: line, reason: .fields)); continue }
            let name = f[0].uppercased()
            guard let family = M17Designator.family(name) else { r.rejected.append(.init(line: lineNo, text: line, reason: .designator)); continue }
            guard let host = M17HostValidator.normalize(f[1]) else { r.rejected.append(.init(line: lineNo, text: line, reason: .host)); continue }
            guard let p = Int(f[2]), M17HostValidator.isValidPort(p) else { r.rejected.append(.init(line: lineNo, text: line, reason: .port)); continue }
            guard seen.insert(name).inserted else { r.duplicates.append(.init(line: lineNo, text: line, reason: .duplicate)); continue }
            var e = M17Reflector(name: name, host: host, port: UInt16(p), info: String(f.dropFirst(3).joined(separator: " ").prefix(60)), origin: origin)
            if family == .urfd { e.assumedPort = true }
            r.entries.append(e)
        }
        return r
    }
}

/// Parser for the official JSON (M17-Project/hostfiles, `scripts/build_hostfiles.py`):
/// `{"_metadata": {"generated": …}, "reflectors": [{"designator", "name", "dns", "ipv4", "ipv6", "port", "country",
/// "ip_source", "source", …}]}`. Unknown keys are ignored; a record without any valid address is rejected.
public enum M17JSONHostsParser {
    public static func parse(_ data: Data, origin: M17Reflector.Origin) throws -> M17ParseReport {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DirectoryError.malformed("JSON no legible o sin objeto raíz")
        }
        guard let list = root["reflectors"] as? [Any] else { throw DirectoryError.malformed("JSON sin la lista «reflectors»") }
        var r = M17ParseReport(format: .json)
        if let meta = root["_metadata"] as? [String: Any], let g = meta["generated"] as? String {
            r.generated = g; r.generatedDate = M17ParseReport.parseDate(g)
        }
        var seen = Set<String>()
        for (i, item) in list.enumerated() {
            let n = i + 1
            guard let o = item as? [String: Any] else { r.rejected.append(.init(line: n, text: "registro \(n)", reason: .record)); continue }
            let rawName = (o["designator"] as? String) ?? ""
            let label = rawName.isEmpty ? "registro \(n)" : rawName
            let name = rawName.uppercased()
            guard let family = M17Designator.family(name) else { r.rejected.append(.init(line: n, text: label, reason: .designator)); continue }
            let port: Int? = (o["port"] as? Int) ?? (o["port"] as? String).flatMap { Int($0) }
            guard let p = port, M17HostValidator.isValidPort(p) else { r.rejected.append(.init(line: n, text: label, reason: .port)); continue }
            func addr(_ k: String, _ kind: M17HostKind) -> String? {
                guard let s = o[k] as? String, let v = M17HostValidator.normalize(s), M17HostValidator.kind(v) == kind else { return nil }
                return v
            }
            let dns = addr("dns", .dns), v4 = addr("ipv4", .ipv4), v6 = addr("ipv6", .ipv6)
            let declared = ["dns", "ipv4", "ipv6"].contains { key in !((o[key] as? String) ?? "").isEmpty }
            // A static IP is authoritative; an IP that DVRef resolved from the DNS name may change, the name does not.
            let ordered = (o["ip_source"] as? String) == "static" ? [v4, v6, dns] : [dns, v4, v6]
            guard let host = ordered.compactMap({ $0 }).first else {
                r.rejected.append(.init(line: n, text: label, reason: declared ? .host : .noAddress)); continue
            }
            guard seen.insert(name).inserted else { r.duplicates.append(.init(line: n, text: label, reason: .duplicate)); continue }
            let title = ((o["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            var e = M17Reflector(name: name, host: host, port: UInt16(p), info: String(title.prefix(60)), origin: origin)
            let others = [dns, v4, v6].compactMap { $0 }.filter { $0 != host }
            e.addresses = others.isEmpty ? nil : others
            if let c = o["country"] as? String, c.count == 2 { e.country = c.uppercased() }
            if family == .urfd || (o["source"] as? String) == "urfd" { e.assumedPort = true }
            r.entries.append(e)
        }
        return r
    }
}

public enum M17DirectoryParser {
    public static func isValidName(_ s: String) -> Bool { M17Designator.family(s) != nil }
    public static func isValidHost(_ s: String) -> Bool { M17HostValidator.normalize(s) != nil }

    /// Text format. Returns the valid entries (the first occurrence of each name wins) and the number of invalid lines.
    public static func parse(_ text: String, origin: M17Reflector.Origin) -> (entries: [M17Reflector], invalid: Int) {
        let r = M17TextHostsParser.parse(text, origin: origin)
        return (r.entries, r.invalid)
    }

    static let htmlRx = try! NSRegularExpression(pattern: "<\\s*(!doctype|html|head|body|title|center|h1|hr|script|meta)\\b|403 forbidden|404 not found",
                                                 options: [.caseInsensitive])

    public static func report(_ data: Data, format: M17HostsFormat, origin: M17Reflector.Origin = .cache) throws -> M17ParseReport {
        switch format {
        case .text: return M17TextHostsParser.parse(String(decoding: data, as: UTF8.self), origin: origin)
        case .json: return try M17JSONHostsParser.parse(data, origin: origin)
        }
    }

    /// HostGuard validation. `previous` is the number of entries of the last valid copy (0 if none).
    public static func validateReport(_ data: Data, format: M17HostsFormat, previous: Int, minRecords: Int = 20, invalidRatio: Double = 0.10,
                                      dropRatio: Double = 0.5, maxBytes: Int = 1_048_576) throws -> M17ParseReport {
        guard data.count <= maxBytes else { throw DirectoryError.tooLarge(data.count) }
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        if htmlRx.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil { throw DirectoryError.html }
        let r = try report(data, format: format)
        try check(r, previous: previous, minRecords: minRecords, invalidRatio: invalidRatio, dropRatio: dropRatio)
        return r
    }

    static func check(_ r: M17ParseReport, previous: Int, minRecords: Int = 20, invalidRatio: Double = 0.10, dropRatio: Double = 0.5) throws {
        guard r.entries.count >= min(minRecords, max(1, previous)) else { throw DirectoryError.tooFew(r.entries.count) }
        if Double(r.invalid) > invalidRatio * Double(r.total) { throw DirectoryError.tooManyInvalid(r.invalid, r.total) }
        if previous > 0 && Double(r.entries.count) < dropRatio * Double(previous) { throw DirectoryError.suddenDrop(r.entries.count, previous) }
    }

    /// Text-format validation (API kept from 0.2).
    public static func validate(_ data: Data, previous: Int, minRecords: Int = 20, invalidRatio: Double = 0.10,
                                dropRatio: Double = 0.5, maxBytes: Int = 1_048_576) throws -> [M17Reflector] {
        try validateReport(data, format: .text, previous: previous, minRecords: minRecords, invalidRatio: invalidRatio,
                           dropRatio: dropRatio, maxBytes: maxBytes).entries
    }
}

// MARK: - Sources

/// A directory source. User sources are set up in Settings without recompiling.
public struct M17DirectorySource: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var url: String
    public var official: Bool
    public var enabled: Bool
    public var userDefined: Bool
    /// nil: deduced from the URL (".json" → JSON, otherwise text).
    public var format: M17HostsFormat?
    /// Service known to be closed or about to close: disabled by default, kept so a user choice is not lost.
    public var retired: Bool?
    public var note: String?
    public var id: String { url }
    public init(name: String, url: String, official: Bool = false, enabled: Bool = true, userDefined: Bool = false,
                format: M17HostsFormat? = nil, retired: Bool? = nil, note: String? = nil) {
        self.name = name; self.url = url; self.official = official; self.enabled = enabled; self.userDefined = userDefined
        self.format = format; self.retired = retired; self.note = note
    }
    public var isHTTPS: Bool { url.lowercased().hasPrefix("https://") }
    public var effectiveFormat: M17HostsFormat {
        format ?? (URL(string: url)?.pathExtension.lowercased() == "json" ? .json : .text)
    }
    /// 0 official HTTPS · 1 other HTTPS · 2 unencrypted HTTP (never ahead of an HTTPS source).
    public var rank: Int { isHTTPS ? (official ? 0 : 1) : 2 }
    var key: String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        let k = String(url.lowercased().map { allowed.contains($0) ? $0 : "-" })
        return String(k.suffix(80))
    }
    /// Checks a mirror URL before saving it.
    public static func validateURL(_ s: String) -> String? {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), let scheme = u.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let h = u.host, !h.isEmpty else { return "URL no válida (http o https con nombre de servidor)" }
        return nil
    }
}

/// One difference between sources for the same designator.
public struct M17Discrepancy: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case port, address, hostForm, verifiedKept, manualKept
        public var title: String {
            switch self {
            case .port: return "puerto distinto"
            case .address: return "dirección distinta"
            case .hostForm: return "nombre DNS frente a IP (no comprobable sin resolver)"
            case .verifiedKept: return "se conserva el destino verificado"
            case .manualKept: return "se conserva la entrada manual"
            }
        }
    }
    public var name: String
    public var kind: Kind
    public var kept: String          // "source: host:port"
    public var other: String         // "source: host:port"
    public var otherStale: Bool
    public var otherInsecure: Bool
    public var id: String { "\(name)|\(other)" }
    /// Discrepancies that the operator should look at (DNS-vs-IP differences between HTTPS lists are expected).
    public var counts: Bool { kind != .hostForm }
}

/// On-disk store (Application Support): valid copy per source, previous copy, user entries and verified destinations.
public final class M17DirectoryStore: @unchecked Sendable {
    static let refcheckURL = "https://hostfiles.refcheck.radio/M17Hosts.txt"
    public static let builtinSources: [M17DirectorySource] = [
        M17DirectorySource(name: "M17 Project TXT (datos DVRef)", url: "https://m17-project.github.io/hostfiles/M17Hosts.txt", official: true),
        M17DirectorySource(name: "M17 Project JSON (datos DVRef)", url: "https://m17-project.github.io/hostfiles/M17Hosts.json", official: true,
                           format: .json),
        M17DirectorySource(name: "kn4oqw", url: "https://hostfiles.kn4oqw.com/M17Hosts.txt",
                           note: "Copia del archivo de Pi-Star; puede ir atrasada respecto a la original."),
        M17DirectorySource(name: "Pi-Star", url: "https://www.pistar.uk/downloads/M17_Hosts.txt"),
        M17DirectorySource(name: "refcheck", url: refcheckURL, retired: true,
                           note: "Servicio retirado: HTTP 404 desde noviembre de 2026 (TXT y JSON); cierra el 01/01/2027. Desactivada por defecto."),
        M17DirectorySource(name: "Espejo HP3ICC (HTTP)", url: "http://datafiles.2ham.link:8888/downloads/M17Hosts.txt",
                           note: "Sin HTTPS válido (el certificado del puerto 443 es de otro nombre). Excepción ATS limitada a datafiles.2ham.link."),
    ]
    /// Built-in sources that start disabled; the user can enable them (the choice is kept).
    static let defaultDisabled: Set<String> = [refcheckURL]
    /// 0.3.x compatibility.
    public static var sources: [URL] { builtinSources.compactMap { URL(string: $0.url) } }

    public struct SourceStatus: Equatable, Sendable, Identifiable {
        public var id: String { url }
        public var name: String, url: String
        public var https: Bool, official: Bool, enabled: Bool, userDefined: Bool
        public var format = M17HostsFormat.text
        public var retired = false
        public var note: String?
        /// Valid copy in use.
        public var entries = 0
        public var rejected = 0
        public var duplicates = 0
        public var rejectReasons = ""
        public var rejectSamples: [M17Rejection] = []
        public var fetched: Date?
        public var generated: String?      // "# Generated:" header or `_metadata.generated`
        public var generatedDate: Date?
        /// Age of the list (generation date, or download date when the list carries none).
        public var age: TimeInterval?
        public var stale = false
        public var lastError: String?
        public var lastAttempt: Date?
        /// Result of the last rejected attempt, when the list itself was readable.
        public var attemptValid: Int?
        public var attemptRejected: Int?
        public var attemptReasons: String?
        public var attemptSamples: [M17Rejection] = []
        /// The last attempt failed and the previous valid copy is still in use.
        public var usingLastGood: Bool { lastError != nil && entries > 0 }
    }
    public struct Status: Equatable, Sendable {
        public var entries = 0, user = 0
        public var loadedFrom: M17Reflector.Origin?
        public var lastUpdate: Date?
        public var lastSource: String?
        public var lastError: String?
        /// Discrepancies worth reviewing (excludes DNS-vs-IP differences between HTTPS lists).
        public var conflicts = 0
        public var discrepancies: [M17Discrepancy] = []
        public var sources: [SourceStatus] = []
        public var families: [M17DesignatorFamily: Int] = [:]
        public init() {}
    }

    private let dir: URL
    private let seedURL: URL?
    private let lock = NSLock()
    private var _items: [M17Reflector] = []
    private var _status = Status()
    /// A list generated more than this long ago is demoted below fresh lists.
    public let staleAfter: TimeInterval
    private let now: @Sendable () -> Date

    public init(directory: URL, seedURL: URL?, staleAfter: TimeInterval = 7 * 86_400, now: @escaping @Sendable () -> Date = { Date() }) {
        self.dir = directory; self.seedURL = seedURL; self.staleAfter = staleAfter; self.now = now
        try? FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        migrateLegacyCache()
        reload()
    }

    var sourcesDir: URL { dir.appendingPathComponent("fuentes") }
    var userURL: URL { dir.appendingPathComponent("M17Hosts.user.json") }
    var userSourcesURL: URL { dir.appendingPathComponent("M17Sources.user.json") }
    var disabledURL: URL { dir.appendingPathComponent("M17Sources.disabled.json") }
    var enabledURL: URL { dir.appendingPathComponent("M17Sources.enabled.json") }
    var verifiedURL: URL { dir.appendingPathComponent("M17Hosts.verified.json") }
    var legacyCacheURL: URL { dir.appendingPathComponent("M17Hosts.txt") }
    private func ext(_ s: M17DirectorySource) -> String { s.effectiveFormat == .json ? "json" : "txt" }
    func cacheURL(_ s: M17DirectorySource) -> URL { sourcesDir.appendingPathComponent("\(s.key).\(ext(s))") }
    func previousURL(_ s: M17DirectorySource) -> URL { sourcesDir.appendingPathComponent("\(s.key).last-known-good.\(ext(s))") }
    func metaURL(_ s: M17DirectorySource) -> URL { sourcesDir.appendingPathComponent(s.key + ".meta.json") }
    func attemptURL(_ s: M17DirectorySource) -> URL { sourcesDir.appendingPathComponent(s.key + ".attempt.json") }

    public var items: [M17Reflector] { lock.withLock { _items } }
    public var status: Status { lock.withLock { _status } }

    // MARK: sources

    private func readSet(_ u: URL) -> Set<String> {
        Set((try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
    }

    public func allSources() -> [M17DirectorySource] {
        let disabled = readSet(disabledURL), enabled = readSet(enabledURL)
        let user = (try? Data(contentsOf: userSourcesURL)).flatMap { try? JSONDecoder().decode([M17DirectorySource].self, from: $0) } ?? []
        let all = Self.builtinSources + user.map { var u = $0; u.userDefined = true; u.official = false; return u }
        return all.map { x -> M17DirectorySource in
            var x = x
            x.enabled = disabled.contains(x.url) ? false : (enabled.contains(x.url) || !Self.defaultDisabled.contains(x.url))
            return x
        }
        // Rank first; among equals the JSON goes first (it carries DNS name and IPs, so it recognises both forms).
        .enumerated().sorted { ($0.element.rank, $0.element.effectiveFormat == .json ? 0 : 1, $0.offset)
                             < ($1.element.rank, $1.element.effectiveFormat == .json ? 0 : 1, $1.offset) }.map(\.element)
    }

    public func addSource(name: String, url: String) throws {
        if let e = M17DirectorySource.validateURL(url) { throw DirectoryError.network(e) }
        let u = url.trimmingCharacters(in: .whitespaces)
        var user = (try? Data(contentsOf: userSourcesURL)).flatMap { try? JSONDecoder().decode([M17DirectorySource].self, from: $0) } ?? []
        guard !allSources().contains(where: { $0.url == u }) else { return }
        user.append(M17DirectorySource(name: name.isEmpty ? (URL(string: u)?.host ?? u) : name, url: u, userDefined: true))
        try JSONEncoder().encode(user).write(to: userSourcesURL, options: .atomic)
        reload()
    }

    public func removeSource(url: String) throws {
        let user = ((try? Data(contentsOf: userSourcesURL)).flatMap { try? JSONDecoder().decode([M17DirectorySource].self, from: $0) } ?? [])
            .filter { $0.url != url }
        try JSONEncoder().encode(user).write(to: userSourcesURL, options: .atomic)
        reload()
    }

    public func setEnabled(url: String, _ on: Bool) throws {
        var d = readSet(disabledURL), e = readSet(enabledURL)
        if on {
            d.remove(url)
            if Self.defaultDisabled.contains(url) { e.insert(url) }
        } else {
            d.insert(url); e.remove(url)
        }
        try JSONEncoder().encode(d.sorted()).write(to: disabledURL, options: .atomic)
        try JSONEncoder().encode(e.sorted()).write(to: enabledURL, options: .atomic)
        reload()
    }

    // MARK: verified destinations

    private func verified() -> [String: String] {
        (try? Data(contentsOf: verifiedURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    /// Called by the app after a successful link: that destination is kept against later list changes.
    public func markVerified(_ r: M17Reflector) {
        var v = verified(); v[r.name] = "\(r.host):\(r.port)"
        try? JSONEncoder().encode(v).write(to: verifiedURL, options: .atomic)
    }
    /// The operator accepts the address the lists publish now.
    public func forgetVerified(_ name: String) {
        var v = verified(); v[name] = nil
        try? JSONEncoder().encode(v).write(to: verifiedURL, options: .atomic)
        reload()
    }
    public func verifiedDestination(_ name: String) -> String? { verified()[name] }

    static func splitHostPort(_ v: String) -> (String, UInt16)? {
        guard let i = v.lastIndex(of: ":"), let p = UInt16(v[v.index(after: i)...]) else { return nil }
        return (String(v[..<i]), p)
    }

    // MARK: load and merge

    private struct Meta: Codable {
        var date: Date; var source: String; var entries: Int; var sha256: String?; var generated: String?
        var generatedDate: Date?; var rejected: Int?; var duplicates: Int?; var reasons: String?; var samples: [M17Rejection]?
        var format: M17HostsFormat?
    }
    private struct Attempt: Codable {
        var date: Date; var error: String?; var valid: Int?; var rejected: Int?; var reasons: String?; var samples: [M17Rejection]?
    }

    private func migrateLegacyCache() {
        // The single 0.3.x cache becomes the copy of the official text source; nothing is lost.
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyCacheURL.path), let first = Self.builtinSources.first else { return }
        if !fm.fileExists(atPath: cacheURL(first).path) { try? fm.copyItem(at: legacyCacheURL, to: cacheURL(first)) }
        try? fm.removeItem(at: legacyCacheURL)
    }

    private func cachedReport(_ s: M17DirectorySource) -> M17ParseReport? {
        guard let d = try? Data(contentsOf: cacheURL(s)) else { return nil }
        return try? M17DirectoryParser.report(d, format: s.effectiveFormat)
    }

    public func reload() {
        let t = now()
        var map: [String: M17Reflector] = [:]
        var order: [String] = []
        var discrepancies: [M17Discrepancy] = []
        let ver = verified()
        struct SourceOrigin { var source: String; var stale: Bool; var insecure: Bool }
        var originOf: [String: SourceOrigin] = [:]

        func describe(_ r: M17Reflector, _ src: String) -> String { "\(src): \(r.host):\(r.port)" }
        func note(_ name: String, _ kind: M17Discrepancy.Kind, kept: String, other: String, stale: Bool, insecure: Bool) {
            discrepancies.append(M17Discrepancy(name: name, kind: kind, kept: kept, other: other, otherStale: stale, otherInsecure: insecure))
        }

        func add(_ list: [M17Reflector], source: String, stale: Bool, insecure: Bool) {
            for r in list {
                if var have = map[r.name] {
                    let o = originOf[r.name]
                    if have.port == r.port && !have.knownAddresses.isDisjoint(with: r.knownAddresses) {
                        // Same destination: remember the other spellings so later sources are recognised too.
                        let extra = r.knownAddresses.subtracting(have.knownAddresses)
                        if !extra.isEmpty { have.addresses = (have.addresses ?? []) + extra.sorted() }
                        if have.insecureOnly == true && !insecure { have.insecureOnly = nil }
                        if have.staleOnly == true && !stale { have.staleOnly = nil }
                        map[r.name] = have
                        continue
                    }
                    let kept = describe(have, have.origin == .user ? "manual" : (o?.source ?? have.source ?? "?"))
                    let other = describe(r, stale ? "\(source) (desactualizada)" : source)
                    let kind: M17Discrepancy.Kind
                    if have.origin == .user { kind = .manualKept }
                    else if have.port != r.port { kind = .port }
                    else {
                        // Only comparable when both sides know an address of the same kind (two IPs or two names);
                        // a DNS name against an IP cannot be checked without resolving it.
                        let mine = Set(have.knownAddresses.compactMap { M17HostValidator.kind($0) })
                        let theirs = Set(r.knownAddresses.compactMap { M17HostValidator.kind($0) })
                        kind = mine.isDisjoint(with: theirs) ? .hostForm : .address
                    }
                    note(r.name, kind, kept: kept, other: other, stale: stale, insecure: insecure)
                    // DNS-vs-IP differences between HTTPS lists are the normal Pi-Star/DVRef format difference: they are
                    // listed but not marked. From an unencrypted mirror any difference is marked.
                    if kind != .hostForm || insecure {
                        have.conflict = other + (kind == .hostForm ? " (forma distinta, no comprobable)" : "")
                        map[r.name] = have
                    }
                    continue
                }
                var n = r
                if r.origin != .user, let v = ver[r.name], let hp = Self.splitHostPort(v),
                   !(hp.1 == r.port && r.knownAddresses.contains(hp.0.lowercased())) {
                    let (vh, vp) = hp
                    // A list never silently changes a destination that already linked: the verified one is kept.
                    note(r.name, .verifiedKept, kept: "verificado: \(vh):\(vp)", other: describe(r, source), stale: stale, insecure: insecure)
                    n.conflict = "\(source): \(r.host):\(r.port) (no aplicado: destino verificado)"
                    n.addresses = nil; n.host = vh; n.port = vp
                }
                n.insecureOnly = insecure ? true : nil
                n.staleOnly = stale ? true : nil
                originOf[r.name] = SourceOrigin(source: source, stale: stale, insecure: insecure)
                map[r.name] = n; order.append(r.name)
            }
        }

        let user = userEntries()
        add(user, source: "manual", stale: false, insecure: false)
        var from: M17Reflector.Origin? = user.isEmpty ? nil : .user
        var lastDate: Date?, lastSource: String?
        var statuses: [SourceStatus] = []
        struct Loaded { var s: M17DirectorySource; var entries: [M17Reflector]; var stale: Bool }
        var loaded: [Loaded] = []
        for s in allSources() {
            let meta = (try? Data(contentsOf: metaURL(s))).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
            let attempt = (try? Data(contentsOf: attemptURL(s))).flatMap { try? JSONDecoder().decode(Attempt.self, from: $0) }
            var st = SourceStatus(name: s.name, url: s.url, https: s.isHTTPS, official: s.official, enabled: s.enabled, userDefined: s.userDefined)
            st.format = s.effectiveFormat; st.retired = s.retired ?? false; st.note = s.note
            st.fetched = meta?.date; st.generated = meta?.generated
            st.lastAttempt = attempt?.date
            if s.enabled, let e = attempt?.error {
                st.lastError = "\(s.name): \(e)"
                st.attemptValid = attempt?.valid; st.attemptRejected = attempt?.rejected
                st.attemptReasons = attempt?.reasons; st.attemptSamples = attempt?.samples ?? []
            }
            if s.enabled, let rep = cachedReport(s) {
                st.entries = rep.entries.count; st.rejected = rep.invalid; st.duplicates = rep.duplicates.count
                st.rejectReasons = rep.reasonSummary; st.rejectSamples = Array(rep.rejected.prefix(5))
                st.generated = rep.generated ?? st.generated
                st.generatedDate = rep.generatedDate ?? meta?.generatedDate
                if let ref = st.generatedDate ?? meta?.date {
                    st.age = max(0, t.timeIntervalSince(ref)); st.stale = st.age! > staleAfter
                }
                if !rep.entries.isEmpty {
                    loaded.append(Loaded(s: s, entries: rep.entries.map { var x = $0; x.source = s.name; return x }, stale: st.stale))
                    if let m = meta, lastDate == nil || m.date > lastDate! { lastDate = m.date; lastSource = s.name }
                }
            }
            statuses.append(st)
        }
        // An HTTP mirror never goes ahead of an HTTPS source; within each group fresh lists go ahead of stale ones.
        func rankOf(_ l: Loaded) -> (Int, Int) { (l.s.isHTTPS ? 0 : 1, l.stale ? 1 : 0) }
        loaded.enumerated().sorted { (rankOf($0.element).0, rankOf($0.element).1, $0.offset) < (rankOf($1.element).0, rankOf($1.element).1, $1.offset) }
            .forEach { add($0.element.entries, source: $0.element.s.name, stale: $0.element.stale, insecure: !$0.element.s.isHTTPS) }
        if !loaded.isEmpty { from = .cache }
        if from != .cache, let sd = seedURL, let d = try? Data(contentsOf: sd) {
            add(M17TextHostsParser.parse(String(decoding: d, as: UTF8.self), origin: .seed).entries.map { var x = $0; x.source = "semilla incluida"; return x },
                source: "semilla incluida", stale: false, insecure: false)
            if from == nil { from = .seed }
        }
        let sorted = order.compactMap { map[$0] }.sorted { $0.name < $1.name }
        var families: [M17DesignatorFamily: Int] = [:]
        for r in sorted { if let f = r.family { families[f, default: 0] += 1 } }
        let errs = statuses.compactMap(\.lastError)
        let reviewed = discrepancies.sorted { ($0.name, $0.other) < ($1.name, $1.other) }
        lock.withLock {
            _items = sorted
            _status.entries = sorted.count; _status.user = user.count; _status.loadedFrom = from
            _status.lastUpdate = lastDate; _status.lastSource = lastSource; _status.sources = statuses
            _status.discrepancies = reviewed
            _status.conflicts = Set(reviewed.filter(\.counts).map(\.name)).count
            _status.families = families
            _status.lastError = errs.isEmpty ? nil : errs.joined(separator: " · ")
        }
    }

    private func source(for id: String) -> M17DirectorySource {
        // An unknown identifier (0.3.x API) is treated as the official text source.
        allSources().first { $0.url == id || $0.name == id } ?? Self.builtinSources[0]
    }

    private func recordAttempt(_ s: M17DirectorySource, error: Error?, report: M17ParseReport?) {
        let a = Attempt(date: now(), error: error.map { DirectoryError.describe($0) }, valid: report?.entries.count,
                        rejected: report?.invalid, reasons: report?.reasonSummary, samples: report.map { Array($0.rejected.prefix(5)) })
        try? JSONEncoder().encode(a).write(to: attemptURL(s), options: .atomic)
    }

    /// Accepts data already downloaded from a source (URL or name): validates it and, if it passes, replaces ONLY that
    /// source's copy atomically, keeping the previous one. A failing source does not affect the others.
    public func accept(_ data: Data, from sourceID: String) throws {
        let s = source(for: sourceID)
        let cached = cachedReport(s)?.entries.count ?? 0
        let seedCount = seedURL.flatMap { try? Data(contentsOf: $0) }.map { M17TextHostsParser.parse(String(decoding: $0, as: UTF8.self), origin: .seed).entries.count } ?? 0
        let prev = cached > 0 ? cached : seedCount
        var rep: M17ParseReport?
        do {
            // Parse first, so a rejected list still reports why.
            if let r = try? M17DirectoryParser.report(data, format: s.effectiveFormat), data.count <= 1_048_576 { rep = r }
            let report = try M17DirectoryParser.validateReport(data, format: s.effectiveFormat, previous: prev)
            rep = report
            let fm = FileManager.default
            if fm.fileExists(atPath: cacheURL(s).path) {
                _ = try? fm.removeItem(at: previousURL(s))
                try? fm.copyItem(at: cacheURL(s), to: previousURL(s))       // last-known-good
            }
            try data.write(to: cacheURL(s), options: .atomic)
            let meta = Meta(date: now(), source: s.name, entries: report.entries.count, sha256: nil, generated: report.generated,
                            generatedDate: report.generatedDate, rejected: report.invalid, duplicates: report.duplicates.count,
                            reasons: report.reasonSummary, samples: Array(report.rejected.prefix(5)), format: s.effectiveFormat)
            try JSONEncoder().encode(meta).write(to: metaURL(s), options: .atomic)
            recordAttempt(s, error: nil, report: report)
            reload()
        } catch {
            recordAttempt(s, error: error, report: rep)
            reload()
            throw error
        }
    }

    /// Downloads every enabled source (HTTPS first). Each one is validated separately; the failing ones keep their
    /// last valid copy. Returns true if at least one source was updated.
    public func update(session: URLSession = .shared, version: String = "0.8") async -> Bool {
        var any = false
        for s in allSources() where s.enabled {
            guard let url = URL(string: s.url) else { continue }
            var validating = false
            do {
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                req.setValue("HP6ELA-DigitalVoice-Native/\(version)", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { throw DirectoryError.http(code) }
                validating = true
                try accept(data, from: s.url)
                any = true
            } catch {
                // accept() records validation failures together with the parse report; transport failures are recorded here.
                if !validating { recordAttempt(s, error: error, report: nil) }
            }
        }
        reload()
        return any
    }

    // MARK: user entries

    public func userEntries() -> [M17Reflector] {
        guard let d = try? Data(contentsOf: userURL), let e = try? JSONDecoder().decode([M17Reflector].self, from: d) else { return [] }
        return e.map { var r = $0; r.origin = .user; r.source = "manual"; return r }
    }

    public func saveUser(_ r: M17Reflector) throws {
        guard M17DirectoryParser.isValidName(r.name), let host = M17HostValidator.normalize(r.host), r.port > 0 else {
            throw DirectoryError.invalidEntry
        }
        var all = userEntries().filter { $0.name != r.name }
        var n = r; n.origin = .user; n.host = host
        all.append(n)
        try JSONEncoder().encode(all).write(to: userURL, options: .atomic)
        reload()
    }

    public func removeUser(_ name: String) throws {
        let all = userEntries().filter { $0.name != name }
        try JSONEncoder().encode(all).write(to: userURL, options: .atomic)
        reload()
    }

    /// Search by name, address or description (case and accent insensitive).
    public func search(_ q: String) -> [M17Reflector] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return items }
        return items.filter {
            $0.name.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil ||
            $0.host.range(of: t, options: [.caseInsensitive]) != nil ||
            $0.info.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
