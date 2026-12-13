import Foundation
import Network

func multiHostChecks() throws {
    // Both viewers use the production protocol, with isolated records and no display capture.
    let suite = "Tilt.multi." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var vault = Vault("multi-host", memoryOnly: true)
    let host = Host(vault: vault, loopbackOnly: true, preferences: defaults, targets: { [] })
    let duo = Client(vault: Vault("multi-duo", memoryOnly: true), loopbackOnly: true)
    let book = Client(vault: Vault("multi-book", memoryOnly: true), loopbackOnly: true)
    defer {
        duo.leave()
        book.leave()
        host.stop()
    }
    host.control = true
    host.start()
    waitFor("first invitation") { host.invitation != nil }
    duo.pair(host.invitation!.text)
    waitFor("approve first controller") { host.approval != nil }
    duo.confirmDigits(duo.approvalCode!)
    host.approve()
    waitFor("first controller live") { duo.connected && host.live }
    let phone = duo.macs[0]
    expect(host.control && host.ownsPairing(phone.id), "preserve first controller’s permission")
    host.pairAnother()
    expect(!host.canPairAnother && host.invitation == nil && host.activeID == phone.id,
           "a live session cannot reveal an invitation")
    duo.leave()
    waitFor("idle after first controller") { host.canPairAnother }
    host.pairAnother()
    waitFor("second invitation") { host.invitation != nil }
    let rejected = host.invitation!
    expect(host.ownsPairing(rejected.id) && !host.newDeviceControl, "fresh invitation starts view-only")
    book.pair(rejected.text)
    waitFor("independent comparison") { host.approval != nil && host.approval == book.approvalCode }
    host.cancelPairing()
    waitFor("decline second controller") { !book.busy }
    expect(host.devices == [phone] && host.online && !host.ownsPairing(rejected.id),
           "cancelling another invitation leaves existing trust intact")
    duo.connect(phone)
    waitFor("original viewer after cancellation") { duo.connected && host.control }
    duo.leave()
    waitFor("idle for retry") { host.canPairAnother }
    host.pairAnother()
    waitFor("interrupted invitation") { host.invitation != nil }
    book.pair(host.invitation!.text)
    waitFor("interrupted comparison") { host.approval != nil }
    host.newDeviceName = "Temporary"
    host.newDeviceControl = true
    book.leave()
    waitFor("interrupted comparison retires invitation") { host.canPairAnother && host.invitation == nil }
    expect(host.newDeviceName.isEmpty && !host.newDeviceControl && host.allowsControl(phone.id),
           "failed comparison discards pending nickname and permissions only")
    host.pairAnother()
    waitFor("retry second invitation") { host.invitation != nil }
    let invite = host.invitation!
    book.pair(invite.text)
    waitFor("second controller approval") { host.approval != nil && host.approval == book.approvalCode }
    duo.connect(phone)
    waitFor("saved device waits for pairing") { !duo.busy }
    expect(!duo.connected && host.approval == book.approvalCode && host.approval != nil,
           "existing controller cannot replace pending approval")
    book.confirmDigits(book.approvalCode!)
    host.newDeviceName = "  Air\n13  "
    host.approve()
    expect(host.ownsPairing(invite.id), "self-pairing guard remains during commit")
    waitFor("second controller live", seconds: 8) { host.live && book.connected }
    let laptop = book.macs[0]
    expect(host.devices == [phone, laptop], "retain prior key and port verbatim")
    expect(laptop.key != invite.key && laptop.key != phone.key && laptop.port != phone.port,
           "distinct pairing keys and routes")
    expect(host.connectedName == "Air 13" && laptop.name == host.name, "device nickname stays local")
    expect(!host.control && host.allowsControl(phone.id), "new viewer inherits no control")
    duo.connect(phone)
    waitFor("second viewer refused") { !duo.busy }
    expect(!duo.connected && host.activeID == laptop.id && book.connected, "busy session is never displaced")
    expect(duo.status.contains("in use"), "busy device gets a clear explanation")
    host.setControl(true, for: laptop.id)
    expect(host.control, "grant to connected viewer")
    host.setControl(false, for: laptop.id)
    expect(!host.control && host.allowsControl(phone.id), "independent control opt-out")
    host.rename(phone.id, to: "My Duo")
    book.leave()
    waitFor("no live controller") { !host.live }

    // Authenticate on one listener but request the other device's ID.
    func open(_ record: Invitation) -> Link {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: record.port)!,
                                      using: Transport.parameters(record.key, localTest: true))
        let link = Link(connection, host: false)
        link.start()
        waitFor("handshake before hello") { link.channel != nil }
        return link
    }
    let crossed = open(laptop)
    defer { crossed.close() }
    crossed.send(.hello(2, phone.id))
    waitFor("wrong listener ID rejected") { crossed.closed }
    expect(!host.live && host.activeID == nil, "no switch to another device's control grant")

    try vault.write(host.devices)
    host.stop()
    let resumed = Host(vault: vault, loopbackOnly: true, preferences: defaults, targets: { [] })
    defer { resumed.stop() }
    expect(resumed.devices == [phone, laptop] && resumed.allowsControl(phone.id)
           && !resumed.allowsControl(laptop.id) && resumed.deviceName(phone.id) == "My Duo"
           && resumed.deviceName(laptop.id) == "Air 13", "multiple credentials, permissions and names reload")
    resumed.start()
    waitFor("multi-device share restarted") { resumed.online }
    duo.connect(phone)
    waitFor("first viewer after restart") { duo.connected && resumed.live && resumed.control }
    duo.leave()
    waitFor("first viewer disconnected") { !resumed.live }
    book.connect(laptop)
    waitFor("second viewer after restart") { book.connected && resumed.live && !resumed.control }
    resumed.forget()
    expect(resumed.devices == [phone, laptop], "revocation of multiple records requires an explicit ID")
    let waiting = open(phone)
    defer { waiting.close() }
    resumed.forget(phone.id)
    waitFor("revoke closes pending TLS candidate") { waiting.closed }
    expect(resumed.online && resumed.activeID == laptop.id && resumed.devices == [laptop] && book.connected,
           "forgetting idle viewer leaves active viewer alone")
    expect(!resumed.ownsPairing(phone.id) && !resumed.allowsControl(phone.id), "old grant removed")
    resumed.forget(laptop.id)
    waitFor("revoke active viewer") { !book.connected && !resumed.online && !resumed.live }
    expect(resumed.devices.isEmpty, "forgetting the final device stops sharing")
    print("PASS · two controllers, independent trust, busy refusal, routing, reload and targeted revoke")
}
