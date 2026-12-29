// SPDX-License-Identifier: GPL-3.0-or-later
// Puente con la línea estable 0.4.0 (paquete HP6ELA-DigitalVoice, producto DVCore) usada como dependencia
// de solo lectura. Fase A: correspondencia de protocolos y capacidades. El adaptador completo
// (RXClient/RCClient/TX WebSocket detrás de DVBackend) se integra en la fase H.
// Nota: TXClient, MicCapture y AudioOutput viven en el ejecutable de la 0.4.0, no en DVCore; para
// reutilizarlos se copiarán con su procedencia (SHA-256 del archivo original) en lugar de modificar la 0.4.0.
import DVBackend
import DVCore

public enum RemoteMapping {
    /// Modo TX del Secure TX Gateway que corresponde a cada protocolo; nil si el VPS no lo ofrece.
    public static func txMode(for p: DVProtocol) -> TXMode? {
        switch p {
        case .m17: return .m17
        case .dmr: return .dmr
        case .ysfDN: return .ysf
        case .ysfVW: return .ysfw
        case .nxdn: return .nxdn
        case .p25: return .p25
        case .dstarREF, .dstarXRF, .dstarDCS: return .dstar
        case .fcs: return nil
        }
    }
    public static func proto(for m: TXMode) -> DVProtocol {
        switch m {
        case .m17: return .m17
        case .dmr: return .dmr
        case .ysf: return .ysfDN
        case .ysfw: return .ysfVW
        case .nxdn: return .nxdn
        case .p25: return .p25
        case .dstar: return .dstarREF
        }
    }
}
