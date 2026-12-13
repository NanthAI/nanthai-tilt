import Foundation
import Network
import Security

func securityChecks() throws {
    let id = UUID()
    let a = Handshake(), b = Handshake()
    let binding = Invitation.newKey()
    let mac = try a.complete(commitment: b.commitment, reveal: b.reveal, binding: binding, host: true)
    let phone = try b.complete(commitment: a.commitment, reveal: a.reveal, binding: binding, host: false)
    expect(mac.code(id) == phone.code(id) && mac.code(id).count == 6, "independent comparison")
    expect(mac.pairingKey(id) == phone.pairingKey(id), "independent keys")
    let unrelated = try a.complete(commitment: b.commitment, reveal: b.reveal,
                                   binding: Invitation.newKey(), host: true)
    expect(mac.pairingKey(id) != unrelated.pairingKey(id), "TLS binding")
    expect(mac.pairingKey(id) != phone.pairingKey(UUID()), "invitation binding")
    expect((try? a.complete(commitment: a.commitment, reveal: b.reveal,
                            binding: binding, host: true)) == nil, "commitment checked")
    let clear = try Packet.message(.refresh).frame()
    let bytes = Data(try mac.seal(clear).dropFirst(4))
    expect((try? mac.open(bytes)) == nil, "independent traffic directions")
    var changed = bytes
    changed[0] ^= 1
    expect((try? phone.open(changed)) == nil, "packet authentication")
    expect(try phone.open(bytes) == clear.dropFirst(4), "first packet")
    expect((try? phone.open(bytes)) == nil, "packet replay refused")
    expect(!Input.insert("a" + String(repeating: "\u{301}", count: 20)).valid, "never split a grapheme")
    var vault = Vault("memory", memoryOnly: true)
    let attrs = vault.insertion(Data())
    expect(attrs[kSecAttrSynchronizable as String] as? Bool == false, "no sync")
    expect(attrs[kSecUseDataProtectionKeychain as String] as? Bool == true, "Mac data protection")
    expect(attrs[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
           "device bound")
    let record = Invitation(id: id, name: "Test", addresses: ["127.0.0.1"], port: 54112, key: binding)
    expect(record.serviceName(1) != record.serviceName(2), "discovery rotates")
    expect((try? Invitation.parse(record.text.replacingOccurrences(of: "tilt2:", with: "tilt1:"))) == nil,
           "no old enrollment")
    try vault.write([record])
    let suite = "Tilt.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func reload() -> Host {
        Host(vault: vault, loopbackOnly: true, preferences: defaults, targets: { [] })
    }
    let original = reload()
    expect(!original.control, "view-only default")
    original.control = true
    let resumed = reload()
    expect(resumed.control, "explicit control opt-in survives restart")
    resumed.control = false
    expect(!reload().control, "view-only survives restart")
    resumed.control = true
    resumed.forget()
    expect(!reload().control, "forget removes control permission")

    let local = NWParameters.tcp
    local.requiredInterfaceType = .loopback
    let occupied = try NWListener(using: local)
    occupied.newConnectionHandler = { $0.cancel() }
    occupied.start(queue: .main)
    defer { occupied.cancel() }
    waitFor("reserved test port") { (occupied.port?.rawValue ?? 0) > 1023 }
    var pinned = record
    pinned.port = occupied.port!.rawValue
    try vault.write([pinned])
    let fallback = reload()
    defer { fallback.stop() }
    fallback.start()
    waitFor("occupied port fallback") { fallback.online }
    expect(fallback.saved?.port == pinned.port && fallback.status.contains("Nearby only"),
           "fallback preserves the saved route and describes its limitation")
    fallback.stop()

    let host = Host(vault: Vault("host", memoryOnly: true), loopbackOnly: true, targets: { [] })
    defer { host.stop() }
    host.start()
    waitFor("interrupted pairing listener") { host.invitation != nil }
    let limited = host.invitation!
    for index in 1...3 {
        let route = Link(NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: limited.port)!,
                                      using: Transport.parameters(limited.key, localTest: true)), host: false)
        route.start()
        waitFor("staggered route \(index)") { route.channel != nil }
        route.close()
    }
    waitFor("unused invitation retires after three reveals") { host.invitation == nil }
    expect(!host.live && host.saved == nil, "failed routes never create trust")
    host.start()
    waitFor("new invitation has a fresh budget") { host.invitation != nil }
    let invite = host.invitation!
    let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: invite.port)!,
                                  using: Transport.parameters(invite.key, localTest: true))
    let other = Link(NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: invite.port)!,
                                  using: Transport.parameters(invite.key, localTest: true)), host: false)
    defer { other.close() }
    other.start()
    waitFor("idle route completes TLS first") { other.channel != nil }
    expect(host.approval == nil && !host.live, "idle route has no claim to the session")
    let link = Link(connection, host: false)
    defer { link.close() }
    link.ready = { [weak link] in link?.send(.hello(2, invite.id)) }
    link.receive = { [weak link] packet in
        if case .message(.paired) = packet { link?.close() }
    }
    link.start()
    waitFor("interrupted pairing approval") { host.approval != nil }
    host.approve()
    waitFor("interrupted enrollment reset") { !host.committing }
    expect(host.saved == nil && !host.online && host.status.contains("interrupted"), "no orphan Mac credential")
    host.start()
    waitFor("retry without Forget Duo") { host.invitation != nil && host.invitation?.id != invite.id }
}
