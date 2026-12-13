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
    @Published private(set) var saved: Invitation?
    @Published private(set) var invitation: Invitation?
    @Published private(set) var online = false
    @Published private(set) var approval: String?
    @Published private(set) var live = false
    @Published private(set) var status = "Sharing is off"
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
    private var controlKey: String? { saved.map { "allowControl." + $0.id.uuidString } }
    @Published var control = false {
        didSet {
            if let controlKey { preferences?.set(control, forKey: controlKey) }
            if !control {
                focusCheck?.cancel()
                input.release()
            }
            if live { catalog() }
        }
    }
    @Published var allowAudio = false {
        didSet { if !allowAudio && sound { problem("Mac audio was disabled. Choose a display to resume.") } }
    }
    private var vault: Vault
    private let loopbackOnly: Bool
    private let targets: () async throws -> [Target]
    private var listener: NWListener?
    private var peer: Link?
    private var expiry: UInt64 = 0
    private var last: UInt64 = 0
    private var pendingPair: Invitation?
    private var waitingForSave: Bool { pendingPair != nil }
    private var latestRefresh: UInt64 = 0
    private var latestWake: UInt64 = 0
    private var selections = [UInt64]()
    private var selectionGeneration = UUID()
    private var serviceEpoch: Int?
    private var storageReady = true
    var committing: Bool { waitingForSave }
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
                options: .idleSystemSleepDisabled, reason: "Keep this Mac reachable while Tilt is sharing")
        }
    }
    let name = String((Foundation.Host.current().localizedName ?? "My Mac").prefix(60))
    init(
        vault: Vault = Vault("host"), loopbackOnly: Bool = false,
        preferences: UserDefaults? = nil,
        targets: @escaping () async throws -> [Target] = Target.list
    ) {
        self.vault = vault
        self.loopbackOnly = loopbackOnly
        self.preferences = preferences ?? (loopbackOnly ? nil : .standard)
        self.targets = targets
        do { saved = try self.vault.read().first } catch {
            storageReady = false
            status = error.localizedDescription
        }
        if let controlKey { control = self.preferences?.bool(forKey: controlKey) ?? false }
        check()
        let center = DistributedNotificationCenter.default()
        for (event, state) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(
                center.addObserver(forName: Notification.Name(event), object: nil, queue: .main) {
                    [weak self] _ in
                    self?.locked = state
                    if state {
                        self?.drop("Mac locked")
                    } else if self?.online == true {
                        self?.status =
                            self?.invitation == nil ? "Ready to connect" : "Scan with Tilt on your Duo"
                    }
                })
        }
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(
                NSWorkspace.shared.notificationCenter.addObserver(forName: event, object: nil, queue: .main) {
                    [weak self] _ in self?.drop("Mac inactive")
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
        guard storageReady else { status = TiltError.storage.rawValue; return }
        stop()
        check()
        if saved == nil {
            expiry = millis() + 120000
            seconds = 120
        }
        let record =
            saved
            ?? Invitation(
                id: UUID(), name: name, addresses: loopbackOnly ? ["127.0.0.1"] : routes(), port: 0,
                key: Invitation.newKey())
        listen(record, port: loopbackOnly ? record.port : (record.port == 0 ? 43879 : record.port))
    }
    private func advertise(_ record: Invitation) {
        guard !loopbackOnly else { return }
        let epoch = Invitation.discoveryEpoch
        serviceEpoch = epoch
        listener?.service = NWListener.Service(name: record.serviceName(epoch), type: Invitation.service)
    }
    private func listen(_ record: Invitation, port: UInt16) {
        status = "Starting…"
        do {
            let server = try NWListener(
                using: Transport.parameters(record.key, localTest: loopbackOnly),
                on: NWEndpoint.Port(rawValue: port) ?? .any)
            listener = server
            advertise(record)
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server, self.listener === server else { return }
                switch state {
                case .ready:
                    guard let port = server.port, port.rawValue > 1023 else {
                        self.stop("No listening port available.")
                        return
                    }
                    if self.saved == nil {
                        var invitation = record
                        invitation.port = port.rawValue
                        self.invitation = invitation
                        self.status = "Scan with Tilt on your Duo"
                    } else {
                        self.status = port.rawValue == record.port ? "Ready to connect"
                            : "Nearby only. Port \(record.port) is busy. Free it and restart sharing for Tailscale."
                    }
                    self.online = true
                    self.updatePower()
                case .waiting(.posix(.EADDRINUSE)) where port != 0,
                     .failed(.posix(.EADDRINUSE)) where port != 0:
                    self.cancelListener()
                    self.listen(record, port: 0)
                case .failed(let err): self.stop(err.localizedDescription)
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                guard let self, let server, self.listener === server, self.online, self.unlocked else {
                    connection.cancel()
                    return
                }
                self.offer(connection, record.id)
            }
            server.start(queue: .main)
        } catch NWError.posix(.EADDRINUSE) where port != 0 {
            listen(record, port: 0)
        } catch { stop(error.localizedDescription) }
    }
    // Do not let a socket that has not completed TLS reserve the active controller.
    private var candidates = [ObjectIdentifier: Link]()
    private func offer(_ connection: NWConnection, _ id: UUID) {
        // A single LAN source must not occupy every pending TLS slot.
        // Staggered alternatives for this Duo can still compete for the first hello.
        let fromSameHost = candidates.values.filter {
            guard case .hostPort(let address, _) = connection.endpoint,
                  case .hostPort(let existing, _) = $0.connection.endpoint else { return false }
            return address == existing
        }
        guard candidates.count < 8, fromSameHost.count < 3 else {
            connection.cancel()
            return
        }
        let link = Link(connection, host: true)
        let key = ObjectIdentifier(link)
        candidates[key] = link
        link.ended = { [weak self] _ in self?.candidates.removeValue(forKey: key) }
        // Only the route actually selected on Duo sends hello. Completing TLS
        // first on this end does not win the race. Never replace a pending approval.
        link.receive = { [weak self, weak link] packet in
            guard let self, let link, self.candidates.removeValue(forKey: key) != nil else { return }
            guard case .message(.hello(2, id)) = packet, self.unlocked,
                  self.peer == nil || (self.live && self.saved?.id == id) else {
                link.close()
                return
            }
            if self.live { self.drop("Reconnecting…") }
            self.peer = link
            self.last = millis()
            link.ended = { [weak self, weak link] reason in
                if let self, self.peer === link { self.drop(reason) }
            }
            link.receive = { [weak self, weak link] packet in
                guard let self, self.peer === link else { return }
                guard case .message(let msg) = packet else { self.drop("Invalid message"); return }
                self.receive(msg, id)
            }
            self.receive(.hello(2, id), id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak link] in
            guard let self, let link, self.candidates[key] === link else { return }
            self.candidates.removeValue(forKey: key)?.close()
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
        status = "Saving pairing on Duo…"
        cancelListener()
        peer?.send(.paired(record.id))
    }
    private func receive(_ msg: Message, _ id: UUID) {
        guard unlocked else {
            drop("Locked")
            return
        }
        if !live {
            if let record = pendingPair {
                guard msg == .accepted else { stop(); return }
                do { try vault.write([record]) } catch { stop(error.localizedDescription); return }
                saved = record
                if let controlKey { preferences?.set(control, forKey: controlKey) }
                pendingPair = nil
                // Confirm persistence before switching the listener to the retained key.
                peer?.receive = nil
                peer?.transmit(.message(.accepted)) { [weak self] in self?.start() }
                return
            }
            guard case .hello(2, let requestID) = msg, id == requestID, approval == nil else {
                drop("Incompatible request")
                return
            }
            if invitation != nil {
                guard let channel = peer?.channel else { drop("Pairing interrupted"); return }
                approval = channel.code(id)
                status = "Approve only the Duo in front of you"
                if !loopbackOnly { NSApp.activate(ignoringOtherApps: true) }
                return
            }
            guard saved?.id == id else {
                drop("Unknown Mac")
                return
            }
            live = true
            lastConnected = Date()
            last = millis()
            status = "Duo connected"
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Active Tilt session")
            peer?.send(.accepted)
            peer?.send(.pulse(last))
            catalog()
            return
        }
        switch msg {
        case .stop: drop("Ready to connect")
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
                "Tilt remote display request" as CFString, kIOPMUserActiveRemote, &displayActivity)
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
        case .input(let token, let time, let action, let request):
            if action == .release && token == gate.token {
                input.release()
                return
            }
            guard control, access, let capture, gate.permits(token, pulse: time, now: millis()), action.valid else {
                return
            }
            if let warning = input.apply(action, target: capture.target) {
                peer?.send(.notice(warning))
            } else if let request, case .point(let x, let y, false) = action, !loopbackOnly {
                checkFocus(request, at: MacInput.clickPosition(x, y, in: capture.target.bounds), token: token)
            }
        default: drop("Unexpected request")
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
            let visible = editable && sameApp && (target.owner != nil
                ? MacInput.windowIsFront(target) : MacInput.focusVisible(in: target.bounds))
            self.peer?.send(.textFocus(token, request, visible))
        }
    }
    func catalog() {
        check()
        Task { @MainActor [weak self, weak peer] in
            do {
                guard let list = self?.targets else { return }
                let targets = try await list()
                guard let self, let peer, self.peer === peer else { return }
                peer.send(.catalog(targets.map(\.source).filter { self.allowWindows || !$0.window }, self.control && self.access))
            } catch { if let peer, self?.peer === peer { self?.problem(error.localizedDescription) } }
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
                stream.audio = { [weak self] bytes in self?.peer?.transmit(.audio(token, bytes)) }
                stream.failed = { [weak self] in
                    if self?.selectionGeneration == generation { self?.problem($0) }
                }
                self.status = "Sharing " + target.source.title + (self.sound ? " · Audio on" : "")
                self.peer?.send(.streaming(token, target.source, self.sound))
                try await stream.start()
            } catch { if self?.selectionGeneration == generation, self?.gate.token == token { self?.problem(error.localizedDescription) } }
        }
    }
    private func problem(_ text: String) {
        clear()
        status = text
        peer?.send(.problem(text))
    }
    private func tick() {
        let now = millis()
        if online, !loopbackOnly, serviceEpoch != Invitation.discoveryEpoch, let record = invitation ?? saved {
            advertise(record)
        }
        if invitation != nil {
            if now >= expiry {
                stop("Pairing expired")
                return
            }
            seconds = Int((expiry - now + 999) / 1000)
        }
        guard let peer else { return }
        guard unlocked else {
            drop("Mac locked")
            return
        }
        if approval != nil { return }
        if now > last + 8000 || (gate.oldest.map { now > $0 + 8000 } ?? false) {
            drop(TiltError.timeout.rawValue)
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
    func drop(_ reason: String) {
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
        approval = nil
        let interrupted = waitingForSave
        pendingPair = nil
        selections.removeAll()
        latestRefresh = 0
        peer?.close()
        peer = nil
        status = interrupted ? "Pairing interrupted. Remove this Mac on Duo if listed, then create a new invitation." : reason
    }
    private func cancelListener() {
        listener?.cancel()
        listener = nil
        online = false
        updatePower()
        for link in candidates.values { link.close() }
        candidates.removeAll()
    }
    func stop(_ reason: String = "Sharing is off") {
        cancelListener()
        drop(reason)
        invitation = nil
    }
    func forget() {
        stop()
        do {
            try vault.write([])
            if let controlKey { preferences?.removeObject(forKey: controlKey) }
            saved = nil
            control = false
            allowAudio = false
            allowWindows = false
            lastConnected = nil
        } catch { status = error.localizedDescription }
    }
}
