// SPDX-License-Identifier: GPL-3.0-or-later
// Contraseñas en el llavero de macOS (elemento genérico). Es el único lugar donde se guardan: nunca en preferencias,
// archivos, registros, informes, URLs ni argumentos de proceso. Sin AppKit (válido también en iOS).
// Accesibilidad: después del primer desbloqueo y solo en este dispositivo, para que la reconexión automática funcione
// tras iniciar sesión sin que la contraseña viaje a otros equipos por iCloud.
// Con firma ad hoc, macOS puede pedir permiso de acceso al elemento tras cada compilación nueva («Permitir siempre»).
import Foundation
import Security

public enum KeychainError: Error, Equatable, LocalizedError {
    case status(OSStatus)
    case encoding
    public var errorDescription: String? {
        switch self {
        case .status(let s):
            let msg = SecCopyErrorMessageString(s, nil) as String? ?? ""
            return "llavero: \(s) \(msg)"
        case .encoding: return "llavero: datos no válidos"
        }
    }
}

public enum Keychain {
    private static func base(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Guarda la contraseña creando el elemento de nuevo (0.5.0).
    ///
    /// En el llavero de archivo de macOS, la lista de acceso de un elemento recuerda el «requisito designado» de la app
    /// que lo creó (TN3127). Con firma ad hoc ese requisito es el hash de UNA compilación concreta: cada compilación nueva
    /// era otra app y macOS volvía a pedir permiso. Hasta 0.4.4 se usaba SecItemUpdate, que conserva la lista antigua,
    /// así que volver a guardar no lo arreglaba. Ahora se borra y se crea: la lista queda con la app actual, que (firmada
    /// con una identidad persistente) seguirá siendo la misma en las siguientes compilaciones. Sin permisos más amplios:
    /// ni grupos de acceso ni «cualquier aplicación».
    public static func setPassword(_ password: String, service: String, account: String) throws {
        guard let data = password.data(using: .utf8), !data.isEmpty else { throw KeychainError.encoding }
        let q = base(service: service, account: account)
        let del = SecItemDelete(q as CFDictionary)
        guard del == errSecSuccess || del == errSecItemNotFound else { throw KeychainError.status(del) }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "HP6ELA Digital Voice Native — \(account)"
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw KeychainError.status(st) }
    }

    public static func password(service: String, account: String) throws -> String? {
        var q = base(service: service, account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess else { throw KeychainError.status(st) }
        guard let d = out as? Data, let s = String(data: d, encoding: .utf8) else { throw KeychainError.encoding }
        return s
    }

    /// Solo dice si existe, sin leer el secreto.
    public static func hasPassword(service: String, account: String) -> Bool {
        var q = base(service: service, account: account)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(service: String, account: String) throws {
        let st = SecItemDelete(base(service: service, account: account) as CFDictionary)
        guard st == errSecSuccess || st == errSecItemNotFound else { throw KeychainError.status(st) }
    }

    /// Sustituye cualquier aparición del secreto por «<oculto>» (registros, informes, exportaciones).
    public static func redact(_ text: String, secrets: [String]) -> String {
        var t = text
        for s in secrets where s.count >= 3 { t = t.replacingOccurrences(of: s, with: "<oculto>") }
        if let rx = try? NSRegularExpression(pattern: "PASS=[^;\\s\"]*", options: [.caseInsensitive]) {
            t = rx.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "PASS=<oculto>")
        }
        return t
    }
}
