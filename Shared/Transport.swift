import Foundation
import Network
import Security

// Each Mac enrols one controller. The invitation and the retained key are independent.
enum Transport {
    static func parameters(_ key: Data, localTest: Bool = false) -> NWParameters {
        precondition(key.count == 32)
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("NanthAi.Tilt.1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(
            security, secret as dispatch_data_t, identity as dispatch_data_t)
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(security, tls_ciphersuite_t(rawValue: 0x00A8)!)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.connectionTimeout = 6
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        if localTest { parameters.requiredInterfaceType = .loopback }
        return parameters
    }
}

// Connections deliver every callback on the main queue. Never borrow a link
// across sessions. Closing clears callbacks before cancelling the socket.
final class Link {
    let connection: NWConnection
    var ready: (() -> Void)?
    var receive: ((Packet) -> Void)?
    var ended: ((String) -> Void)?
    private(set) var closed = false
    private var pending = 0
    private let host: Bool
    private var opened = false
    init(_ connection: NWConnection, host: Bool) {
        self.connection = connection
        self.host = host
    }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                guard !self.opened else { return }
                guard
                    let meta = self.connection.metadata(definition: NWProtocolTLS.definition)
                        as? NWProtocolTLS.Metadata,
                    sec_protocol_metadata_get_negotiated_tls_ciphersuite(meta.securityProtocolMetadata).rawValue
                        == 0x00a8
                else {
                    self.finish("Pairing authentication failed.")
                    return
                }
                self.opened = true
                self.ready?()
                self.readHeader()
            case .waiting(.tls): self.finish("Authentication failed. Check your pairing.")
            case .failed(let error): self.finish(error.localizedDescription)
            case .cancelled: self.finish(TiltError.disconnected.rawValue)
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            guard let self, !self.opened else { return }
            self.finish(TiltError.timeout.rawValue)
        }
    }
    private func readHeader() {
        read(4) { [weak self] data in
            guard let self, let n = try? data.readBE(0, UInt32.self), n > 0,
                Int(n) <= (self.host ? Packet.controlLimit : Packet.maxBytes)
            else {
                self?.finish(TiltError.malformed.rawValue)
                return
            }
            self.read(Int(n)) { [weak self] bytes in
                guard let self else { return }
                guard !self.host || bytes.first == 1, let p = try? Packet.decode(bytes) else {
                    self.finish(TiltError.malformed.rawValue)
                    return
                }
                self.receive?(p)
                self.readHeader()
            }
        }
    }
    private func read(_ n: Int, callback: @escaping (Data) -> Void) {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] data, _, _, _ in
            guard let self, !self.closed else { return }
            guard let data, data.count == n else {
                self.finish(TiltError.disconnected.rawValue)
                return
            }
            callback(data)
        }
    }
    func send(_ m: Message) { transmit(.message(m)) }
    func transmit(_ packet: Packet) {
        guard !closed else { return }
        if case .audio = packet, pending >= 7 { return }
        guard opened, pending < 128, let bytes = try? packet.frame() else {
            finish("Network is too slow. Reconnect to resume.")
            return
        }
        pending += 1
        connection.send(
            content: bytes,
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                self.pending -= 1
                if let error { self.finish(error.localizedDescription) }
            })
    }
    func close() {
        closed = true
        ready = nil
        receive = nil
        ended = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
    private func finish(_ reason: String) {
        let callback = ended
        close()
        callback?(reason)
    }
}
