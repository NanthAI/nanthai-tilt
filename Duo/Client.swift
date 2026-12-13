import AVFAudio
import CoreImage
import Network
import SwiftUI

struct AwayCheck {
    var reachable = false
    var paired = false
    var picture = false
    var typed = false
    var confirmed = false
    var summary: String {
        if confirmed { return L10n.text("Input confirmed") }
        if typed { return L10n.text("Confirm typing on the Mac") }
        if picture { return L10n.text("Picture received · test typing") }
        if paired { return L10n.text("Paired · check screen access") }
        if reachable { return L10n.text("Connected · check pairing") }
        return L10n.text("No connection · check Tailscale, lock and sharing")
    }
}

enum DesktopAction: String, CaseIterable {
    case previousSpace = "Previous Space"
    case missionControl = "Mission Control"
    case appWindows = "App Windows"
    case nextSpace = "Next Space"

    var input: Input {
        switch self {
        case .previousSpace: .key("left", [.control])
        case .missionControl: .key("up", [.control])
        case .appWindows: .key("down", [.control])
        case .nextSpace: .key("right", [.control])
        }
    }
}

struct DraftTarget: Identifiable {
    let id: UUID
    let name: String
}

final class Picture: ObservableObject {
    @Published var image: CGImage?
}
final class Client: ObservableObject {
    @Published private(set) var macs = [Invitation]()
    @Published private(set) var current: Invitation?
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published var status = ""
    @Published var notice = ""
    @Published private(set) var approvalCode: String?
    @Published private(set) var confirmedDigits = false
    private(set) var hostApproved = false
    @Published private(set) var savingPair = false
    @Published private(set) var discoveryIssue = false
    @Published private(set) var retryMac: Invitation?
    private var retryAway = false
    private var lastSetup: UUID?
    @Published var showTips = false
    func retry() {
        guard let mac = retryMac else { return }
        connect(mac, away: retryAway)
    }
    func finishTips() {
        showTips = false
        if let current { prefs.set(true, forKey: "tilt." + current.id.uuidString + ".tips") }
    }
    @Published private(set) var sources = [Source]()
    @Published private(set) var source: Source?
    @Published private(set) var interactive = false
    @Published private(set) var listening = false
    @Published private(set) var pictureReady = false
    @Published private(set) var route = ""
    @Published private(set) var near = Set<UUID>()
    @Published var deck: Deck = .pad
    @Published var expanded = false
    @Published var shortcuts = false
    @Published var mods = Set<Modifier>()
    @Published var draft = ""
    @Published var writingFor: DraftTarget?
    @Published private(set) var drag = false
    private var dragActivity: UInt64 = 0
    @Published var quality: Quality = .balanced
    @Published var view = Viewport()
    @Published var controls = false
    @Published private(set) var typingID: UUID?
    enum KeyboardMode { case direct, draft }
    private(set) var keyboardMode: KeyboardMode = .direct
    private var storageReady = true
    private var focusRequest: (id: UUID, expires: UInt64)?
    var automaticKeyboard: Bool {
        get { !prefs.bool(forKey: "disableAutomaticKeyboard") }
        set {
            objectWillChange.send()
            prefs.set(!newValue, forKey: "disableAutomaticKeyboard")
            if !newValue { dismissKeyboard() }
        }
    }
    @Published var gestures = UUID()
    @Published var checks = [UUID: AwayCheck]()
    @Published private(set) var awayTest = false
    @Published var lagging = false
    var activeCheck: AwayCheck? {
        guard awayTest, let current else { return nil }
        return checks[current.id]
    }
    func confirmTyping() {
        guard let id = current?.id, activeCheck?.typed == true, canInput else { return }
        checks[id]?.confirmed = true
    }
    let picture = Picture()
    var screenshot: CGImage? {
        guard connected, pictureReady, !inactive, !lagging else { return nil }
        return picture.image
    }
    var displayArea: CGSize = .zero
    private var vault: Vault
    private let loopbackOnly: Bool
    private let desktopViewer: Bool
    private var browser: NWBrowser?
    private var endpoints = [UUID: NWEndpoint]()
    var findingMac: Bool { busy && link == nil }
    private var link: Link?
    private var attempts = [Link]()
    private var epoch = UUID()
    private var token = UUID()
    private var pairing = false
    private var handshake: UInt64 = 0
    private var pulse: UInt64 = 0
    private var received: UInt64 = 0
    private var timer: Timer?
    private var player = Sound()
    private var decoder = VideoDecoder()
    private let queue = DispatchQueue(label: "tech.nanthai.tilt.decode", qos: .userInteractive)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var decoding = 0
    private var sequence: UInt64 = 0
    private var loading: UInt64 = 0
    private var firstCatalog = false
    private var drafts = [UUID: String]()
    private var prefs: UserDefaults { .standard }
    private var prefix: String { "tilt." + (current?.id.uuidString ?? "") + "." }
    private var frameKey: String { prefix + (source?.id ?? "") + ".view" }
    // A screenshot editor or Control Centre can deactivate the scene without
    // backgrounding it. Keep the transport alive, but disarm all remote input.
    @Published private(set) var inactive = false
    var canInput: Bool { !inactive && connected && pictureReady && interactive && !lagging }

    private struct ReturnSession {
        let mac: UUID
        let away: Bool
        let sourceID: String
        let view: Viewport
        let controls: Bool
        let expires: ContinuousClock.Instant
    }
    private var pendingReturn: ReturnSession?
    private var restoring: ReturnSession?

    func interrupt() {
        guard !inactive else { return }
        inactive = true
        guard connected else { return }
        cancelGesture()
        if listening, let source { choose(source) }
    }

    func background(now: ContinuousClock.Instant = .now) {
        interrupt()
        guard let current else { return }
        var pending = restoring
        if connected, !pairing, let source, macs.contains(where: { $0.id == current.id }) {
            pending = ReturnSession(mac: current.id, away: awayTest, sourceID: source.id,
                                    view: view, controls: controls, expires: now + .seconds(300))
        }
        leave(L10n.text("Session paused. Select a Mac to resume."))
        pendingReturn = pending
    }

    // Called only while the open Duo is active and any local unlock has succeeded.
    func foreground(now: ContinuousClock.Instant = .now) {
        inactive = false
        guard let pending = pendingReturn else { return }
        pendingReturn = nil
        guard now < pending.expires, current == nil,
              let mac = macs.first(where: { $0.id == pending.mac }) else { return }
        connect(mac, away: pending.away, returning: pending)
    }

    func closeCover() {
        pendingReturn = nil
        writingFor = nil
        if current != nil { leave(L10n.text("Open Duo and select a Mac to resume.")) }
    }

    init(vault: Vault = Vault("duo"), loopbackOnly: Bool = false, desktopViewer: Bool = false) {
        self.desktopViewer = desktopViewer
        self.vault = vault
        self.loopbackOnly = loopbackOnly
        do { macs = try vault.read() } catch { storageReady = false; status = error.localizedDescription }
        let heartbeat = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer = heartbeat
        RunLoop.main.add(heartbeat, forMode: .common)
    }
    deinit {
        timer?.invalidate()
        browser?.cancel()
        for candidate in attempts { candidate.close() }
        link?.close()
    }
    private func resolve(_ results: Set<NWBrowser.Result>) {
        let epoch = Invitation.discoveryEpoch
        var names = [String: UUID]()
        for record in macs + (pairing ? [current].compactMap { $0 } : []) {
            for bucket in (epoch - 1)...(epoch + 1) { names[record.serviceName(bucket)] = record.id }
        }
        endpoints.removeAll()
        for result in results {
            if case .service(let name, _, _, _) = result.endpoint, let id = names[name] {
                endpoints[id] = result.endpoint
            }
        }
        near = Set(endpoints.keys)
    }
    func discover() {
        guard browser == nil, !loopbackOnly else { return }
        discoveryIssue = false
        let browser = NWBrowser(for: .bonjour(type: Invitation.service, domain: nil), using: .tcp)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.resolve(results)
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, let browser, self.browser === browser else { return }
            switch state {
            case .failed:
                self.discoveryIssue = true
                self.browser = nil
                self.near = []
                self.endpoints = [:]
            case .waiting: self.discoveryIssue = true
            case .ready: self.discoveryIssue = false
            default: break
            }
        }
        browser.start(queue: .main)
    }
    func forget(_ mac: Invitation) {
        let remaining = macs.filter { $0.id != mac.id }
        do {
            try vault.write(remaining)
            macs = remaining
            if current?.id == mac.id { leave() }
            if retryMac?.id == mac.id { retryMac = nil }
            near.remove(mac.id)
            endpoints.removeValue(forKey: mac.id)
            if pendingReturn?.mac == mac.id { pendingReturn = nil }
            if writingFor?.id == mac.id { writingFor = nil }
            drafts[mac.id] = nil
            checks[mac.id] = nil
            for key in prefs.dictionaryRepresentation().keys
            where key.hasPrefix("tilt." + mac.id.uuidString + ".") { prefs.removeObject(forKey: key) }
            status = L10n.text("Removed here. Use Forget device on the Mac to revoke access.")
        } catch { status = error.localizedDescription }
    }
    func addRoute(_ raw: String, for mac: Invitation) {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Invitation.validAddress(address), let i = macs.firstIndex(where: { $0.id == mac.id }) else {
            status = L10n.text("Enter a Tailscale IP address or DNS name.")
            return
        }
        var records = macs
        records[i].addresses = Array(([address] + records[i].addresses.filter { $0 != address }).prefix(12))
        do {
            try vault.write(records)
            macs = records
            if retryMac?.id == mac.id { retryMac = records[i] }
            status = L10n.format("Saved address for %@", mac.name)
        } catch { status = error.localizedDescription }
    }
    func pair(_ code: String) {
        do {
            let invitation = try Invitation.parse(code)
            discover()
            connect(invitation, pair: true)
        } catch { status = error.localizedDescription }
    }
    func connect(_ mac: Invitation, pair: Bool = false, away: Bool = false) {
        connect(mac, pair: pair, away: away, returning: nil)
    }
    private func connect(_ mac: Invitation, pair: Bool = false, away: Bool, returning: ReturnSession?) {
        guard storageReady else { status = TiltError.storage.localizedDescription; return }
        if pair && macs.contains(where: { $0.id == mac.id }) {
            status = L10n.text("Already paired. Forget this Mac before pairing it again.")
            return
        }
        if returning == nil || writingFor?.id != mac.id { writingFor = nil }
        leave()
        restoring = returning
        current = mac
        if !pair { discover() }
        retryMac = nil
        pairing = pair
        busy = true
        handshake = millis()
        awayTest = away
        if away && returning == nil { checks[mac.id] = AwayCheck() }
        draft = drafts[mac.id] ?? ""
        deck = Deck(rawValue: prefs.string(forKey: prefix + "deck") ?? "") ?? .pad
        controls = returning?.controls ?? (deck == .write && !draft.isEmpty)
        quality = Quality(rawValue: prefs.string(forKey: prefix + "quality") ?? "") ?? .balanced
        status = L10n.format("Finding %@…", mac.name)
        var paths = [(NWEndpoint, String)]()
        if let browser { resolve(browser.browseResults) }
        if let endpoint = endpoints[mac.id], !away { paths.append((endpoint, L10n.text("Nearby"))) }
        for host in mac.addresses {
            let tail = Invitation.tailAddress(host) || host.lowercased().hasSuffix(".ts.net")
            if !away || tail {
                paths.append(
                    (
                        .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: mac.port)!),
                        tail ? "Tailnet" : L10n.text("Direct")
                    ))
            }
        }
        guard !paths.isEmpty else {
            leave(
                away
                    ? L10n.text("Add this Mac’s Tailscale IPv4 address first.")
                    : L10n.text("No address. Check the Mac and pair again."))
            return
        }
        let cycle = epoch
        for (index, path) in paths.enumerated() {
            let candidate = Link(
                NWConnection(to: path.0, using: Transport.parameters(mac.key, localTest: loopbackOnly)),
                host: false)
            attempts.append(candidate)
            candidate.ready = { [weak self, weak candidate] in
                guard let self, let candidate, self.epoch == cycle, self.link == nil else {
                    candidate?.close()
                    return
                }
                self.link = candidate
                for other in self.attempts where other !== candidate { other.close() }
                self.attempts = []
                self.route = path.1
                if away { self.checks[mac.id]?.reachable = true }
                guard let check = candidate.channel?.code(mac.id) else { self.leave(TiltError.malformed.localizedDescription); return }
                if pair { self.approvalCode = check }
                self.status =
                    pair ? L10n.format("Match %@ and approve on %@", check, mac.name) : L10n.format("Opening %@…", mac.name)
                candidate.send(.hello(2, mac.id))
            }
            candidate.receive = { [weak self, weak candidate] packet in
                guard let self, let candidate, self.link === candidate else { return }
                self.receive(packet)
            }
            candidate.ended = { [weak self, weak candidate] reason in
                guard let self, let candidate, self.epoch == cycle else { return }
                self.attempts.removeAll { $0 === candidate }
                if self.link === candidate || (self.link == nil && self.attempts.isEmpty) {
                    if self.savingPair {
                        self.leave(L10n.text("Pairing interrupted. Check the Mac and retry. If it’s unpaired, forget this Mac here and scan again."))
                        return
                    }
                    self.leave(
                        pair
                            ? L10n.text("Pairing ended. Check the Mac and try a fresh code.")
                            : L10n.format("%@ Check sharing, Mac lock and Tailscale.", reason))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.28) { [weak candidate] in
                if let candidate, !candidate.closed { candidate.start() }
            }
        }
    }
    func confirmDigits(_ digits: String) {
        guard pairing, !savingPair, approvalCode == digits, !confirmedDigits else { return }
        confirmedDigits = true
        finishComparison()
    }

    private func finishComparison() {
        guard pairing, confirmedDigits, hostApproved, !savingPair, var mac = current,
              let channel = link?.channel, approvalCode == channel.code(mac.id),
              !macs.contains(where: { $0.id == mac.id }) else { return }
        mac.key = channel.pairingKey(mac.id)
        let records = macs + [mac]
        do {
            try vault.write(records)
            macs = records
        } catch {
            leave(error.localizedDescription)
            return
        }
        approvalCode = nil
        savingPair = true
        handshake = millis()
        status = L10n.text("Waiting for the Mac to save the pairing…")
        link?.send(.accepted)
    }

    private func receive(_ packet: Packet) {
        switch packet {
        case .message(let msg):
            switch msg {
            case .paired(let id):
                guard pairing, !savingPair, !hostApproved, let mac = current, mac.id == id, let channel = link?.channel,
                      approvalCode == channel.code(id), !macs.contains(where: { $0.id == id }) else {
                    leave(TiltError.malformed.localizedDescription)
                    return
                }
                hostApproved = true
                finishComparison()
            case .accepted where pairing && savingPair:
                guard let mac = macs.first(where: { $0.id == current?.id }) else {
                    leave(TiltError.storage.localizedDescription)
                    return
                }
                lastSetup = mac.id
                link?.ended = nil
                let cycle = epoch
                status = L10n.text("Paired. Starting a private session…")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    if self?.epoch == cycle { self?.connect(mac) }
                }
            case .accepted where !pairing:
                connected = true
                busy = false
                status = L10n.text("Reading displays…")
                received = millis()
                if awayTest, let id = current?.id { checks[id]?.paired = true }
            case .pulse(let time) where connected:
                received = millis()
                pulse = time
                if lagging { lagging = false }
                link?.send(.reply(time))
            case .catalog(let items, let canControl) where connected:
                sources = items
                if interactive != canControl {
                    cancelGesture()
                    interactive = canControl
                }
                if !firstCatalog {
                    firstCatalog = true
                    if let session = restoring {
                        restoring = nil
                        // A missing window must never silently expand to a full display.
                        guard let found = items.first(where: { $0.id == session.sourceID }) else {
                            status = L10n.text("Your previous display or window is unavailable. Choose another source.")
                            return
                        }
                        choose(found)
                        view = session.view
                        return
                    }
                    let saved = prefs.string(forKey: prefix + "monitor")
                    if let found = items.first(where: { !$0.window && (saved == nil || $0.id == saved) }) {
                        choose(found)
                    } else {
                        status = L10n.text("Choose a display to continue.")
                    }
                }
            case .streaming(let id, let item, let sound) where connected:
                guard token == id else { return }
                source = item
                if sound {
                    guard !inactive else { choose(item); return }
                    do {
                        try player.start()
                        listening = true
                    } catch {
                        choose(item)
                        notice = L10n.text("Playback could not start.")
                    }
                }
            case .textFocus(let stream, let request, let editable) where connected:
                guard stream == token, let pending = focusRequest, pending.id == request else { return }
                focusRequest = nil
                guard pending.expires >= millis(), canInput, !controls, automaticKeyboard else { return }
                if editable { showKeyboard(.direct) } else { dismissKeyboard() }
            case .notice(let value): notice = L10n.text(value)
            case .problem(let reason) where !connected:
                // A second trusted controller may already be using this Mac.
                leave(L10n.text(reason))
            case .problem(let reason):
                saveFrame()
                resetStream()
                status = L10n.text(reason)
                firstCatalog = true
            default: leave(TiltError.malformed.localizedDescription)
            }
        case .audio(let id, let data):
            if token == id && listening { player.enqueue(data) }
        case .video(let id, let n, let data):
            guard connected, id == token, source != nil else { return }
            guard n == sequence + 1, decoding < Int(StreamGate.limit) else {
                leave(TiltError.video.localizedDescription)
                return
            }
            sequence = n
            decoding += 1
            queue.async { [weak self, decoder, context] in
                let result: CGImage? = autoreleasepool {
                    guard let buffer = try? decoder.decode(data) else { return nil }
                    let image = CIImage(cvPixelBuffer: buffer)
                    return context.createCGImage(image, from: image.extent)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.token == id else { return }
                    guard let result else {
                        self.leave(TiltError.video.localizedDescription)
                        return
                    }
                    self.decoding -= 1
                    self.picture.image = result
                    if !self.pictureReady {
                        self.pictureReady = true
                        if let id = self.current?.id,
                            self.lastSetup == id || !self.prefs.bool(forKey: self.prefix + "tips")
                        {
                            self.showTips = !self.awayTest
                            self.lastSetup = nil
                        }
                        self.status = ""
                        self.loading = 0
                        if self.awayTest, let mac = self.current { self.checks[mac.id]?.picture = true }
                    }
                    self.link?.send(.viewed(id, n))
                }
            }
        }
    }
    private func saveFrame() {
        if let source, !source.window { prefs.set(try? JSONEncoder().encode(view), forKey: frameKey) }
    }
    func choose(_ item: Source, sound: Bool = false) {
        guard connected else { return }
        saveFrame()
        let previous = source?.id == item.id ? view : nil
        resetStream()
        source = item
        view =
            previous ?? prefs.data(forKey: frameKey).flatMap {
                try? JSONDecoder().decode(Viewport.self, from: $0)
            } ?? Viewport()
        if !item.window { prefs.set(item.id, forKey: prefix + "monitor") }
        prefs.set(quality.rawValue, forKey: prefix + "quality")
        status = L10n.format("Opening %@…", item.displayName)
        loading = millis()
        link?.send(.select(item.id, quality, sound, token))
    }
    func wakeDisplay() { link?.send(.wakeDisplay) }
    func refresh() { link?.send(.refresh) }
    func useDraftKeyboard() {
        guard canInput, writingFor == nil else { return }
        cancelGesture()
        controls = false
        showKeyboard(.draft)
    }

    func useDirectKeyboard() {
        guard canInput, writingFor == nil else { return }
        cancelGesture()
        controls = false
        showKeyboard(.direct)
    }

    // An audio interruption during dictation used to reset the stream and
    // destroy its first responder. Switch to silent video before opening it.
    private func prepareForComposition() {
        if listening, let source {
            choose(source)
            notice = L10n.text("Mac audio muted for dictation.")
        }
    }

    // Keep the local editor alive across Scribe's microphone handoff.
    func beginDraft() {
        guard let current, canInput else { return }
        prepareForComposition()
        change(.write)
        controls = true
        writingFor = DraftTarget(id: current.id, name: current.name)
    }
    func draftText(for id: UUID) -> String {
        guard writingFor?.id == id else { return "" }
        return current?.id == id ? draft : drafts[id] ?? ""
    }
    func editDraft(_ value: String, for id: UUID) {
        guard writingFor?.id == id else { return }
        if current?.id == id { draft = value }
        else if current == nil {
            objectWillChange.send()
            drafts[id] = value
        }
    }
    private func showKeyboard(_ mode: KeyboardMode) {
        guard canInput, !controls else { return }
        if mode == .draft { prepareForComposition() }
        focusRequest = nil
        keyboardMode = mode
        typingID = UUID()
    }
    func dismissKeyboard() {
        focusRequest = nil
        if typingID != nil { typingID = nil }
    }
    func editInline(_ text: String, session: UUID) {
        guard typingID == session, keyboardMode == .draft, !controls else { return }
        draft = text
    }
    func insertInline(session: UUID) {
        guard typingID == session, keyboardMode == .draft, !controls, Input.insert(draft).valid else { return }
        if queueInput(.insert(draft), checkField: false) {
            draft = ""
            notice = L10n.text("Insert requested. Check the Mac before pressing Return.")
        }
    }
    func type(_ input: Input, session: UUID) {
        guard typingID == session, keyboardMode == .direct, !controls else { return }
        // Direct input is never draft content, even when the link stalls.
        guard queueInput(input, checkField: false) else {
            dismissKeyboard()
            notice = input.valid
                ? L10n.text("Input wasn’t sent. Check the Mac before typing again.")
                : L10n.text("Text wasn’t sent. Direct typing accepts one short line at a time.")
            return
        }
    }
    private var inputReady: Bool {
        canInput && pulse > 0 && millis() < received + 1600 && link?.closed == false
    }
    func send(_ input: Input, checkField: Bool = false) {
        _ = queueInput(input, checkField: checkField)
    }
    // Local acceptance only. The remote application can still refuse the edit.
    private func queueInput(_ input: Input, checkField: Bool) -> Bool {
        guard inputReady, input.valid, let link else {
            if case .insert = input { notice = L10n.text("Input paused. Confirm the active Mac and try again.") }
            return false
        }
        if awayTest, let mac = current, activeCheck?.typed == false {
            switch input {
            case .key, .insert: checks[mac.id]?.typed = true
            default: break
            }
        }
        switch input {
        case .move:
            if drag { dragActivity = millis() }
        case .drag(true):
            dragActivity = millis()
            drag = true
            dismissKeyboard()
        default:
            if drag { drag = false }
        }
        // A modifier armed for a key must not survive an unrelated gesture.
        if !mods.isEmpty {
            switch input {
            case .point, .click, .scroll, .drag, .key, .release: mods = []
            default: break
            }
        }
        var request: UUID?
        switch input {
        case .point(_, _, true), .click(true): dismissKeyboard()
        case .point(_, _, false), .click(false):
            dismissKeyboard()
            if checkField && !controls && automaticKeyboard {
                let id = UUID()
                focusRequest = (id, millis() + 1400)
                request = id
            }
        default: break
        }
        link.send(.input(token, pulse, input, directFocus: request, viewer: desktopViewer ? true : nil))
        return true
    }
    func perform(_ action: DesktopAction) {
        guard inputReady else { return }
        // Finish a drag or scroll first, including on older hosts. Each button
        // sends one complete shortcut independent of the keyboard's modifiers.
        cancelGesture()
        send(action.input)
    }
    func press(_ name: String) {
        send(.key(name, mods))
        mods = []
    }
    func insert() {
        guard canInput, Input.insert(draft).valid else { return }
        notice = L10n.text("Insert requested. Check the Mac before pressing Return.")
        send(.insert(draft))
    }
    func expireDrag(at now: UInt64) {
        if drag && now >= dragActivity + 2800 { cancelGesture() }
    }
    func cancelGesture() {
        dismissKeyboard()
        if connected { link?.send(.input(token, pulse, .release)) }
        drag = false
        mods = []
        gestures = UUID()
    }
    func change(_ to: Deck) {
        cancelGesture()
        deck = to
        expanded = false
        shortcuts = false
    }
    private func resetStream() {
        cancelGesture()
        token = UUID()
        picture.image = nil
        pictureReady = false
        source = nil
        decoder = VideoDecoder()
        sequence = 0
        decoding = 0
        loading = 0
        player.stop()
        listening = false
    }
    func leave(_ message: String = "") {
        pendingReturn = nil
        restoring = nil
        if !message.isEmpty, let current, !pairing {
            retryMac = current
            retryAway = awayTest
        }
        if message.isEmpty { retryMac = nil }
        approvalCode = nil
        confirmedDigits = false
        hostApproved = false
        savingPair = false
        showTips = false
        if let mac = current, !pairing {
            drafts[mac.id] = draft
            prefs.set(deck.rawValue, forKey: prefix + "deck")
            saveFrame()
        }
        epoch = UUID()
        resetStream()
        for candidate in attempts { candidate.close() }
        attempts = []
        if connected { link?.stopGracefully() } else { link?.close() }
        link = nil
        pulse = 0
        received = 0
        firstCatalog = false
        sources = []
        interactive = false
        draft = ""
        connected = false
        busy = false
        pairing = false
        current = nil
        notice = ""
        status = message
        controls = false
        expanded = false
        shortcuts = false
        awayTest = false
        lagging = false
    }
    private func tick() {
        let now = millis()
        if connected {
            expireDrag(at: now)
            if now > received + 1600 && !lagging {
                lagging = true
                cancelGesture()
            }
            if now > received + 8000 || (loading > 0 && now > loading + 15000) {
                leave(TiltError.timeout.localizedDescription)
            }
        } else if savingPair && now > handshake + 10000 {
            leave(L10n.text("Pairing interrupted. Check both devices and remove an incomplete pairing before trying again."))
        } else if busy && now > handshake + (pairing ? 125000 : 12000) {
            leave(TiltError.timeout.localizedDescription)
        }
    }
}
