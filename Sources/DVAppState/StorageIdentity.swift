// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Edition of the app, chosen by its bundle identifier.
public enum AppEditionKind: String, Sendable {
    case publicEdition = "public"
    case privateEdition = "private"
}

/// 0.9.0-rc5: everything the app stores is named after its edition, so the public edition and the author's private
/// edition can live on the same Mac without sharing or overwriting anything. The bundle identifier separates the user
/// defaults domain (settings, ASL client ID, window state); this type names the rest: the Application Support folder
/// (Last Heard database, directory caches, Radio ID index, M17 store), the keychain services of every network, the log
/// subsystem and the only legacy settings domain an edition may import from. The public edition imports nothing.
public struct StorageIdentity: Equatable, Sendable {
    /// Permanent identifier of the public edition (Developer ID signing and future updates keep it).
    public static let publicBundleID = "net.hp6ela.digitalvoice.native.public"
    /// Identifier of the author's private edition (unchanged since 0.5.0).
    public static let privateBundleID = "net.hp6ela.digitalvoice.native"

    public let edition: AppEditionKind

    public init(edition: AppEditionKind) { self.edition = edition }

    /// Only the exact private identifier selects the private edition. Anything else (the public app, XCTest, tools) gets
    /// the public storage, so a build can never fall back to the author's data by accident.
    public static func forBundle(_ id: String?) -> StorageIdentity {
        StorageIdentity(edition: id == privateBundleID ? .privateEdition : .publicEdition)
    }

    public static var current: StorageIdentity { forBundle(Bundle.main.bundleIdentifier) }

    public var bundleID: String { edition == .publicEdition ? Self.publicBundleID : Self.privateBundleID }

    /// Folder under ~/Library/Application Support.
    public var supportFolderName: String { edition == .publicEdition ? "HP6ELA Digital Voice Native Public" : "HP6ELA Digital Voice Native" }

    /// Keychain services. The private edition keeps the names it has used since 0.5.0 so its stored passwords stay
    /// reachable; the public edition uses its own, so it never asks for the private items.
    public var keychainDMR: String { edition == .publicEdition ? "\(Self.publicBundleID).dmr" : "com.hp6ela.digitalvoice.native.dmr" }
    public var keychainAllStar: String { edition == .publicEdition ? "\(Self.publicBundleID).allstar" : "com.hp6ela.digitalvoice.native.allstar" }
    public var keychainRadioID: String { edition == .publicEdition ? "\(Self.publicBundleID).radioid" : "net.hp6ela.digitalvoice.native.radioid" }
    public var keychainServices: [String] { [keychainDMR, keychainAllStar, keychainRadioID] }

    /// Unified-log subsystem.
    public var logSubsystem: String { bundleID }

    /// Settings domain an edition may copy from on its first launch. Only the private edition has one (the 0.4.x
    /// identifier of the same private app). The public edition never reads another domain.
    public var legacyDefaultsDomain: String? { edition == .publicEdition ? nil : "com.hp6ela.digitalvoice.native" }

    public func supportDirectory(base: URL) -> URL { base.appendingPathComponent(supportFolderName, isDirectory: true) }
}
