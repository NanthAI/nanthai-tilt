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
    @Published var control = true {
        didSet {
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
    private var waitingForSave = false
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
        targets: @escaping () async throws -> [Target] = Target.list
    ) {
        self.vault = vault
        self.loopbackOnly = loopbackOnly
        self.targets = targets
        do { saved = try self.vault.read().first } catch { status = error.localizedDescription }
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
        status = "Starting…"
        do {
            let server = try NWListener(
                using: Transport.parameters(record.key, localTest: loopbackOnly),
                on: NWEndpoint.Port(rawValue: record.port) ?? .any)
            listener = server
            if !loopbackOnly {
                server.service = NWListener.Service(name: record.id.uuidString, type: Invitation.service)
            }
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
                        self.status = "Ready to connect"
                    }
                    self.online = true
                    self.updatePower()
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
        } catch { stop(error.localizedDescription) }
    }
    // Do not let a socket that has not completed TLS reserve the active controller.
    private var candidates = [ObjectIdentifier: Link]()
    private func offer(_ connection: NWConnection, _ id: UUID) {
        guard candidates.count < 5 else {
            connection.cancel()
            return
        }
        let link = Link(connection, host: true)
        let key = ObjectIdentifier(link)
        candidates[key] = link
        link.ended = { [weak self] _ in self?.candidates.removeValue(forKey: key) }
        link.ready = { [weak self, weak link] in
            guard let self, let link, self.candidates.removeValue(forKey: key) != nil else { return }
            guard self.peer == nil, self.unlocked else {
                link.close()
                return
            }
            self.peer = link
            self.last = millis()
            link.ended = { [weak self] reason in self?.drop(reason) }
            link.receive = { [weak self] packet in
                guard case .message(let msg) = packet else {
                    self?.drop("Invalid message")
                    return
                }
                self?.receive(msg, id)
            }
        }
        link.start()
    }
    func approve() {
        guard var record = invitation, approval != nil, millis() < expiry, unlocked else { return }
        record.key = Invitation.newKey()
        do { try vault.write([record]) } catch {
            stop(error.localizedDescription)
            return
        }
        saved = record
        invitation = nil
        approval = nil
        waitingForSave = true
        last = millis()
        status = "Saving pairing on Duo…"
        // Never admit another connection with the invitation credential.
        cancelListener()
        peer?.send(.paired(record.id, record.key))
    }
    private func receive(_ msg: Message, _ id: UUID) {
        guard unlocked else {
            drop("Locked")
            return
        }
        if !live {
            if waitingForSave {
                if msg == .accepted {
                    start()
                } else {
                    stop("Pairing interrupted. Forget this pairing and try again.")
                }
                return
            }
            guard case .hello(1, let requestID, let device) = msg, id == requestID, approval == nil else {
                drop("Incompatible request")
                return
            }
            if invitation != nil {
                guard device.utf8.count == 6, device.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                    drop("Unrecognised request")
                    return
                }
                approval = device
                status = "Approve only the Duo in front of you"
                if !loopbackOnly { NSApp.activate(ignoringOtherApps: true) }
                return
            }
            guard saved?.id == id else {
                drop("Unknown Mac")
                return
            }
            live = true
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
        case .refresh: catalog()
        case .wakeDisplay:
            guard !loopbackOnly else { return }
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
        case .select(let name, let q, let a, let id): select(name, q, a, id)
        case .viewed(let id, let count):
            let before = gate.seen
            gate.acknowledge(id, count, now: millis())
            if gate.seen > before { capture?.release(Int(gate.seen - before)) }
        case .input(let token, let time, let action, let request):
            if action == .release && token == gate.token {
                input.release()
                return
            }
            guard control, let capture, gate.permits(token, pulse: time, now: millis()), action.valid else {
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
                peer.send(.catalog(targets.map(\.source), self.control && self.access))
            } catch { if let peer, self?.peer === peer { self?.problem(error.localizedDescription) } }
        }
    }
    private func select(_ name: String, _ quality: Quality, _ audio: Bool, _ token: UUID) {
        clear()
        gate.token = token
        sound = audio && allowAudio
        if audio && !sound { peer?.send(.notice("Allow audio in Tilt on the Mac first.")) }
        Task { @MainActor [weak self] in
            do {
                guard let list = self?.targets else { return }
                let targets = try await list()
                guard let self, self.gate.token == token, self.live else { return }
                guard let target = targets.first(where: { $0.source.id == name }) else {
                    throw TiltError.missing
                }
                let stream = try Capture(target: target, quality: quality, sound: self.sound)
                self.capture = stream
                stream.video = { [weak self] bytes in
                    guard let self, self.gate.token == token, self.gate.available else { return }
                    let n = self.gate.queued(at: millis())
                    self.peer?.transmit(.video(token, n, bytes))
                }
                stream.audio = { [weak self] bytes in self?.peer?.transmit(.audio(token, bytes)) }
                stream.failed = { [weak self] in self?.problem($0) }
                self.status = "Sharing " + target.source.title + (self.sound ? " · Audio on" : "")
                self.peer?.send(.streaming(token, target.source, self.sound))
                try await stream.start()
            } catch { if self?.gate.token == token { self?.problem(error.localizedDescription) } }
        }
    }
    private func problem(_ text: String) {
        clear()
        status = text
        peer?.send(.problem(text))
    }
    private func tick() {
        let now = millis()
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
        waitingForSave = false
        peer?.close()
        peer = nil
        status = reason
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
            saved = nil
        } catch { status = error.localizedDescription }
    }
}
