// SPDX-License-Identifier: GPL-3.0-or-later
// AllStarLink credential providers for IAXSession (0.7.1). Built here, outside any actor, with explicit @Sendable
// types: 0.7.0 wrote them as closure literals inside a ternary in a @MainActor method, where the contextual
// `@Sendable () async throws -> String` type does not reliably reach the literal, so the closure was inferred as
// main-actor isolated and non-Sendable — a mismatch that Swift 6.4 failed to diagnose ("failed to produce diagnostic
// for expression"). The Keychain read is injected (`readSecret`), so this module stays free of Security.framework and
// the providers are testable without a Keychain. Errors never carry the secret.
import Foundation

public enum AllStarCredentialProviders {
    /// Reads a stored secret; nil when nothing is stored. Throws on a Keychain failure.
    public typealias SecretReader = @Sendable () throws -> String?

    /// ASL002 provider: reads the portal password, then requests a fresh one-time token. A missing password is
    /// `.noCredentials`; a Keychain failure is `.keychain` (its description only, never the secret).
    public static func appAuthToken(readPassword: @escaping SecretReader, username: String, client: AppAuthClient,
                                    clientID: String) -> IAXSession.TokenProvider {
        let provider: IAXSession.TokenProvider = {
            let stored: String?
            do { stored = try readPassword() } catch { throw AppAuthError.keychain(error.localizedDescription) }
            guard let password = stored, !password.isEmpty else { throw AppAuthError.noCredentials }
            return try await client.requestToken(username: username, password: password, clientID: clientID)
        }
        return provider
    }

    /// IAX Direct provider: the node-specific secret. nil (nothing stored) is reported by IAXSession before any call.
    public static func iaxSecret(readSecret: @escaping SecretReader) -> IAXSession.SecretProvider {
        let provider: IAXSession.SecretProvider = { try readSecret() }
        return provider
    }
}
