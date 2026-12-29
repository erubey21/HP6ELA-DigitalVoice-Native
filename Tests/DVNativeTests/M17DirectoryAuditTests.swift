// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.1 — M17 directory audit (real tests of 2026-12-19): official list with URF/VEX designators (69 of 250 lines
// rejected up to 0.8.0), independent TXT and JSON parsers, strict address validation, stale sources, discrepancies
// that never overwrite verified or manual destinations, retired source disabled by default, persistent rejection
// report and the App Transport Security exception limited to datafiles.2ham.link.
import XCTest
@testable import DVDirectory

final class M17DirectoryAuditTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
        super.tearDown()
    }
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("m17audit-\(UUID().uuidString)")
        dirs.append(d)
        return d
    }
    private func url(_ name: String) -> String { M17DirectoryStore.builtinSources.first { $0.name.hasPrefix(name) }!.url }
    /// 2026-12-19 20:00:00 UTC
    private let now = Date(timeIntervalSince1970: 1_797_710_400)

    // Excerpts of the real files downloaded on 2026-12-19.
    private let officialTXT = """
    #
    # M17Hosts.txt
    #
    # Generated: 2026-12-19 19:58:50 UTC
    # Source:    https://github.com/M17-Project/hostfiles
    #
    M17-002 57.128.190.202 17000
    M17-010 46.59.68.211 17002
    M17-HP3 190.140.37.105 17000
    M17-IP6 2401:c080:2000:2c78:5400:4ff:fe51:7afe 17000
    URF018 189.44.229.62 17000
    VEX000 67.217.242.210 17000
    VEXBE 57.131.159.97 17000
    """
    private let officialJSON = """
    {"_metadata": {"filename": "M17Hosts.json", "generated": "2026-12-19 19:58:50 UTC"},
     "reflectors": [
      {"designator": "M17-002", "name": "CumbriaCQ.com M17", "dns": "urf001.cumbriacq.com", "ipv4": "57.128.190.202", "ipv6": null,
       "modules": ["A"], "port": 17000, "country": "GB", "ip_source": "dns", "source": "mrefd"},
      {"designator": "M17-HP3", "name": "M17-HP3 Chiriqui Link Panama", "dns": "m17-hp3.2ham.link", "ipv4": "190.140.37.105",
       "ipv6": null, "port": 17000, "ip_source": "dns", "source": "mrefd"},
      {"designator": "M17-IP6", "name": null, "dns": null, "ipv4": null, "ipv6": "2401:c080:2000:2c78:5400:4ff:fe51:7afe",
       "port": 17000, "ip_source": "static", "source": "mrefd"},
      {"designator": "URF018", "name": "REF018", "dns": "ref018.dstargateway.org", "ipv4": "189.44.229.62", "ipv6": null,
       "modules": [{"module": "B", "mode": "All", "transcode": true}], "port": 17000, "source": "urfd",
       "enabled_modes": ["M17", "YSF"]},
      {"designator": "VEXBE", "name": "VEX-BEL-M17", "dns": "vex.on6dp.be", "ipv4": "57.131.159.97", "ipv6": null, "port": 17000,
       "ip_source": null, "source": "vex"}
     ]}
    """

    // MARK: root cause of the 69 rejected lines

    func testOfficialListWithURFAndVEXDesignatorsIsAccepted() throws {
        // Same composition as the official list of 2026-12-19: 181 mrefd + 64 URFD + 5 VEX = 250 records.
        var lines = ["# Generated: 2026-12-19 19:58:50 UTC"]
        lines += (0..<181).map { String(format: "M17-%03d 10.0.%d.%d 17000", $0, $0 / 200, $0 % 200 + 1) }
        lines += (0..<64).map { String(format: "URF%03d 10.1.0.%d 17000", $0, $0 + 1) }
        lines += ["VEX000 10.2.0.1 17000", "VEXBE 10.2.0.2 17000", "VEX001 10.2.0.3 17000", "VEXFR 10.2.0.4 17000", "VEX002 10.2.0.5 17000"]
        let data = Data(lines.joined(separator: "\n").utf8)
        // The 0.8.0 rule ("^M17-[A-Z0-9]{3}$") rejects exactly the 69 URF/VEX lines, which breaks the 10 % limit.
        let legacy = try NSRegularExpression(pattern: "^M17-[A-Z0-9]{3}$")
        let legacyBad = lines.dropFirst().filter {
            let n = String($0.split(separator: " ")[0]); return legacy.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) == nil
        }.count
        XCTAssertEqual(legacyBad, 69)
        let r = try M17DirectoryParser.validateReport(data, format: .text, previous: 0)
        XCTAssertEqual(r.entries.count, 250)
        XCTAssertEqual(r.invalid, 0)
        XCTAssertEqual(r.entries.filter { $0.family == .urfd }.count, 64)
        XCTAssertEqual(r.entries.filter { $0.family == .vex }.count, 5)
        XCTAssertTrue(r.entries.filter { $0.family == .urfd }.allSatisfy { $0.assumedPort == true })
        XCTAssertNil(r.entries.first { $0.name == "M17-000" }?.assumedPort)
        XCTAssertEqual(r.generated, "2026-12-19 19:58:50 UTC")
        XCTAssertEqual(r.generatedDate, Date(timeIntervalSince1970: 1_797_710_330))
    }

    func testDesignatorFamilies() {
        for ok in ["M17-002", "M17-HP3", "URF018", "VEX000", "VEXBE", "VEXABCDEF"] { XCTAssertNotNil(M17Designator.family(ok), ok) }
        for bad in ["M17-TOOLONG", "M17-AB", "URF18", "URF0189", "VEX", "VEXABCDEFG", "XLX049", "m17-002", "M17_002", ""] {
            XCTAssertNil(M17Designator.family(bad), bad)
        }
        // Base-40 destination for TX ("URF018 A") fits the 9-character M17 field.
        XCTAssertLessThanOrEqual("VEXABCDEF".count, 9)
    }

    // MARK: addresses and ports

    func testHostValidation() {
        for ok in ["57.128.190.202", "0.0.0.0", "255.255.255.255"] { XCTAssertEqual(M17HostValidator.kind(ok), .ipv4, ok) }
        for bad in ["256.1.1.1", "1.2.3", "1.2.3.4.5", "01.2.3.4", "1..2.3", "1.2.3.999"] { XCTAssertNil(M17HostValidator.kind(bad), bad) }
        for ok in ["::1", "2401:c080:2000:2c78:5400:4ff:fe51:7afe", "2001:db8::17", "::ffff:192.0.2.1"] {
            XCTAssertEqual(M17HostValidator.kind(ok), .ipv6, ok)
        }
        for bad in ["fe80::1%en0", "2001:db8:::1", "12345::1", "2001:db8::g"] { XCTAssertNil(M17HostValidator.kind(bad), bad) }
        XCTAssertEqual(M17HostValidator.normalize("[2001:DB8::17]"), "2001:db8::17")
        for ok in ["m17-hp3.2ham.link", "XLX049.dyndns.org", "localhost", "a1.b-2.example"] { XCTAssertEqual(M17HostValidator.kind(ok.lowercased()), .dns, ok) }
        for bad in ["-bad.example.org", "bad-.example.org", "under_score.example", "a..b", String(repeating: "a", count: 64) + ".org", "host name"] {
            XCTAssertNil(M17HostValidator.normalize(bad), bad)
        }
        XCTAssertEqual(M17HostValidator.normalize("M17.Example.ORG."), "m17.example.org")
        XCTAssertTrue(M17HostValidator.isValidPort(1) && M17HostValidator.isValidPort(65535) && M17HostValidator.isValidPort(44000))
        XCTAssertFalse(M17HostValidator.isValidPort(0) || M17HostValidator.isValidPort(65536))
    }

    func testTextParserReasonsLineNumbersAndCustomPorts() {
        let t = """
        # Generated: 2026-12-19 18:17:45 UTC
        M17-NJR\t44.27.139.150\t44000
        M17-FRA\tm17-fra.f5dan.fr\t17100
        M17-IP6 [2401:c080:2000:2c78:5400:4ff:fe51:7afe] 17000
        M17-BAD 999.1.1.1 17000
        M17-PRT 10.0.0.1 65536
        M17-ZER 10.0.0.1 0
        XLX049 10.0.0.2 17000
        solo-dos campos
        M17-NJR 10.9.9.9 17000
        """
        let r = M17TextHostsParser.parse(t, origin: .cache)
        XCTAssertEqual(r.entries.map(\.name), ["M17-NJR", "M17-FRA", "M17-IP6"])
        XCTAssertEqual(r.entries.map(\.port), [44000, 17100, 17000])
        XCTAssertEqual(r.entries[2].host, "2401:c080:2000:2c78:5400:4ff:fe51:7afe")
        XCTAssertEqual(r.rejected.map(\.reason), [.host, .port, .port, .designator, .fields])
        XCTAssertEqual(r.rejected.map(\.line), [5, 6, 7, 8, 9])
        XCTAssertEqual(r.duplicates.map(\.line), [10])
        XCTAssertEqual(r.reasonCounts[.port], 2)
        XCTAssertTrue(r.reasonSummary.hasPrefix("puerto no válido: 2"), r.reasonSummary)
        XCTAssertEqual(r.generatedDate, Date(timeIntervalSince1970: 1_797_704_265))
    }

    // MARK: independent parsers

    func testRealExcerptsParseIdenticallyInBothFormats() throws {
        let txt = M17TextHostsParser.parse(officialTXT, origin: .cache)
        XCTAssertEqual(txt.invalid, 0)
        XCTAssertEqual(txt.entries.count, 7)
        let json = try M17JSONHostsParser.parse(Data(officialJSON.utf8), origin: .cache)
        XCTAssertEqual(json.invalid, 0)
        XCTAssertEqual(json.generated, "2026-12-19 19:58:50 UTC")
        XCTAssertEqual(json.entries.map(\.name), ["M17-002", "M17-HP3", "M17-IP6", "URF018", "VEXBE"])
        let hp3 = try XCTUnwrap(json.entries.first { $0.name == "M17-HP3" })
        XCTAssertEqual(hp3.host, "m17-hp3.2ham.link", "the DNS name goes first when DVRef resolved the IP from it")
        XCTAssertEqual(hp3.addresses, ["190.140.37.105"])
        XCTAssertEqual(hp3.info, "M17-HP3 Chiriqui Link Panama")
        XCTAssertEqual(json.entries.first { $0.name == "M17-IP6" }?.host, "2401:c080:2000:2c78:5400:4ff:fe51:7afe")
        XCTAssertEqual(json.entries.first { $0.name == "URF018" }?.assumedPort, true)
        XCTAssertEqual(json.entries.first { $0.name == "M17-002" }?.country, "GB")
        // Every JSON destination is the same as the TXT one (port and one of the known addresses).
        for j in json.entries {
            let t = try XCTUnwrap(txt.entries.first { $0.name == j.name }, j.name)
            XCTAssertEqual(t.port, j.port)
            XCTAssertTrue(j.knownAddresses.contains(t.host), j.name)
        }
    }

    func testJSONParserRecordsAndErrors() throws {
        let j = """
        {"_metadata": {"generated": "2026-12-19 19:58:50 UTC"}, "reflectors": [
          {"designator": "M17-STA", "dns": "dyn.example.net", "ipv4": "203.0.113.4", "port": "17001", "ip_source": "static"},
          {"designator": "M17-NOA", "dns": null, "ipv4": null, "ipv6": null, "port": 17000},
          {"designator": "M17-BAD", "dns": "bad_name", "ipv4": "300.1.1.1", "port": 17000},
          {"designator": "XLX049", "ipv4": "203.0.113.5", "port": 17000},
          {"designator": "M17-PRT", "ipv4": "203.0.113.6", "port": 70000},
          "not an object",
          {"designator": "M17-STA", "ipv4": "203.0.113.7", "port": 17000}
        ]}
        """
        let r = try M17JSONHostsParser.parse(Data(j.utf8), origin: .cache)
        XCTAssertEqual(r.entries.count, 1)
        XCTAssertEqual(r.entries[0].host, "203.0.113.4", "a static IP is authoritative")
        XCTAssertEqual(r.entries[0].port, 17001)
        XCTAssertEqual(r.entries[0].addresses, ["dyn.example.net"])
        XCTAssertEqual(r.rejected.map(\.reason), [.noAddress, .host, .designator, .port, .record])
        XCTAssertEqual(r.rejected.map(\.line), [2, 3, 4, 5, 6])
        XCTAssertEqual(r.duplicates.count, 1)
        XCTAssertThrowsError(try M17JSONHostsParser.parse(Data(officialTXT.utf8), origin: .cache)) {
            guard case .malformed = $0 as? DirectoryError else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try M17JSONHostsParser.parse(Data("{\"x\": 1}".utf8), origin: .cache))
        // The text parser does not take JSON for a list: no entries, so the source is rejected, not filled with junk.
        XCTAssertThrowsError(try M17DirectoryParser.validateReport(Data(officialJSON.utf8), format: .text, previous: 0))
        XCTAssertEqual(M17DirectorySource(name: "x", url: "https://example.org/a/M17Hosts.json").effectiveFormat, .json)
        XCTAssertEqual(M17DirectorySource(name: "x", url: "https://example.org/M17_Hosts.txt").effectiveFormat, .text)
    }

    // MARK: merge, staleness and discrepancies

    private func jsonList(_ n: Int, generated: String) -> Data {
        let recs = (0..<n).map { i in
            "{\"designator\": \"\(String(format: "M17-%03d", i))\", \"name\": \"Ref \(i)\", \"dns\": \"r\(i).example.net\", \"ipv4\": \"198.51.100.\(i + 1)\", \"ipv6\": null, \"port\": 17000, \"ip_source\": \"dns\"}"
        }
        return Data("{\"_metadata\": {\"generated\": \"\(generated)\"}, \"reflectors\": [\(recs.joined(separator: ","))]}".utf8)
    }
    private func txtList(_ n: Int, generated: String, dns: Bool, change: (Int) -> String? = { _ in nil }, extra: String = "") -> Data {
        let body = (0..<n).map { i in
            change(i) ?? (String(format: "M17-%03d", i) + (dns ? "\tr\(i).example.net\t17000" : " 198.51.100.\(i + 1) 17000"))
        }
        return Data((["# Generated: \(generated)"] + body + (extra.isEmpty ? [] : [extra])).joined(separator: "\n").utf8)
    }

    func testFreshSourcesAgreeAndStaleCopyIsDemoted() throws {
        let store = M17DirectoryStore(directory: tempDir(), seedURL: nil, now: { [now] in now })
        try store.accept(jsonList(30, generated: "2026-12-19 19:58:50 UTC"), from: url("M17 Project JSON"))
        try store.accept(txtList(30, generated: "2026-12-19 19:58:50 UTC", dns: false), from: url("M17 Project TXT"))
        try store.accept(txtList(30, generated: "2026-12-19 18:17:45 UTC", dns: true), from: url("Pi-Star"))
        XCTAssertEqual(store.status.discrepancies, [], "DVRef IPs and Pi-Star DNS names are the same destinations")
        // kn4oqw: copy of Pi-Star generated 18 days earlier, with two old destinations and one reflector removed since.
        let old = txtList(30, generated: "2026-12-01 22:17:45 UTC", dns: true, change: { i in
            i == 5 ? "M17-005\tr5.example.net\t17001" : (i == 6 ? "M17-006\told6.example.net\t17000" : nil)
        }, extra: "M17-OLD\t203.0.113.50\t17000")
        try store.accept(old, from: url("kn4oqw"))
        let st = store.status
        let kn = try XCTUnwrap(st.sources.first { $0.name == "kn4oqw" })
        XCTAssertTrue(kn.stale)
        XCTAssertEqual(Int(kn.age! / 86_400), 17)
        XCTAssertFalse(try XCTUnwrap(st.sources.first { $0.name.hasPrefix("M17 Project JSON") }).stale)
        XCTAssertEqual(store.items.first { $0.name == "M17-005" }?.port, 17000, "the fresh lists win")
        XCTAssertEqual(store.items.first { $0.name == "M17-006" }?.host, "r6.example.net")
        XCTAssertEqual(st.discrepancies.map(\.name), ["M17-005", "M17-006"])
        XCTAssertEqual(st.discrepancies.map(\.kind), [.port, .address])
        XCTAssertTrue(st.discrepancies.allSatisfy(\.otherStale))
        XCTAssertEqual(st.conflicts, 2)
        XCTAssertEqual(store.items.first { $0.name == "M17-OLD" }?.staleOnly, true)
        XCTAssertNil(store.items.first { $0.name == "M17-010" }?.staleOnly)
        let r10 = try XCTUnwrap(store.items.first { $0.name == "M17-010" })
        XCTAssertEqual(r10.host, "r10.example.net")
        XCTAssertTrue(r10.knownAddresses.contains("198.51.100.11"))
        XCTAssertEqual(st.families[.mrefd], 31)
    }

    func testHTTPMirrorNeverGoesAheadOfStaleHTTPS() throws {
        let store = M17DirectoryStore(directory: tempDir(), seedURL: nil, now: { [now] in now })
        let mirror = M17DirectoryStore.builtinSources.last!
        XCTAssertFalse(mirror.isHTTPS)
        try store.accept(txtList(25, generated: "2026-11-29 10:00:00 UTC", dns: true, extra: "M17-HP3\tm17-hp3.2ham.link\t17000"), from: url("Pi-Star"))
        try store.accept(txtList(25, generated: "2026-12-19 19:58:50 UTC", dns: false, extra: "M17-HP3 203.0.113.9 17000"), from: mirror.url)
        XCTAssertTrue(try XCTUnwrap(store.status.sources.first { $0.name == "Pi-Star" }).stale)
        let hp3 = try XCTUnwrap(store.items.first { $0.name == "M17-HP3" })
        XCTAssertEqual(hp3.host, "m17-hp3.2ham.link")
        XCTAssertNotNil(hp3.conflict, "a different destination from an unencrypted mirror is always marked")
        XCTAssertEqual(store.status.discrepancies.first { $0.name == "M17-HP3" }?.otherInsecure, true)
    }

    func testVerifiedAndManualDestinationsAreNeverOverwritten() throws {
        let store = M17DirectoryStore(directory: tempDir(), seedURL: nil, now: { [now] in now })
        let official = url("M17 Project TXT")
        try store.accept(txtList(25, generated: "2026-12-19 14:15:46 UTC", dns: false, extra: "M17-HP3 190.140.37.105 17000\nM17-LAB 203.0.113.7 17000"), from: official)
        store.markVerified(try XCTUnwrap(store.items.first { $0.name == "M17-HP3" }))
        try store.saveUser(M17Reflector(name: "M17-LAB", host: "192.168.1.10", port: 17000, origin: .user))
        // Even the official HTTPS list does not change a verified destination: the change is recorded instead.
        try store.accept(txtList(25, generated: "2026-12-19 19:58:50 UTC", dns: false, extra: "M17-HP3 203.0.113.5 17000\nM17-LAB 203.0.113.7 17000"), from: official)
        let hp3 = try XCTUnwrap(store.items.first { $0.name == "M17-HP3" })
        XCTAssertEqual(hp3.host, "190.140.37.105")
        XCTAssertNotNil(hp3.conflict)
        let lab = try XCTUnwrap(store.items.first { $0.name == "M17-LAB" })
        XCTAssertEqual(lab.origin, .user); XCTAssertEqual(lab.host, "192.168.1.10")
        let kinds = Dictionary(uniqueKeysWithValues: store.status.discrepancies.map { ($0.name, $0.kind) })
        XCTAssertEqual(kinds["M17-HP3"], .verifiedKept)
        XCTAssertEqual(kinds["M17-LAB"], .manualKept)
        // A verified DNS name stays valid when the JSON publishes it together with the IP.
        store.forgetVerified("M17-HP3")
        XCTAssertEqual(store.items.first { $0.name == "M17-HP3" }?.host, "203.0.113.5", "the operator accepted the new address")
        var dnsHP3 = M17Reflector(name: "M17-HP3", host: "m17-hp3.2ham.link", port: 17000, origin: .cache)
        dnsHP3.addresses = ["190.140.37.105"]
        store.markVerified(dnsHP3)
        try store.accept(Data(officialJSON.replacingOccurrences(of: "\"reflectors\": [", with: "\"reflectors\": [" + (0..<20).map {
            "{\"designator\": \"\(String(format: "M17-%03d", $0))\", \"ipv4\": \"198.51.100.\($0 + 1)\", \"port\": 17000},"
        }.joined()).utf8), from: url("M17 Project JSON"))
        XCTAssertEqual(store.items.first { $0.name == "M17-HP3" }?.host, "m17-hp3.2ham.link")
        XCTAssertNil(store.status.discrepancies.first { $0.name == "M17-HP3" && $0.kind == .verifiedKept })
        // Manual entries accept IPv6 in brackets and DNS names; malformed addresses are refused.
        try store.saveUser(M17Reflector(name: "URF999", host: "[2001:db8::17]", port: 17000, origin: .user))
        XCTAssertEqual(store.items.first { $0.name == "URF999" }?.host, "2001:db8::17")
        XCTAssertThrowsError(try store.saveUser(M17Reflector(name: "M17-XYZ", host: "1.2.3.999", port: 17000, origin: .user)))
    }

    // MARK: sources, preferences and the rejection report

    func testRetiredSourceDisabledByDefaultAndPreferencesKept() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Preferences written by 0.8.0: kn4oqw disabled and a user mirror.
        try JSONEncoder().encode([url("kn4oqw")]).write(to: dir.appendingPathComponent("M17Sources.disabled.json"))
        try JSONEncoder().encode([M17DirectorySource(name: "Mío", url: "https://example.org/M17Hosts.txt", userDefined: true)])
            .write(to: dir.appendingPathComponent("M17Sources.user.json"))
        var store = M17DirectoryStore(directory: dir, seedURL: nil)
        let refcheck = M17DirectoryStore.refcheckURL
        XCTAssertEqual(store.allSources().first { $0.url == refcheck }?.enabled, false)
        XCTAssertEqual(store.allSources().first { $0.url == refcheck }?.retired, true)
        XCTAssertEqual(store.allSources().first { $0.name == "kn4oqw" }?.enabled, false)
        XCTAssertTrue(store.allSources().contains { $0.userDefined && $0.name == "Mío" })
        XCTAssertEqual(store.allSources().first { $0.name.hasPrefix("M17 Project JSON") }?.enabled, true)
        XCTAssertEqual(store.allSources().first?.effectiveFormat, .json, "the official JSON goes first")
        XCTAssertEqual(store.allSources().last?.isHTTPS, false, "the HTTP mirror goes last")
        try store.setEnabled(url: refcheck, true)
        store = M17DirectoryStore(directory: dir, seedURL: nil)
        XCTAssertEqual(store.allSources().first { $0.url == refcheck }?.enabled, true, "the user's choice survives a restart")
        XCTAssertEqual(store.allSources().first { $0.name == "kn4oqw" }?.enabled, false)
        try store.setEnabled(url: refcheck, false)
        XCTAssertEqual(store.allSources().first { $0.url == refcheck }?.enabled, false)
    }

    func testRejectedListKeepsLastGoodCopyAndReportsTheCause() throws {
        let dir = tempDir()
        let official = url("M17 Project TXT")
        var store = M17DirectoryStore(directory: dir, seedURL: nil, now: { [now] in now })
        try store.accept(txtList(60, generated: "2026-12-18 05:24:17 UTC", dns: false), from: official)
        // Same shape as the 0.8.0 failure: 181 accepted and 69 with a designator the parser does not know.
        let bad = (0..<181).map { String(format: "M17-%03d 10.0.%d.%d 17000", $0, $0 / 200, $0 % 200 + 1) }
            + (0..<69).map { String(format: "XLX%03d 10.1.0.%d 17000", $0, $0 + 1) }
        XCTAssertThrowsError(try store.accept(Data(bad.joined(separator: "\n").utf8), from: official)) {
            XCTAssertEqual($0 as? DirectoryError, .tooManyInvalid(69, 250))
        }
        func check(_ s: M17DirectoryStore) throws {
            let st = try XCTUnwrap(s.status.sources.first { $0.url == official })
            XCTAssertEqual(st.entries, 60)
            XCTAssertTrue(st.usingLastGood)
            XCTAssertEqual(st.lastError, "M17 Project TXT (datos DVRef): 69 líneas inválidas de 250")
            XCTAssertEqual(st.attemptValid, 181); XCTAssertEqual(st.attemptRejected, 69)
            XCTAssertEqual(st.attemptReasons, "designador no reconocido: 69")
            XCTAssertEqual(st.attemptSamples.first?.line, 182)
            XCTAssertEqual(s.items.count, 60)
        }
        try check(store)
        store = M17DirectoryStore(directory: dir, seedURL: nil, now: { [now] in now })
        try check(store)     // the report is kept on disk, not only in memory
        try store.accept(txtList(61, generated: "2026-12-19 19:58:50 UTC", dns: false), from: official)
        XCTAssertNil(store.status.sources.first { $0.url == official }?.lastError)
        XCTAssertEqual(store.status.sources.first { $0.url == official }?.generated, "2026-12-19 19:58:50 UTC")
    }

    // MARK: App Transport Security

    func testATSErrorTextAndInfoPlistException() throws {
        let ats = DirectoryError.describe(URLError(.appTransportSecurityRequiresSecureConnection))
        XCTAssertTrue(ats.contains("App Transport Security"), ats)
        XCTAssertTrue(DirectoryError.describe(URLError(.serverCertificateUntrusted)).contains("certificado TLS"))
        XCTAssertEqual(DirectoryError.describe(DirectoryError.http(404)), "respuesta HTTP 404")
        let plistURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.plist")
        let raw = try String(contentsOf: plistURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("NSAllowsArbitraryLoads"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(raw.utf8), format: nil) as? [String: Any])
        let atsDict = try XCTUnwrap(plist["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(Set(atsDict.keys), ["NSExceptionDomains"])
        let domains = try XCTUnwrap(atsDict["NSExceptionDomains"] as? [String: [String: Bool]])
        XCTAssertEqual(domains, ["datafiles.2ham.link": ["NSIncludesSubdomains": false, "NSExceptionAllowsInsecureHTTPLoads": true]])
        // The only built-in HTTP source is on that domain.
        let http = M17DirectoryStore.builtinSources.filter { !$0.isHTTPS }
        XCTAssertEqual(http.compactMap { URL(string: $0.url)?.host }, ["datafiles.2ham.link"])
    }
}
