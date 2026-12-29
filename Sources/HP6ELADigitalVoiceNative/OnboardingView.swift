// SPDX-License-Identifier: GPL-3.0-or-later
import DVAppState
import SwiftUI

/// 0.9.0-rc4 (public edition): first-launch identity window. Asks only for the data the modes need (callsign for all,
/// DMR ID for DMR/P25, NXDN ID for NXDN); the operator's name is not requested because no protocol sends it. Network
/// credentials are not asked here: each network stores its own in the macOS keychain from its panel. Nothing connects
/// or transmits from this window, and TX stays blocked while the data a mode needs is missing.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var callsign = ""
    @State private var dmrID = ""
    @State private var nxdnID = ""

    private var callsignOK: Bool { OperatorIdentity.isValidCallsign(callsign) }
    private var dmrValue: UInt32? { dmrID.isEmpty ? 0 : UInt32(dmrID).flatMap { OperatorIdentity.isValidDMRID($0) ? $0 : nil } }
    private var nxdnValue: Int? { nxdnID.isEmpty ? 0 : Int(nxdnID).flatMap { OperatorIdentity.isValidNXDNID($0) ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bienvenido a HP6ELA Digital Voice Native").font(.title2.bold())
            Text("Indique sus datos de operador. Se guardan solo en este Mac. La aplicación no se conecta ni transmite sola: usted elige cuándo enlazar y cuándo pulsar el PTT.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Indicativo (obligatorio para transmitir)", text: $callsign)
                if !callsign.isEmpty && !callsignOK {
                    Text("Indicativo de radioaficionado: 3–10 letras y cifras, con al menos una de cada.").font(.caption).foregroundStyle(.orange)
                }
                TextField("DMR ID (7 cifras, para DMR y P25; opcional)", text: $dmrID)
                if dmrValue == nil { Text("El DMR ID tiene 7 cifras.").font(.caption).foregroundStyle(.orange) }
                TextField("NXDN ID (1–65519, para NXDN; opcional)", text: $nxdnID)
                if nxdnValue == nil { Text("El NXDN ID va de 1 a 65519.").font(.caption).foregroundStyle(.orange) }
            }
            Text("Las contraseñas de cada red (por ejemplo, el master DMR o AllStarLink) se piden en el panel de esa red y se guardan en el llavero de macOS, nunca en texto plano. Puede cambiar estos datos más tarde en Ajustes → Identidad y en el perfil DMR.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Más tarde") { model.finishOnboarding(callsign: nil, dmrID: 0, nxdnID: 0) }
                    .help("Puede recibir; la transmisión queda bloqueada hasta que indique su indicativo.")
                Spacer()
                Button("Guardar") { model.finishOnboarding(callsign: callsign, dmrID: dmrValue ?? 0, nxdnID: nxdnValue ?? 0) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!callsignOK || dmrValue == nil || nxdnValue == nil)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear {
            callsign = model.settings.callsign
            let d = model.settings.dmrProfile.dmrID; dmrID = d > 0 ? String(d) : ""
            nxdnID = model.settings.nxdnID > 0 ? String(model.settings.nxdnID) : ""
        }
    }
}
