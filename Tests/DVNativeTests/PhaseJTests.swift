// SPDX-License-Identifier: GPL-3.0-or-later
// Phase J (0.9.0-rc4, public edition): no operator identity by default, TX blocked while the data a mode needs is
// missing, first-launch window rules, donation link, and the Chiriquí-Link presets checked against the public lists.
import DVAppState
import DVDMR
import DVNXDN
import DVYSF
import Foundation
import XCTest

final class OperatorIdentityTests: XCTestCase {
    func testCallsignRules() {
        for ok in ["HP6ELA", "n0call", "EA1ABC", "K1A", "VE3XYZ12"] { XCTAssertTrue(OperatorIdentity.isValidCallsign(ok), ok) }
        for bad in ["", "  ", "ABC", "123", "HP-6ELA", "HP6 ELA", "ABCDEFGHIJ1", "ÑA1B"] { XCTAssertFalse(OperatorIdentity.isValidCallsign(bad), bad) }
    }

    func testTXBlockedWithoutTheDataEachModeNeeds() {
        for m in NetworkModes.all {
            XCTAssertFalse(OperatorIdentity.missing(mode: m, callsign: "").isEmpty, "\(m): no callsign, no TX")
        }
        XCTAssertEqual(OperatorIdentity.missing(mode: "M17", callsign: "N0CALL"), [])
        XCTAssertEqual(OperatorIdentity.missing(mode: "YSF", callsign: "N0CALL"), [])
        XCTAssertEqual(OperatorIdentity.missing(mode: "D-STAR", callsign: "N0CALL"), [])
        XCTAssertEqual(OperatorIdentity.missing(mode: "DMR", callsign: "N0CALL").count, 1, "DMR also needs a DMR ID")
        XCTAssertEqual(OperatorIdentity.missing(mode: "DMR", callsign: "N0CALL", dmrID: 1_234_567), [])
        XCTAssertEqual(OperatorIdentity.missing(mode: "DMR", callsign: "N0CALL", dmrID: 123_456).count, 1, "7 digits")
        XCTAssertEqual(OperatorIdentity.missing(mode: "NXDN", callsign: "N0CALL").count, 1)
        XCTAssertEqual(OperatorIdentity.missing(mode: "NXDN", callsign: "N0CALL", nxdnID: 65520).count, 1)
        XCTAssertEqual(OperatorIdentity.missing(mode: "NXDN", callsign: "N0CALL", nxdnID: 12345), [])
        XCTAssertEqual(OperatorIdentity.missing(mode: "P25", callsign: "N0CALL").count, 1)
        XCTAssertEqual(OperatorIdentity.missing(mode: "P25", callsign: "N0CALL", p25ID: 1_234_567), [])
    }

    func testOnboardingShownUntilAnswered() {
        XCTAssertTrue(OperatorIdentity.needsOnboarding(callsign: "", completed: false), "first launch of the public edition")
        XCTAssertFalse(OperatorIdentity.needsOnboarding(callsign: "", completed: true), "«Más tarde» is respected")
        XCTAssertFalse(OperatorIdentity.needsOnboarding(callsign: "HP6ELA", completed: false), "an existing installation is not asked again")
    }

    func testBuiltInProfilesCarryNoOperatorIdentity() {
        let d = DMRProfile.adn7141()
        XCTAssertEqual(d.callsign, ""); XCTAssertEqual(d.dmrID, 0); XCTAssertFalse(d.validate(passwordLength: 10).isEmpty)
        for n in DMRNetworkKind.allCases { XCTAssertEqual(DMRProfile.template(n).dmrID, 0, "\(n)") }
        XCTAssertEqual(NXDNProfile.chiriquiLink().nxdnID, 0); XCTAssertEqual(NXDNProfile.chiriquiLink().callsign, "")
        XCTAssertEqual(YSFProfile.chiriquiLink().callsign, "")
    }

    func testDonationLinkIsTheOfficialPayPalPage() throws {
        let u = ProjectLinks.donation
        // The exact official link, byte for byte.
        XCTAssertEqual(u.absoluteString, "https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD")
        // URL.path drops the trailing slash on Apple platforms ("/donate"); URLComponents keeps the path as written.
        let c = try XCTUnwrap(URLComponents(url: u, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.scheme, "https"); XCTAssertEqual(c.host, "www.paypal.com"); XCTAssertEqual(c.path, "/donate/")
        XCTAssertNil(c.port); XCTAssertNil(c.user); XCTAssertNil(c.password); XCTAssertNil(c.fragment)
        let q = c.queryItems ?? []
        XCTAssertEqual(q.map(\.name), ["business", "no_recurring", "item_name", "currency_code"], "only the official parameters, in order")
        XCTAssertEqual(q.first { $0.name == "business" }?.value, "77EZUFTVSVHPN")
        XCTAssertEqual(q.first { $0.name == "no_recurring" }?.value, "0")
        XCTAssertEqual(q.first { $0.name == "currency_code" }?.value, "USD")
        XCTAssertEqual(q.first { $0.name == "item_name" }?.value?.replacingOccurrences(of: "+", with: " "),
                       "Support HP6ELA Digital Voice Native, a free, open-source macOS application for the worldwide amateur radio community.")
        XCTAssertEqual(ProjectLinks.supportMail.scheme, "mailto")
    }

    /// Chiriquí-Link presets as found in the public host lists (Pi-Star, generated 2026-12-27/28) and the app's seeds.
    func testChiriquiLinkPresets() throws {
        XCTAssertEqual(YSFProfile.chiriquiLink().reflectorID, "24542")
        XCTAssertEqual(YSFProfile.chiriquiLink().host, "190.140.37.105"); XCTAssertEqual(YSFProfile.chiriquiLink().port, 42000)
        XCTAssertEqual(NXDNProfile.chiriquiLink().tg, 7144)
        XCTAssertEqual(NXDNProfile.chiriquiLink().host, "nxdn-hp3.2ham.link"); XCTAssertEqual(NXDNProfile.chiriquiLink().port, 41400)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settings = try String(contentsOf: root.appendingPathComponent("Sources/HP6ELADigitalVoiceNative/AppSettings.swift"), encoding: .utf8)
        for preset in ["\"M17-HP3\"", "[7144, 10]", "\"dcs:DCS744\"", "\"dextra:XRF744\"", "[\"FCS00444\"]", "[\"24542\"", "[7144, 9140]", "[714, 7144, 9990]"] {
            XCTAssertTrue(settings.contains(preset), "editable Chiriquí-Link preset \(preset)")
        }
        XCTAssertTrue(settings.contains("var nxdnID = 0"), "no NXDN ID by default")
        let seeds = try String(contentsOf: root.appendingPathComponent("Resources/M17Hosts.seed.txt"), encoding: .utf8)
        XCTAssertTrue(seeds.contains("M17-HP3 m17-hp3.2ham.link 17000"))
    }
}

/// 0.9.0-rc5: the public edition (net.hp6ela.digitalvoice.native.public) and the author's private edition
/// (net.hp6ela.digitalvoice.native) share no storage: settings domain, support folder, keychain services, log subsystem,
/// and the public edition imports no legacy settings. rc4c shared the bundle identifier, so the public build read the
/// private settings (the author's callsign appeared in M17).
final class StorageIsolationTests: XCTestCase {
    private let pub = StorageIdentity(edition: .publicEdition)
    private let priv = StorageIdentity(edition: .privateEdition)
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func testEditionsShareNothing() {
        XCTAssertNotEqual(pub.bundleID, priv.bundleID)
        XCTAssertNotEqual(pub.supportFolderName, priv.supportFolderName)
        XCTAssertNotEqual(pub.logSubsystem, priv.logSubsystem)
        XCTAssertTrue(Set(pub.keychainServices).isDisjoint(with: priv.keychainServices), "the public edition never asks for private keychain items")
        for s in pub.keychainServices { XCTAssertTrue(s.hasPrefix(StorageIdentity.publicBundleID + "."), s) }
        let base = URL(fileURLWithPath: "/tmp/AppSupport", isDirectory: true)
        XCTAssertNotEqual(pub.supportDirectory(base: base), priv.supportDirectory(base: base))
        XCTAssertFalse(pub.supportDirectory(base: base).path.hasPrefix(priv.supportDirectory(base: base).path + "/"))
    }

    func testPublicEditionImportsNothing() {
        XCTAssertNil(pub.legacyDefaultsDomain, "no automatic import of personal settings")
        XCTAssertEqual(priv.legacyDefaultsDomain, "com.hp6ela.digitalvoice.native")
    }

    func testPrivateEditionKeepsItsExistingNames() {
        // The private edition must still reach the data and passwords it stored since 0.5.0.
        XCTAssertEqual(priv.bundleID, "net.hp6ela.digitalvoice.native")
        XCTAssertEqual(priv.supportFolderName, "HP6ELA Digital Voice Native")
        XCTAssertEqual(priv.keychainDMR, DMRProfile.keychainService)
        XCTAssertEqual(priv.keychainAllStar, "com.hp6ela.digitalvoice.native.allstar")
        XCTAssertEqual(priv.keychainRadioID, "net.hp6ela.digitalvoice.native.radioid")
    }

    func testOnlyTheExactPrivateIdentifierSelectsPrivateStorage() {
        XCTAssertEqual(StorageIdentity.forBundle("net.hp6ela.digitalvoice.native").edition, .privateEdition)
        for other in ["net.hp6ela.digitalvoice.native.public", nil, "com.apple.dt.xctest.tool", "com.hp6ela.digitalvoice.native", "net.hp6ela.digitalvoice.native.Public", ""] {
            XCTAssertEqual(StorageIdentity.forBundle(other).edition, .publicEdition, String(describing: other))
        }
        XCTAssertEqual(StorageIdentity.current.edition, .publicEdition, "XCTest runs with public storage")
    }

    func testPublicBundleIdentifierInInfoPlist() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, StorageIdentity.publicBundleID)
    }

    /// The app target must name its storage only through StorageIdentity: no hard-coded private keychain service,
    /// support folder or settings suite (the app target cannot be imported, so its sources are checked).
    func testAppSourcesUseOnlyTheEditionStorage() throws {
        let dir = root.appendingPathComponent("Sources/HP6ELADigitalVoiceNative")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for f in files {
            let src = try String(contentsOf: f, encoding: .utf8)
            let code = src.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            XCTAssertFalse(code.contains("\"com.hp6ela.digitalvoice.native."), "\(f.lastPathComponent): hard-coded private keychain service")
            XCTAssertFalse(code.contains("\"net.hp6ela.digitalvoice.native.radioid\""), f.lastPathComponent)
            XCTAssertFalse(code.contains("appendingPathComponent(\"HP6ELA Digital Voice Native\""), "\(f.lastPathComponent): hard-coded support folder")
            XCTAssertFalse(code.contains("DMRProfile.keychainService") || code.contains("AllStarProfile.keychainService"), f.lastPathComponent)
            for line in code.split(separator: "\n") where line.contains("UserDefaults(suiteName:") {
                XCTAssertTrue(line.contains("UserDefaults(suiteName: legacy)"), "\(f.lastPathComponent): another settings domain is read")
            }
        }
        let settings = try String(contentsOf: dir.appendingPathComponent("AppSettings.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("let legacy = StorageIdentity.current.legacyDefaultsDomain"), "the legacy import is gated by the edition")
    }
}
