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
        let identity = Data("NanthAi.Tilt.2".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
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
        #if os(macOS)
        if !localTest {
            // Tailscale uses a virtual interface (.other). Keep wired and Wi-Fi LAN routes.
            parameters.prohibitedInterfaceTypes = [.cellular, .loopback]
        }
        #endif
        return parameters
    }
}

// Connections deliver every callback on the main queue. Never borrow a link
// across sessions. Closing clears callbacks before cancelling the socket.
final class Link {
    let connection: NWConnection
    var allowReveal: (() -> Bool)?
    var ready: (() -> Void)?
    var receive: ((Packet) -> Void)?
    var ended: ((String) -> Void)?
    private(set) var closed = false
    private var pending = 0
    private let host: Bool
    private var negotiating = false
    private(set) var channel: Channel?
    private var opened: Bool { channel != nil }
    init(_ connection: NWConnection, host: Bool) {
        self.connection = connection
        self.host = host
    }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                guard !self.negotiating else { return }
                guard
                    let meta = self.connection.metadata(definition: NWProtocolTLS.definition)
                        as? NWProtocolTLS.Metadata,
                    sec_protocol_metadata_get_negotiated_tls_ciphersuite(meta.securityProtocolMetadata).rawValue
                        == 0x00a8
                else {
                    self.finish(L10n.text("Pairing authentication failed."))
                    return
                }
                self.negotiating = true
                let label = "EXPORTER-NanthAi-Tilt-v2"
                guard let binding = sec_protocol_metadata_create_secret(meta.securityProtocolMetadata,
                    label.utf8.count, label, 32) else {
                    self.finish(TiltError.malformed.localizedDescription)
                    return
                }
                self.exchange(Data(binding as DispatchData))
            case .waiting(.tls): self.finish(L10n.text("Authentication failed. Check your pairing."))
            case .failed(let error): self.finish(error.localizedDescription)
            case .cancelled: self.finish(TiltError.disconnected.localizedDescription)
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            guard let self, !self.opened else { return }
            self.finish(TiltError.timeout.localizedDescription)
        }
    }
    private func exchange(_ binding: Data) {
        let handshake = Handshake()
        connection.send(content: handshake.commitment, completion: .idempotent)
        read(32) { [weak self] commitment in
            guard let self else { return }
            guard self.allowReveal?() != false else {
                self.finish(TiltError.malformed.localizedDescription)
                return
            }
            self.connection.send(content: handshake.reveal, completion: .idempotent)
            self.read(32) { [weak self] reveal in
                guard let self else { return }
                do {
                    self.channel = try handshake.complete(commitment: commitment, reveal: reveal,
                        binding: binding, host: self.host)
                    self.ready?()
                    self.readHeader()
                } catch { self.finish(TiltError.malformed.localizedDescription) }
            }
        }
    }
    private func readHeader() {
        read(4) { [weak self] data in
            guard let self, let n = try? data.readBE(0, UInt32.self), n > Channel.overhead,
                Int(n) - Channel.overhead <= (self.host ? Packet.controlLimit : Packet.maxBytes)
            else {
                self?.finish(TiltError.malformed.localizedDescription)
                return
            }
            self.read(Int(n)) { [weak self] bytes in
                guard let self else { return }
                guard let bytes = try? self.channel?.open(bytes), !self.host || bytes.first == 1, let p = try? Packet.decode(bytes) else {
                    self.finish(TiltError.malformed.localizedDescription)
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
                self.finish(TiltError.disconnected.localizedDescription)
                return
            }
            callback(data)
        }
    }
    func send(_ m: Message) { transmit(.message(m)) }
    func transmit(_ packet: Packet, processed: (() -> Void)? = nil) {
        guard !closed else { return }
        if case .audio = packet, pending >= 7 { return }
        guard opened, pending < 128, let bytes = try? channel?.seal(packet.frame()) else {
            finish(L10n.text("Network is too slow. Reconnect to resume."))
            return
        }
        pending += 1
        connection.send(
            content: bytes,
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                self.pending -= 1
                if let error { self.finish(error.localizedDescription) }
                else if !self.closed { processed?() }
            })
    }
    func stopGracefully() {
        guard !closed, opened else { close(); return }
        ended = nil
        receive = nil
        send(.stop)
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { _ in self.close() })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.close() }
    }
    func close() {
        channel = nil
        closed = true
        allowReveal = nil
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
