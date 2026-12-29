// SPDX-License-Identifier: GPL-3.0-or-later
// AllStarLink controls (phase G): authentication method, AllStarLink account, IAX Direct user and the secrets. Secrets
// go straight to the Keychain (DVCredentials) and are never shown back, logged or kept in the settings.
import DVAllStar
import DVAppState
import DVCredentials
import SwiftUI

struct AllStarControls: View {
    @Environment(AppModel.self) private var model
    let rc: ReflectorController
    @State private var account = ""
    @State private var password = ""
    @State private var iaxUser = ""
    @State private var iaxSecret = ""
    @State private var note: String?
    @FocusState private var focused: Bool

    private var auth: AllStarAuthMode { AllStarAuthMode(rawValue: model.settings.allstarAuth) ?? .appAuth }
    private var portalAccount: String { "portal#" + model.settings.allstarAccountCallsign }
    private var iaxAccount: String { "iax#" + model.settings.allstarIAXUser + "@" + model.settings.allstarNode }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Acceso", selection: Binding(get: { auth.rawValue }, set: { model.settings.allstarAuth = $0 })) {
                Text("App Authentication (ASL002)").tag(AllStarAuthMode.appAuth.rawValue)
                Text("IAX directo").tag(AllStarAuthMode.iaxDirect.rawValue)
            }
            .pickerStyle(.segmented).frame(maxWidth: 420)
            .disabled(rc.link != .idle)
            if auth == .appAuth {
                HStack {
                    Text("Cuenta").font(.caption)
                    TextField(model.stationCallsign, text: $account).frame(width: 110).focused($focused).onSubmit(saveAccount)
                    SecureField("Contraseña del portal AllStarLink", text: $password).frame(width: 220).focused($focused).onSubmit(savePortal)
                    Button("Guardar", action: savePortal).font(.caption).disabled(password.isEmpty)
                    Text(Keychain.hasPassword(service: AppModel.storage.keychainAllStar, account: portalAccount) ? "en el llavero" : "sin guardar")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text("Cada conexión pide a api.allstarlink.org un token de un solo uso (ASL002) y lo envía al nodo como TOKEN/INDICATIVO. El nodo debe admitir aplicaciones ([allstar-public]).")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Usuario IAX").font(.caption)
                    TextField("usuario", text: $iaxUser).frame(width: 130).focused($focused).onSubmit(saveUser)
                    SecureField("Secreto IAX de este nodo", text: $iaxSecret).frame(width: 200).focused($focused).onSubmit(saveSecret)
                    Button("Guardar", action: saveSecret).font(.caption).disabled(iaxSecret.isEmpty || iaxUser.isEmpty)
                    Text(model.settings.allstarIAXUser.isEmpty ? "" : Keychain.hasPassword(service: AppModel.storage.keychainAllStar, account: iaxAccount) ? "en el llavero" : "sin guardar")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text("Usuario y secreto que el dueño del nodo creó con la plantilla [iaxrpt]; se guardan por nodo. Autenticación MD5 (el secreto nunca viaja en claro).")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let n = note { Text(n).font(.caption2).foregroundStyle(.orange) }
        }
        .font(.caption)
        .onAppear { account = model.settings.allstarAccount; iaxUser = model.settings.allstarIAXUser }
    }

    private func saveAccount() {
        let a = account.trimmingCharacters(in: .whitespaces).uppercased()
        guard a.isEmpty || AllStarProfile.isValidCallsign(a) else { note = "La cuenta AllStarLink es un indicativo (letras y cifras)."; return }
        model.settings.allstarAccount = a
        note = nil
    }
    private func savePortal() {
        defer { focused = false; password = "" }
        saveAccount()
        guard !password.isEmpty, password.count <= 64 else { note = "Contraseña vacía o de más de 64 caracteres."; return }
        do { try Keychain.setPassword(password, service: AppModel.storage.keychainAllStar, account: portalAccount); note = nil }
        catch { note = "No se pudo guardar en el llavero: \(error.localizedDescription)" }
    }
    private func saveUser() {
        let u = iaxUser.trimmingCharacters(in: .whitespaces)
        guard AllStarProfile.isValidIAXUser(u) else { note = "Usuario IAX no válido (letras, cifras, - _ .)."; return }
        model.settings.allstarIAXUser = u
        note = nil
    }
    private func saveSecret() {
        defer { focused = false; iaxSecret = "" }
        saveUser()
        guard note == nil, !iaxSecret.isEmpty else { return }
        do { try Keychain.setPassword(iaxSecret, service: AppModel.storage.keychainAllStar, account: iaxAccount); note = nil }
        catch { note = "No se pudo guardar en el llavero: \(error.localizedDescription)" }
    }
}
