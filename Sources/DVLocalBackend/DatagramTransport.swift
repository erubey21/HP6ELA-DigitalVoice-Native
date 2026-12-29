// SPDX-License-Identifier: GPL-3.0-or-later
// Transporte UDP sobre Network.framework, inyectable para pruebas.
import Foundation
import Network
import DVBackend

public protocol DatagramTransport: AnyObject, Sendable {
    /// Arranca la recepción. Los callbacks se ejecutan en `queue`.
    func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void)
    func send(_ data: Data)
    func cancel()
}

/// UDP "conectado" a un único host:puerto: Network.framework solo entrega datagramas de ese extremo,
/// lo que valida el origen de los paquetes sin lógica adicional.
public final class NWUDPTransport: DatagramTransport, @unchecked Sendable {
    public static let maxDatagram = 1500
    private let host: NWEndpoint.Host
    private let port: NWEndpoint.Port
    private var connection: NWConnection?
    private var queue: DispatchQueue?

    public init(host: String, port: UInt16) throws {
        guard let p = NWEndpoint.Port(rawValue: port), port != 0 else { throw DVBackendError.invalidArgument("puerto \(port)") }
        guard !host.isEmpty, host.count <= 253 else { throw DVBackendError.invalidArgument("host") }
        self.host = NWEndpoint.Host(host); self.port = p
    }

    public func start(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        self.queue = queue
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        let c = NWConnection(host: host, port: port, using: params)
        connection = c
        c.stateUpdateHandler = { state in
            switch state {
            case .failed(let err): onFailure("UDP: \(err.localizedDescription)")
            case .waiting(let err): onFailure("UDP en espera: \(err.localizedDescription)")
            default: break
            }
        }
        func receive() {
            c.receiveMessage { data, _, _, error in
                if let data, !data.isEmpty, data.count <= NWUDPTransport.maxDatagram { onDatagram(data) }
                if error != nil { return }
                if case .cancelled = c.state { return }
                receive()
            }
        }
        c.start(queue: queue)
        receive()
    }

    public func send(_ data: Data) {
        guard data.count <= NWUDPTransport.maxDatagram else { return }
        connection?.send(content: data, completion: .idempotent)
    }

    public func cancel() { connection?.cancel(); connection = nil }
}

