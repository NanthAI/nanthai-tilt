import AppKit
import IOKit.pwr_mgt
import Network
import SwiftUI

func routes() -> [String] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    var hosts = [String]()
    var tail = [String]()
    var next = first
    while let current = next {
        let record = current.pointee
        next = record.ifa_next
        guard let address = record.ifa_addr, Int32(address.pointee.sa_family) == AF_INET,
            (record.ifa_flags & UInt32(IFF_UP)) != 0
        else { continue }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard
            getnameinfo(
                address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0,
                NI_NUMERICHOST) == 0
        else { continue }
        let ip = String(cString: buffer)
        if Invitation.tailAddress(ip) {
            tail.append(ip)
        } else if String(cString: record.ifa_name).hasPrefix("en") {
            hosts.append(ip)
        }
    }
    return Array((hosts.prefix(4) + tail.prefix(4)))
}

final class Host: ObservableObject {
    @Published private(set) var devices = [Invitation]()
    @Published private(set) var activeID: UUID?
    @Published private(set) var routeProblems = [UUID: String]()
    var saved: Invitation? { devices.first }
    var connectedName: String { activeID.map(deviceName) ?? L10n.text("Device") }
    func ownsPairing(_ id: UUID) -> Bool {
        invitingID == id || pendingPair?.id == id || devices.contains { $0.id == id }
    }
    @Published private(set) var invitation: Invitation?
    @Published private(set) var online = false
    @Published private(set) var approval: String?
    @Published private(set) var live = false
    @Published private(set) var status = L10n.text("Sharing is off")
    @Published private(set) var seconds = 0
    @Published private(set) var screen = false
    @Published private(set) var access = false
    @Published private(set) var lastConnected: Date?
    @Published var allowWindows = false {
        didSet {
            if !allowWindows && capture?.target.source.window == true {
                problem("Window sharing was disabled. Choose a display.")
            }
            if live { catalog() }
        }
    }
    private let preferences: UserDefaults?
    // Preferences are local to this Mac. The invitation's name always identifies the
    // Mac to the viewer, never the nickname chosen here for a trusted controller.
    @Published private var grants = [UUID: Bool]()
    @Published private var names = [UUID: String]()
    @Published var newDeviceName = ""
    @Published var newDeviceControl = false
    private func controlKey(_ id: UUID) -> String { "allowControl." + id.uuidString }
    private func nameKey(_ id: UUID) -> String { "controllerName." + id.uuidString }
    func deviceName(_ id: UUID) -> String { names[id] ?? L10n.format("Device %@", String(id.uuidString.prefix(6))) }
    func rename(_ id: UUID, to nickname: String) {
        guard devices.contains(where: { $0.id == id }) else { return }
        let label = Input.singleLine(nickname).trimmingCharacters(in: .whitespacesAndNewlines)
        names[id] = label.isEmpty ? L10n.format("Device %@", String(id.uuidString.prefix(6))) : String(label.prefix(60))
        preferences?.set(names[id], forKey: nameKey(id))
    }
    func allowsControl(_ id: UUID) -> Bool { grants[id] == true }
    func setControl(_ enabled: Bool, for id: UUID) {
        guard devices.contains(where: { $0.id == id }) else { return }
        grants[id] = enabled
        preferences?.set(enabled, forKey: controlKey(id))
        if activeID == id {
            if !enabled {
                focusCheck?.cancel()
                input.release()
            }
            if live { catalog() }
        }
    }
    private var selectedID: UUID? { activeID ?? (devices.count == 1 ? saved?.id : nil) }
    var control: Bool {
        get { selectedID.map(allowsControl) ?? (devices.isEmpty && newDeviceControl) }
        set {
            if let id = selectedID { setControl(newValue, for: id) }
            else if devices.isEmpty { newDeviceControl = newValue }
        }
    }
    @Published var allowAudio = false {
        didSet { if !allowAudio && sound { problem("Mac audio was disabled. Choose a display to resume.") } }
    }
    private var vault: Vault
    private let loopbackOnly: Bool
    private let targets: () async throws -> [Target]
    // A listener binds exactly one TLS key. Never pick a credential based on
    // an ID sent by a peer, even after it has authenticated to another port.
    private var listeners = [UUID: NWListener]()
    private var readyIDs = Set<UUID>()
    private var invitingID: UUID?
    private var peer: Link?
    private var expiry: UInt64 = 0
    private var last: UInt64 = 0
    private var pendingPair: Invitation?
    private var waitingForSave: Bool { pendingPair != nil }
    private var latestRefresh: UInt64 = 0
    private var catalogRequest = UUID()
    private var latestWake: UInt64 = 0
    private var selections = [UInt64]()
    private var selectionGeneration = UUID()
    private var serviceEpoch: Int?
    private var storageReady = true
    var committing: Bool { waitingForSave }
    var pendingDigits: String? {
        guard let record = pendingPair else { return nil }
        return peer?.channel?.code(record.id)
    }
    var canPairAnother: Bool {
        saved != nil && online && !live && peer == nil && invitingID == nil && !committing
    }
    private var gate = StreamGate()
    private var capture: Capture?
    private var sound = false
    private var input = MacInput()
    private var focusCheck: Task<Void, Never>?
    private var observers = [NSObjectProtocol]()
    private var locked = false
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var displayActivity: IOPMAssertionID = 0
    private var sharingActivity: NSObjectProtocol?
    @Published var preventSleep = false { didSet { updatePower() } }
    private func updatePower() {
        if let sharingActivity {
            ProcessInfo.processInfo.endActivity(sharingActivity)
            self.sharingActivity = nil
        }
        if preventSleep && online && saved != nil && !loopbackOnly {
            sharingActivity = ProcessInfo.processInfo.beginActivity(
                options: .idleSystemSleepDisabled, reason: L10n.text("Keep this Mac reachable while Tilt is sharing"))
        }
    }
    let name = String((Foundation.Host.current().localizedName ?? L10n.text("My Mac")).prefix(60))
    init(
        vault: Vault = Vault("host"), loopbackOnly: Bool = false,
        preferences: UserDefaults? = nil,
        targets: @escaping () async throws -> [Target] = Target.list
    ) {
        self.vault = vault
        self.loopbackOnly = loopbackOnly
        self.preferences = preferences ?? (loopbackOnly ? nil : .standard)
        self.targets = targets
        do {
            let records = try self.vault.read()
            guard Set(records.map(\.id)).count == records.count else { throw TiltError.storage }
            devices = records
        } catch {
            storageReady = false
            status = error.localizedDescription
        }
        for device in devices {
            grants[device.id] = self.preferences?.bool(forKey: controlKey(device.id)) ?? false
            // Prior releases could only pair with a Duo and had no local nickname.
            names[device.id] = self.preferences?.string(forKey: nameKey(device.id))
                ?? (devices.count == 1 ? "iPhone Duo" : nil)
        }
        check()
        let center = DistributedNotificationCenter.default()
        for (event, state) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(
                center.addObserver(forName: Notification.Name(event), object: nil, queue: .main) {
                    [weak self] _ in
                    self?.locked = state
                    if state {
                        self?.drop(L10n.text("Mac locked"))
                    } else if self?.online == true {
                        self?.status =
                            self?.invitation == nil ? L10n.text("Ready to connect") : L10n.text("Waiting for your device")
                    }
                })
        }
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(
                NSWorkspace.shared.notificationCenter.addObserver(forName: event, object: nil, queue: .main) {
                    [weak self] _ in self?.drop(L10n.text("Mac inactive"))
                })
        }
        let heartbeat = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer = heartbeat
        RunLoop.main.add(heartbeat, forMode: .common)
    }
    var unlocked: Bool {
        guard !locked, let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return info["CGSSessionScreenIsLocked"] as? Bool != true
            && info[kCGSessionOnConsoleKey as String] as? Bool == true
    }
    func check() {
        screen = CGPreflightScreenCaptureAccess()
        access = AXIsProcessTrusted()
    }
    func start() {
        guard storageReady else { status = TiltError.storage.localizedDescription; return }
        stop()
        check()
        if devices.isEmpty { invite() }
        else { for record in devices { listen(record, port: record.port) } }
    }

    func pairAnother() {
        guard canPairAnother else { return }
        newDeviceControl = false
        invite()
    }
    // Charge before revealing our ephemeral key. A route that disconnects
    // before hello (or even before its own reveal) still spends its slot.
    private var revealsLeft = 0
    private func invite() {
        revealsLeft = 3
        expiry = millis() + 120000
        seconds = 120
        newDeviceName = ""
        let record = Invitation(id: UUID(), name: name, addresses: loopbackOnly ? ["127.0.0.1"] : routes(),
                                port: 0, key: Invitation.newKey())
        invitingID = record.id
        let used = Set(devices.map(\.port))
        let port = loopbackOnly ? 0 : (UInt16(43879)...UInt16(43979)).first { !used.contains($0) } ?? 0
        listen(record, port: port)
    }
    func cancelPairing(_ reason: String = L10n.text("Pairing cancelled")) {
        guard invitingID != nil || committing else { return }
        drop(reason)
    }
    private func advertise(_ record: Invitation) {
        guard !loopbackOnly else { return }
        let epoch = Invitation.discoveryEpoch
        if serviceEpoch == nil { serviceEpoch = epoch }
        listeners[record.id]?.service = NWListener.Service(name: record.serviceName(epoch), type: Invitation.service)
    }
    private func listenerFailed(_ id: UUID, _ reason: String) {
        if id == invitingID { cancelPairing(reason); return }
        cancelListener(id)
        routeProblems[id] = reason
        if !live { status = reason }
    }
    private func listen(_ record: Invitation, port: UInt16) {
        if !online { status = L10n.text("Starting…") }
        let id = record.id
        do {
            let server = try NWListener(
                using: Transport.parameters(record.key, localTest: loopbackOnly),
                on: NWEndpoint.Port(rawValue: port) ?? .any)
            listeners[id] = server
            advertise(record)
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server, self.listeners[id] === server else { return }
                switch state {
                case .ready:
                    guard let port = server.port, port.rawValue > 1023 else {
                        self.listenerFailed(id, L10n.text("No listening port available."))
                        return
                    }
                    if id == self.invitingID {
                        var invitation = record
                        invitation.port = port.rawValue
                        self.invitation = invitation
                        self.status = L10n.text("Waiting for your device")
                    } else {
                        let issue = port.rawValue == record.port ? nil
                            : L10n.format("Nearby only. Port %@ is busy. Free it and restart sharing for Tailscale.", String(record.port))
                        self.routeProblems[id] = issue
                        if !self.live && self.invitingID == nil {
                            self.status = issue ?? L10n.text("Ready to connect")
                        }
                    }
                    self.readyIDs.insert(id)
                    self.online = true
                    self.updatePower()
                case .waiting(.posix(.EADDRINUSE)) where port != 0,
                     .failed(.posix(.EADDRINUSE)) where port != 0:
                    self.cancelListener(id)
                    self.listen(record, port: 0)
                case .failed(let err): self.listenerFailed(id, err.localizedDescription)
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                guard let self, let server, self.listeners[id] === server, self.readyIDs.contains(id),
                    self.unlocked else {
                    connection.cancel()
                    return
                }
                self.offer(connection, id)
            }
            server.start(queue: .main)
        } catch NWError.posix(.EADDRINUSE) where port != 0 {
            listen(record, port: 0)
        } catch { listenerFailed(id, error.localizedDescription) }
    }
    // Do not let a socket that has not completed TLS reserve the active controller.
    private var candidates = [ObjectIdentifier: (id: UUID, link: Link)]()
    private func offer(_ connection: NWConnection, _ id: UUID) {
        // A single LAN source must not occupy every pending TLS slot.
        // Staggered alternatives for this device can still compete for the first hello.
        let fromSameHost = candidates.values.filter {
            guard case .hostPort(let address, _) = connection.endpoint,
                  case .hostPort(let existing, _) = $0.link.connection.endpoint else { return false }
            return address == existing
        }
        guard candidates.count < 8, fromSameHost.count < 3 else {
            connection.cancel()
            return
        }
        let link = Link(connection, host: true)
        let key = ObjectIdentifier(link)
        candidates[key] = (id, link)
        if invitingID == id {
            link.allowReveal = { [weak self] in
                guard let self, self.invitingID == id, self.peer == nil,
                      millis() < self.expiry, self.revealsLeft > 0 else { return false }
                self.revealsLeft -= 1
                return true
            }
        }
        link.ended = { [weak self] _ in self?.candidates.removeValue(forKey: key) }
        // Only the route selected by the viewer sends hello. Completing TLS
        // first on this end does not win the race. Never replace a pending approval.
        link.receive = { [weak self, weak link] packet in
            guard let self, let link, self.candidates.removeValue(forKey: key) != nil else { return }
            guard case .message(.hello(2, let requested)) = packet, requested == id,
                  self.readyIDs.contains(id), self.unlocked else {
                link.close()
                return
            }
            if self.invitingID != nil && self.invitingID != id ||
                self.peer != nil && !(self.live && self.activeID == id) {
                // An authenticated second device cannot displace a connection or an approval.
                link.receive = nil
                link.transmit(.message(.problem("This Mac is in use. Finish pairing or disconnect the other device first."))) {
                    link.close()
                }
                return
            }
            if self.live { self.drop(L10n.text("Reconnecting…")) }
            self.peer = link
            self.last = millis()
            link.ended = { [weak self, weak link] reason in
                if let self, self.peer === link { self.drop(reason) }
            }
            link.receive = { [weak self, weak link] packet in
                guard let self, self.peer === link else { return }
                guard case .message(let msg) = packet else { self.drop(L10n.text("Invalid message")); return }
                self.receive(msg, id)
            }
            self.receive(.hello(2, id), id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak link] in
            guard let self, let link, self.candidates[key]?.link === link else { return }
            self.candidates.removeValue(forKey: key)?.link.close()
        }
        link.start()
    }
    func approve() {
        guard var record = invitation, approval != nil, millis() < expiry, unlocked,
              let channel = peer?.channel else { return }
        record.key = channel.pairingKey(record.id)
        pendingPair = record
        invitation = nil
        approval = nil
        last = millis()
        status = L10n.text("Confirm the digits on your other device.")
        invitingID = nil
        cancelListener(record.id)
        peer?.send(.paired(record.id))
    }
    private func receive(_ msg: Message, _ id: UUID) {
        guard unlocked else {
            drop(L10n.text("Locked"))
            return
        }
        if !live {
            if let record = pendingPair {
                guard msg == .accepted, id == record.id, millis() < expiry else { drop(L10n.text("Pairing interrupted")); return }
                let updated = devices + [record]
                do { try vault.write(updated) } catch {
                    pendingPair = nil
                    drop(error.localizedDescription)
                    return
                }
                devices = updated
                rename(id, to: newDeviceName)
                setControl(newDeviceControl, for: id)
                newDeviceControl = false
                newDeviceName = ""
                pendingPair = nil
                // The invitation listener and all stale handshakes were retired on approval.
                // Keep other credentials listening, even if the final receipt is interrupted.
                let enrolled = peer
                peer = nil
                enrolled?.receive = nil
                enrolled?.ended = nil
                enrolled?.transmit(.message(.accepted)) { enrolled?.close() }
                listen(record, port: record.port)
                return
            }
            guard case .hello(2, let requestID) = msg, id == requestID, approval == nil else {
                drop(L10n.text("Incompatible request"))
                return
            }
            if invitation?.id == id {
                guard let channel = peer?.channel else { drop(L10n.text("Pairing interrupted")); return }
                approval = channel.code(id)
                status = L10n.text("Compare with the device in front of you")
                if !loopbackOnly { NSApp.activate(ignoringOtherApps: true) }
                return
            }
            guard devices.contains(where: { $0.id == id }) else {
                drop(L10n.text("Unknown Mac"))
                return
            }
            activeID = id
            live = true
            lastConnected = Date()
            last = millis()
            status = L10n.format("%@ connected", connectedName)
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: L10n.text("Active Tilt session"))
            peer?.send(.accepted)
            peer?.send(.pulse(last))
            catalog()
            return
        }
        switch msg {
        case .stop: drop(L10n.text("Ready to connect"))
        case .refresh:
            let now = millis()
            guard latestRefresh == 0 || now >= latestRefresh + 1000 else { return }
            latestRefresh = now
            catalog()
        case .wakeDisplay:
            let now = millis()
            guard !loopbackOnly, control, latestWake == 0 || now >= latestWake + 3000 else { return }
            latestWake = now
            let result = IOPMAssertionDeclareUserActivity(
                L10n.text("Tilt remote display request") as CFString, kIOPMUserActiveRemote, &displayActivity)
            peer?.send(
                .notice(
                    result == kIOReturnSuccess
                        ? "Requested display wake. Reselect a display if needed."
                        : "Display wake is unavailable."))
        case .reply(let sent):
            let now = millis()
            if sent <= now && now - sent < 5000 { last = now }
        case .select(let name, let q, let a, let id):
            let now = millis()
            selections.removeAll { now >= $0 + 1500 }
            guard selections.count < 5 else { problem("Please wait before switching displays again."); return }
            selections.append(now)
            select(name, q, a, id)
        case .viewed(let id, let count):
            let before = gate.seen
            gate.acknowledge(id, count, now: millis())
            if gate.seen > before { capture?.release(Int(gate.seen - before)) }
        case .input(let token, let time, let action, let request, let fromViewer):
            if action == .release && token == gate.token {
                input.release()
                return
            }
            guard control, access, let capture, gate.permits(token, pulse: time, now: millis()), action.valid else {
                return
            }
            input.fromViewer = fromViewer == true
            let warning = input.apply(action, target: capture.target) { point in
                if let request, !loopbackOnly { checkFocus(request, at: point, token: token) }
            }
            if let warning { peer?.send(.notice(warning)) }
        default: drop(L10n.text("Unexpected request"))
        }
    }
    private func checkFocus(_ request: UUID, at point: CGPoint, token: UUID) {
        focusCheck?.cancel()
        focusCheck = Task { @MainActor [weak self] in
            // Mouse events are delivered asynchronously. Let the app handle the click first.
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled, let self, self.live, self.unlocked, self.control,
                self.gate.token == token, let target = self.capture?.target,
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            let editable = await TextFocus.check(pid, point: point)
            guard !Task.isCancelled, self.live, self.unlocked, self.control, self.gate.token == token else { return }
            let sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            // TextFocus already checked that the tapped point is inside the field.
            let visible = editable && sameApp && (target.owner == nil || MacInput.windowIsFront(target))
            self.peer?.send(.textFocus(token, request, visible))
        }
    }
    func catalog() {
        check()
        let request = UUID()
        catalogRequest = request
        Task { @MainActor [weak self, weak peer] in
            do {
                guard let list = self?.targets else { return }
                let targets = try await list()
                guard let self, let peer, self.peer === peer, self.catalogRequest == request else { return }
                peer.send(.catalog(targets.map(\.source).filter { self.allowWindows || !$0.window }, self.control && self.access))
            } catch {
                guard let self, let peer, self.peer === peer, self.catalogRequest == request else { return }
                // A transient list failure must not tear down a healthy stream.
                if self.capture != nil && self.screen {
                    peer.send(.notice("Couldn’t refresh windows. Try Refresh list again."))
                } else {
                    self.problem((error as? TiltError)?.rawValue ?? error.localizedDescription)
                }
            }
        }
    }
    private func select(_ name: String, _ quality: Quality, _ audio: Bool, _ token: UUID) {
        clear()
        let generation = selectionGeneration
        gate.token = token
        sound = audio && allowAudio
        if audio && !sound { peer?.send(.notice("Allow audio in Tilt on the Mac first.")) }
        Task { @MainActor [weak self] in
            do {
                guard let list = self?.targets else { return }
                let targets = try await list()
                guard let self, self.selectionGeneration == generation, self.gate.token == token, self.live else { return }
                guard let target = targets.first(where: { $0.source.id == name && (self.allowWindows || !$0.source.window) }) else {
                    throw TiltError.missing
                }
                let stream = try Capture(target: target, quality: quality, sound: self.sound)
                self.capture = stream
                stream.video = { [weak self] bytes in
                    guard let self, self.selectionGeneration == generation, self.gate.token == token, self.gate.available else { return }
                    let n = self.gate.queued(at: millis())
                    self.peer?.transmit(.video(token, n, bytes))
                }
                stream.audio = { [weak self] bytes in
                    guard let self, self.selectionGeneration == generation, self.sound else { return }
                    self.peer?.transmit(.audio(token, bytes))
                }
                stream.failed = { [weak self] in
                    if self?.selectionGeneration == generation { self?.problem($0) }
                }
                self.status = self.sound
                    ? L10n.format("Sharing %@ · Audio on", target.source.displayName)
                    : L10n.format("Sharing %@", target.source.displayName)
                self.peer?.send(.streaming(token, target.source, self.sound))
                try await stream.start()
            } catch {
                guard self?.selectionGeneration == generation, self?.gate.token == token else { return }
                self?.problem((error as? TiltError)?.rawValue ?? error.localizedDescription)
            }
        }
    }
    // Send the original message so the receiver can use its own language.
    private func problem(_ text: String) {
        clear()
        status = L10n.text(text)
        peer?.send(.problem(text))
    }
    private func tick() {
        let now = millis()
        if online, !loopbackOnly, serviceEpoch != Invitation.discoveryEpoch {
            serviceEpoch = Invitation.discoveryEpoch
            devices.forEach(advertise)
            if let invitation { advertise(invitation) }
        }
        if let id = invitingID {
            if now >= expiry || (revealsLeft == 0 && peer == nil && !candidates.values.contains { $0.id == id }) {
                cancelPairing(L10n.text("Pairing expired"))
                return
            }
            seconds = Int((expiry - now + 999) / 1000)
        }
        guard let peer else { return }
        guard unlocked else {
            drop(L10n.text("Mac locked"))
            return
        }
        if approval != nil { return }
        // The other device may still be comparing the digits after host approval.
        if pendingPair != nil {
            if now >= expiry { drop(L10n.text("Pairing expired")) }
            return
        }
        if now > last + 8000 || (gate.oldest.map { now > $0 + 8000 } ?? false) {
            drop(TiltError.timeout.localizedDescription)
            return
        }
        if live {
            if let target = capture?.target, let id = target.displayID,
                CGDisplayIsOnline(id) == 0 || CGDisplayBounds(id) != target.bounds
            {
                problem("Display changed. Refresh displays and select a source.")
                catalog()
            }
            input.expire(now)
            if gate.stalled(at: now) { input.release() }
            peer.send(.pulse(now))
        }
    }
    private func clear() {
        focusCheck?.cancel()
        focusCheck = nil
        selectionGeneration = UUID()
        gate = StreamGate()
        input.release()
        capture?.stop()
        capture = nil
        sound = false
    }
    private func drop(_ reason: String) {
        // An interrupted comparison must never leave a reusable invitation or
        // let an unrelated device inherit a name or control choice.
        if let id = invitingID {
            invitingID = nil
            invitation = nil
            cancelListener(id)
        }
        newDeviceName = ""
        if saved != nil { newDeviceControl = false }
        clear()
        if displayActivity != 0 {
            _ = IOPMAssertionRelease(displayActivity)
            displayActivity = 0
        }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        live = false
        activeID = nil
        approval = nil
        let interrupted = waitingForSave
        pendingPair = nil
        selections.removeAll()
        latestRefresh = 0
        peer?.close()
        peer = nil
        status = interrupted ? L10n.text("Pairing interrupted. Remove this Mac on the other device if listed, then create a new invitation.") : reason
    }
    private func cancelListener(_ id: UUID) {
        listeners.removeValue(forKey: id)?.cancel()
        readyIDs.remove(id)
        online = !readyIDs.isEmpty
        updatePower()
        for (key, candidate) in candidates where candidate.id == id {
            candidates.removeValue(forKey: key)?.link.close()
        }
    }
    func stop(_ reason: String = L10n.text("Sharing is off")) {
        drop(reason)
        for id in Array(listeners.keys) { cancelListener(id) }
        routeProblems.removeAll()
    }
    func forget() {
        if devices.count == 1, let id = saved?.id { forget(id) }
    }
    func forget(_ id: UUID) {
        guard devices.contains(where: { $0.id == id }), invitingID == nil, !committing else { return }
        let remaining = devices.filter { $0.id != id }
        do {
            try vault.write(remaining)
            cancelListener(id)
            if activeID == id { drop(L10n.text("Device removed")) }
            preferences?.removeObject(forKey: controlKey(id))
            preferences?.removeObject(forKey: nameKey(id))
            grants[id] = nil
            names[id] = nil
            routeProblems[id] = nil
            devices = remaining
            if remaining.isEmpty {
                preferences?.removeObject(forKey: "shareOnLaunch")
                stop()
                newDeviceControl = false
                allowAudio = false
                allowWindows = false
                lastConnected = nil
            }
        } catch { status = error.localizedDescription }
    }
}
