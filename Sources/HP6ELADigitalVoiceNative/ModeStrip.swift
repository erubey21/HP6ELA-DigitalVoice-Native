// SPDX-License-Identifier: GPL-3.0-or-later
// 0.6.0 (fase F): P25 y YSF VW se activan (validados en laboratorio con los Parrot oficiales; la prueba real la
// inicia el operador). 0.5.0 (fase E): YSF DN y NXDN se pueden activar (red y TX autónomas; validados en laboratorio, la interoperabilidad
// pública se confirma en la prueba coordinada). D-STAR y P25 siguen preparados, sin red.
// Tira de modos digitales. 0.4.0: M17 y DMR son operativos (pulse la tarjeta para cambiar de modo; un solo modo de red
// activo a la vez). YSF, D-STAR, NXDN y P25 siguen preparados para sus fases, con el vocoder integrado y la TX
// bloqueada. Ningún modo se declara compatible por compilar.
// 0.7.0 (fase G): FCS (salas con los motores YSF) y AllStarLink (IAX2) se pueden activar; validados en laboratorio,
// la interoperabilidad real la confirma el operador con pruebas manuales.
import DVAppState
import DVBackend
import DVDMR
import SwiftUI

enum DigitalMode: String, CaseIterable, Identifiable {
    case m17 = "M17", dmr = "DMR", ysf = "YSF", fcs = "FCS", dstar = "D-STAR", nxdn = "NXDN", p25 = "P25", asl = "ASL"
    var id: String { rawValue }

    var vocoder: String {
        switch self {
        case .m17: return "Codec 2 3200/1600"
        case .dmr, .nxdn: return "AMBE+2 2450"
        case .ysf, .fcs: return "AMBE+2 (DN) · IMBE (VW)"
        case .asl: return "G.711 µ-law"
        case .dstar: return "AMBE 2400"
        case .p25: return "IMBE 4400"
        }
    }
    var network: String {
        switch self {
        case .m17: return "reflectores M17 (mrefd)"
        case .dmr: return "ADN Systems · Homebrew/MMDVM"
        case .ysf: return "reflectores YSF"
        case .fcs: return "salas FCS (xreflector.net)"
        case .asl: return "AllStarLink · IAX2"
        case .dstar: return "REF / XRF / DCS"
        case .nxdn: return "NXDN reflector"
        case .p25: return "P25 reflector"
        }
    }
    var phase: String {
        switch self {
        case .m17, .dmr: return "operativo"
        case .ysf: return "DN y VW"
        case .fcs, .asl: return "operativo"
        case .dstar: return "laboratorio"
        case .nxdn: return "operativo"
        case .p25: return "operativo"
        }
    }
    /// Modos con red y TX en esta versión (YSF DN y NXDN: validados en laboratorio; interoperabilidad pública pendiente
    /// de la prueba coordinada con HP3ICC).
    /// A card is enabled exactly when AppModel.setMode accepts its mode (the same list, NetworkModes.all).
    /// 0.9.0: D-STAR (phase I) enabled: validated in the lab (DVSI frames, MMDVMHost, xlxd); real tests by the operator.
    var operational: Bool { NetworkModes.isSelectable(rawValue) }
    var symbol: String {
        switch self {
        case .m17: return "dot.radiowaves.left.and.right"
        case .dmr: return "antenna.radiowaves.left.and.right"
        case .ysf: return "waveform.path"
        case .fcs: return "waveform.path.ecg"
        case .asl: return "star.square.on.square"
        case .dstar: return "star.circle"
        case .nxdn: return "waveform"
        case .p25: return "shield.lefthalf.filled"
        }
    }
}

struct ModeStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DigitalMode.allCases) { mode in
                    ModeCard(mode: mode, state: mode == .m17 ? model.link : nil, dmrState: mode == .dmr ? model.dmr.link : nil,
                             reflectorState: model.reflectorControllers.first { $0.mode.rawValue == mode.rawValue }?.link,
                             selected: model.settings.activeMode == mode.rawValue)
                        .onTapGesture { if mode.operational { model.setMode(mode.rawValue) } }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
}

struct ModeCard: View {
    let mode: DigitalMode
    let state: DVLinkState?
    var dmrState: DMRLinkState? = nil
    var reflectorState: ReflectorLinkState? = nil
    var selected = false

    var body: some View {
        let operational = mode.operational
        let active = selected
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: mode.symbol).font(.title3).foregroundStyle(active ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(mode.rawValue).font(.callout.weight(.bold))
                    Text(statusText).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(statusColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(statusColor)
                }
                Text(mode.vocoder).font(.caption2).foregroundStyle(.secondary)
                Text(operational ? mode.network : "\(mode.network) · TX bloqueada").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(width: 190, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(active ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2)))
        .opacity(operational ? 1 : 0.7)
        .help(operational ? (active ? "Modo activo" : "Pulse para activar este modo (cierra el enlace del otro)")
                          : "Preparado: vocoder integrado (mbelib-neo); red y TX pendientes de \(mode.phase)")
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        if let r = reflectorState {
            switch r {
            case .linked: return "enlazado"
            case .linking: return "enlazando"
            case .retrying: return "reintento"
            case .idle: return selected ? "inactivo" : mode.phase
            }
        }
        if let d = dmrState {
            switch d {
            case .connected: return "conectado"
            case .connecting: return "conectando"
            case .retrying: return "reintento"
            case .refused: return "rechazado"
            case .idle: return selected ? "inactivo" : "operativo"
            }
        }
        guard let s = state else { return mode.phase }
        switch s {
        case .linked: return "enlazado"
        case .connecting: return "conectando"
        case .retrying: return "reintento"
        case .refused: return "rechazado"
        case .disconnecting: return "desconectando"
        case .idle: return "inactivo"
        }
    }
    private var statusColor: Color {
        if let r = reflectorState {
            switch r { case .linked: return .green; case .idle: return .secondary; default: return .orange }
        }
        if let d = dmrState {
            switch d {
            case .connected: return .green
            case .refused: return .red
            case .idle: return .secondary
            default: return .orange
            }
        }
        guard let s = state else { return .secondary }
        switch s {
        case .linked: return .green
        case .refused: return .red
        case .idle: return .secondary
        default: return .orange
        }
    }
}
