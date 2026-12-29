// SPDX-License-Identifier: GPL-3.0-or-later
// 0.8.0 (fase H.1): punto de extensión para un futuro módem MMDVM físico (hotspot simplex o dúplex).
//
// NO es un controlador: no abre puertos serie ni habla el protocolo del módem. Fija los tipos que la app ya usa
// (origen RF frente a NET, ranuras independientes, métricas de hardware) para que, cuando haya hardware y una
// especificación verificada del firmware, el controlador se pueda añadir sin rehacer el historial, el tablero de
// ranuras ni la estadística. Hasta entonces ningún componente crea un `RadioModem`.
import Foundation

/// Lo que un módem declara que sabe hacer (se rellenará con la respuesta real del firmware, nunca con suposiciones).
public struct RadioModemCapabilities: Equatable, Sendable {
    public enum Duplex: String, Sendable { case simplex, duplex }
    public var duplex: Duplex
    /// Ranuras DMR que puede recibir a la vez (simplex: 1; dúplex: 2).
    public var dmrSimultaneousSlots: Int
    /// El firmware entrega RSSI medido (dBm) y BER de la voz recibida por RF.
    public var reportsRSSI: Bool
    public var reportsBER: Bool
    public var modes: Set<String>                 // "DMR", "YSF", "P25", "NXDN", "M17"…

    public init(duplex: Duplex, dmrSimultaneousSlots: Int, reportsRSSI: Bool, reportsBER: Bool, modes: Set<String>) {
        self.duplex = duplex; self.dmrSimultaneousSlots = dmrSimultaneousSlots
        self.reportsRSSI = reportsRSSI; self.reportsBER = reportsBER; self.modes = modes
    }
}

/// Una medida de RF entregada por el módem para una trama recibida por radio.
public struct RFMeasurement: Equatable, Sendable {
    public var rssiDBm: Int?
    public var ber: Double?
    public var slot: Int?
    public init(rssiDBm: Int? = nil, ber: Double? = nil, slot: Int? = nil) { self.rssiDBm = rssiDBm; self.ber = ber; self.slot = slot }
}

/// Contrato mínimo de un futuro controlador de módem. La TX por RF seguiría las mismas barreras que la de red
/// (PTT del operador, TOT, solo recepción) y una sola TX por ranura.
public protocol RadioModem: AnyObject, Sendable {
    var capabilities: RadioModemCapabilities { get }
    /// Tramas recibidas por RF, con su medida de hardware; el origen de esas comunicaciones es `TrafficOrigin.rf`.
    var measurements: AsyncStream<RFMeasurement> { get }
    func open() throws
    func close()
}
