import AppKit
import CoreImage
import Foundation
import Network
import VideoToolbox

// Client.swift is shared by the macOS smoke test and the device target.
// Exercise the audio route and teardown, without starting a speaker.
final class Sound {
    static var received = 0
    func start() throws {}
    func enqueue(_ data: Data) { Self.received += data.count }
    func stop() {}
}

private var passed = 0
func expect(_ test: Bool, _ message: String) {
    guard test else {
        print("FAIL ·", message)
        exit(1)
    }
    passed += 1
}
func waitFor(_ description: String, seconds: Double = 5, until: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: seconds)
    while !until() && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015)) }
    expect(until(), description)
}
func units() throws {
    try viewerChecks()
    paletteChecks()
    for (name, form) in [("Dino’s Mac mini", CanopyForm.mini), ("Office", .tilt), ("Mac Studio", .studio),
                         ("MacBook Air", .air), ("MacBook Pro", .pro), ("MacBook Neo", .neo),
                         ("iMac", .iMac), ("Mac Pro", .tower)] {
        expect(CanopyForm.named(name) == form, "Canopy form for " + name)
    }
    let mark = CanopyForm.tilt
    expect(mark.peekLift(after: 0) == 0 && mark.peekLift(after: 2.65) == 0, "Peek loops at rest")
    expect(abs(mark.peekLift(after: 2.65 * 0.2675) - 10) < 0.001, "Peek raises the fold")
    expect(abs(mark.peekLift(after: 2.65 * 0.63) - 5.5) < 0.001, "Peek makes a smaller second lift")
    expect(mark.peekLift(after: 2.4) == 0, "Peek pauses between cycles")
    expect(CanopyForm.tower.peekLift(after: 2.65 * 0.2675) <= 7.5, "Mac Pro handles stay in frame")
    keyboardChecks()
    gestureChecks()
    focusChecks()
    var practice = PracticeState()
    let start = practice.position
    practice.slide(CGSize(width: 100, height: 50), from: start, within: .zero)
    expect(!practice.moved && practice.position == start, "ignore transient empty practice area")
    practice.slide(CGSize(width: 5000, height: -500), from: start, within: CGSize(width: 370, height: 108))
    expect(
        practice.moved && !practice.clicked && practice.position == CGPoint(x: 0.91, y: 0.18),
        "practice stays in bounds")
    practice.click()
    expect(practice.clicked, "local click")
    let invite = Invitation(
        id: UUID(), name: "Studio", addresses: ["studio.local", "100.90.3.7"], port: 55555,
        key: Invitation.newKey())
    expect(try Invitation.parse(invite.text) == invite, "QR payload")
    expect(invite.text == invite.text, "stable QR")
    let code = PairCode.qr(invite.text)!
    let ci = CIImage(cgImage: code)
    let background = CIImage(color: .white).cropped(to: ci.extent.insetBy(dx: -32, dy: -32))
    let detector = CIDetector(
        ofType: CIDetectorTypeQRCode, context: CIContext(),
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    let feature = detector?.features(in: ci.composited(over: background)).first as? CIQRCodeFeature
    expect(feature?.messageString == invite.text, "QR scan roundtrip")
    expect(!Invitation.tailAddress("100.81.2.3.other"), "tail hostname")
    let pcm = Capture.quantize([-2, -1, 0, 1, 2, .nan])
    let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    expect(samples == [-32767, -32767, 0, 32767, 32767, 0], "PCM clamping")
    expect(!Input.insert("line\u{85}break").valid, "next line character")
    expect(MacKeys.flags([.command, .shift]) == [.maskCommand, .maskShift], "chord")
    expect(MacKeys.codes["return"] == 36 && MacKeys.codes["delete"] == 51, "physical keys")
    var bad = invite
    bad.key = Data([0])
    expect((try? Invitation.parse(bad.text)) == nil, "short key")
    bad = invite
    bad.addresses = ["https://test/"]
    expect((try? Invitation.parse(bad.text)) == nil, "URL as host")
    expect(Invitation.tailAddress("100.64.0.1") && !Invitation.tailAddress("100.128.0.1"), "tail range")
    var vault = Vault("tests", memoryOnly: true)
    try vault.write([invite])
    expect(try vault.read() == [invite], "vault")
    try vault.write([])
    expect(try vault.read().isEmpty, "revoke")
    for s in ["ok\rgo", "submit\n", "tab\t", "\u{2028}", "\u{0}", "", String(repeating: "a", count: 8193)] {
        expect(!Input.insert(s).valid, "unsafe insert")
    }
    expect(Input.insert("👋🏼 café").valid, "Unicode draft")
    expect(Input.singleLine("Say\nHi") == "Say Hi", "review line breaks")
    expect(!Input.point(1.01, 0, false).valid && !Input.move(.nan, 1).valid, "pointer validation")
    let msg = Message.input(invite.id, 32, .key("z", [.command, .shift]))
    enum PreviousMessage: Codable, Equatable {
        case input(UUID, UInt64, Input)
    }
    let oldClick = PreviousMessage.input(invite.id, 31, .point(0.5, 0.3, false))
    let newClick = Message.input(invite.id, 31, .point(0.5, 0.3, false), directFocus: UUID())
    let oldWire = try JSONEncoder().encode(oldClick)
    let newWire = try JSONEncoder().encode(newClick)
    expect(try JSONDecoder().decode(PreviousMessage.self, from: newWire) == oldClick,
           "older Mac still receives a desktop click")
    expect(try JSONDecoder().decode(Message.self, from: oldWire) == .input(invite.id, 31, .point(0.5, 0.3, false)),
           "older Duo never receives unexpected focus messages")
    enum DraftPeer: Codable, Equatable {
        case input(UUID, UInt64, Input, focus: UUID? = nil)
    }
    let draftWire = try JSONEncoder().encode(DraftPeer.input(invite.id, 31, .click(false), focus: UUID()))
    expect(try JSONDecoder().decode(Message.self, from: draftWire) == .input(invite.id, 31, .click(false)),
           "older Duo's draft request can never trigger automatic composition")
    expect(try JSONDecoder().decode(DraftPeer.self, from: newWire) == .input(invite.id, 31, .point(0.5, 0.3, false)),
           "older Mac ignores direct keyboard requests but still receives the click")
    let encoded = try Packet.message(msg).frame()
    expect(Int(try encoded.readBE(0, UInt32.self)) == encoded.count - 4, "framing")
    if case .message(let decoded) = try Packet.decode(Data(encoded.dropFirst(4))) {
        expect(decoded == msg, "message roundtrip")
    } else {
        expect(false, "type")
    }
    for malformed in [Data(), Data([4]), Data([2, 1]), Data([3, 2]), Data([1, 0])] {
        expect((try? Packet.decode(malformed)) == nil, "malformed packet")
    }
    expect((try? VideoWire.unpack(Data([0, 2, 3]))) == nil, "truncated H.264")
    var gate = StreamGate()
    let id = gate.token
    for _ in 0..<StreamGate.limit { _ = gate.queued(at: 500) }
    expect(!gate.available, "credit limit")
    expect(!gate.permits(id, pulse: 500, now: 501), "unseen first frame")
    gate.acknowledge(UUID(), 2, now: 600)
    gate.acknowledge(id, 5, now: 600)
    expect(gate.seen == 0, "invalid ack")
    gate.acknowledge(id, 2, now: 700)
    expect(gate.available && gate.permits(id, pulse: 600, now: 800), "fresh control")
    expect(!gate.permits(id, pulse: 600, now: 2400), "expired control")
    expect(!gate.permits(UUID(), pulse: 600, now: 800), "old target")
    expect(!gate.permits(id, pulse: 2900, now: 3000), "stalled video")
    let inner = CGSize(width: 650, height: 880)
    let outer = CGSize(width: 466, height: 678)
    let horizontal = CGRect(x: 0, y: 420, width: 650, height: 40)
    expect(
        Pose.resolve(size: inner, screen: inner, division: nil, closed: true) == .cover,
        "hinge closes before screen resize")
    expect(
        Pose.resolve(size: outer, screen: outer, division: nil, closed: false) == .laptop,
        "open hinge during resize")
    expect(Pose.resolve(size: inner, screen: inner, division: nil) == .laptop, "portrait")
    expect(Pose.resolve(size: outer, screen: inner, division: nil) != .cover, "small window")
    expect(Pose.resolve(size: outer, screen: outer, division: nil) == .cover, "cover")
    expect(Pose.resolve(size: inner, screen: inner, division: horizontal) == .laptop, "laptop")
    expect(Pose.panels(inner, horizontal) == (420, 420), "clear fold")
    expect(
        Pose.resolve(size: CGSize(width: 880, height: 650), screen: inner, division: nil) == .desktop, "desktop"
    )
    let desktop = CGSize(width: 1920, height: 1080)
    var v = Viewport()
    expect(v.hit(CGPoint(x: 0, y: 0), in: inner, content: desktop) == nil, "letterbox")
    expect(
        v.hit(CGPoint(x: 325, y: 440), in: inner, content: desktop) == .point(0.5, 0.5, false), "centred tap")
    v.scale(9)
    v.pan(CGSize(width: 5000, height: -5000), in: inner, content: desktop)
    expect(v.zoom == 5 && v.x == 1 && v.y == -1, "pan clamp")
    v.scale(0.001)
    expect(v == Viewport(), "fit")
    for q in Quality.allCases {
        let (w, h) = q.size(Source(id: "d", title: "sample", width: 1440, height: 2560))
        expect(h == q.pixels && w % 2 == 0, "portrait encoding")
    }
    print("PASS · protocol, text, frame gate and geometry")
}

func video() throws -> Data {
    let encoder = try Encoder(width: 960, height: 540, quality: .travel)
    var pixel: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: String]]
    let status = CVPixelBufferCreate(nil, 960, 540, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixel)
    expect(status == noErr, "pixel")
    let image = pixel!
    CVPixelBufferLockBaseAddress(image, [])
    let p = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt32.self)
    let stride = CVPixelBufferGetBytesPerRow(image) / 4
    for y in 0..<540 { for x in 0..<960 { p[stride * y + x] = x < 480 ? 0xffff_3030 : 0xff30_60ff } }
    CVPixelBufferUnlockBaseAddress(image, [])
    let ready = DispatchSemaphore(value: 0)
    var bytes: Data?
    encoder.encode(image, at: .zero) { packet in
        bytes = packet
        ready.signal()
    }
    expect(ready.wait(timeout: .now() + 3) == .success && bytes != nil, "first frame without flushing")
    let decoded = try VideoDecoder().decode(bytes!)
    expect(CVPixelBufferGetWidth(decoded) == 960 && CVPixelBufferGetHeight(decoded) == 540, "video dimensions")
    CVPixelBufferLockBaseAddress(decoded, .readOnly)
    let colors = CVPixelBufferGetBaseAddress(decoded)!.assumingMemoryBound(to: UInt8.self)
    expect(colors[42] > colors[40] && colors[3000] > colors[3002], "decoded colours")
    CVPixelBufferUnlockBaseAddress(decoded, .readOnly)
    print("PASS · synthetic BGRA → H.264 → AVCC → BGRA")
    return bytes!
}

func network(_ frame: Data) throws {
    let id = UUID()
    let key = Invitation.newKey()
    let server = try NWListener(using: Transport.parameters(key, localTest: true), on: .any)
    var clients = [Link]()
    var heartbeat: Timer?
    defer { heartbeat?.invalidate() }
    var inputs = [Input]()
    var queries = [(UUID, UUID)]()
    var acknowledgements = 0
    var sent: UUID?
    let item = Source(id: "d:test", title: "Synthetic", width: 960, height: 540)
    let window = Source(id: "w:1:2", title: "Window", width: 960, height: 540)
    var available = [item]
    server.newConnectionHandler = { conn in
        let host = Link(conn, host: true)
        clients.append(host)
        host.receive = { [weak host] packet in
            guard case .message(let msg) = packet else { return }
            switch msg {
            case .hello(2, id):
                host?.send(.accepted)
                host?.send(.pulse(millis()))
                // Like the real host, keep the input gate fresh while switches are exercised.
                // A single pulse at hello makes this test depend on finishing within 1.6 s.
                heartbeat?.invalidate()
                heartbeat = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak host] timer in
                    guard let host, !host.closed else { timer.invalidate(); return }
                    host.send(.pulse(millis()))
                }
                host?.send(.catalog(available, true))
            case .refresh:
                host?.send(.catalog(available, true))
            case .select(let requested, _, let audio, let token):
                guard let selected = available.first(where: { $0.id == requested }) else { return }
                if let old = sent { host?.transmit(.video(old, 2, Data(repeating: 1, count: 512 * 1024))) }
                sent = token
                host?.send(.streaming(token, selected, audio))
                host?.transmit(.video(token, 1, frame))
                if audio { host?.transmit(.audio(token, Data(count: 256))) }
            case .viewed: acknowledgements += 1
            case .input(let stream, _, let event, let query, _):
                inputs.append(event)
                if let query { queries.append((stream, query)) }
            default: break
            }
        }
        host.start()
    }
    server.start(queue: .main)
    waitFor("local listener") { (server.port?.rawValue ?? 0) > 1023 }
    defer {
        clients.forEach { $0.close() }
        server.cancel()
    }
    let record = Invitation(
        id: id, name: "Sim", addresses: ["127.0.0.1"], port: server.port!.rawValue, key: key)
    var vault = Vault("test", memoryOnly: true)
    try vault.write([record])
    let client = Client(vault: vault, loopbackOnly: true)
    client.pair("not a code")
    expect(!client.busy && client.current == nil && !client.status.isEmpty, "invalid invitation recovery")
    var bad = record
    bad.key = Invitation.newKey()
    client.connect(bad)
    waitFor("wrong PSK rejected", seconds: 9) { !client.busy }
    expect(!client.connected && sent == nil, "no access with incorrect PSK")
    client.connect(record)
    waitFor("render decoded frame") { client.picture.image != nil && acknowledgements == 1 }
    expect(client.canInput, "input enabled")
    let initialStream = sent
    expect(client.sources == [item], "only the original display at connection")
    available.append(window)
    client.refresh()
    waitFor("window opened after connection appears on refresh") { client.sources == [item, window] }
    expect(client.source == item && sent == initialStream && client.canInput,
           "refresh leaves mirroring and input intact")
    client.mods = [.control]
    client.send(.click(false))
    expect(client.mods.isEmpty, "pointer tap clears armed modifiers")
    client.send(.drag(true))
    expect(client.drag, "accepted drag arms the client")
    client.mods = [.command, .shift]
    client.perform(.missionControl)
    client.send(.click(false))
    waitFor("one desktop action between a drag and a normal tap") {
        inputs.suffix(4).elementsEqual([.drag(true), .release, .key("up", [.control]), .click(false)])
    }
    expect(!client.drag && client.mods.isEmpty && client.canInput, "desktop button disarms drag and modifiers")
    client.send(.drag(true))
    client.expireDrag(at: millis() + 3100)
    expect(!client.drag, "a missing lift cannot leave the Duo in drag mode")
    client.send(.drag(true))
    client.mods = [.shift]
    let oldGesture = client.gestures
    clients.last?.send(.catalog(available, false))
    waitFor("window becomes view-only") { !client.interactive }
    expect(!client.drag && client.mods.isEmpty && client.gestures != oldGesture,
           "permission change disarms pending touches, drag and modifiers")
    client.send(.drag(true))
    expect(!client.drag, "rejected drag does not arm the client")
    client.perform(.appWindows)
    clients.last?.send(.catalog(available, true))
    waitFor("control restored") { client.canInput }
    expect(!inputs.contains(DesktopAction.appWindows.input), "desktop actions disabled in view-only mode")
    expect(client.showTips, "first picture has a guide")
    client.finishTips()
    expect(!client.showTips, "dismiss first session guide")
    client.change(.type)
    client.expanded = true
    client.mods = [.shift]
    client.cancelGesture()
    expect(
        client.mods.isEmpty && client.expanded && client.deck == .type, "retain panel, disarm keys during fold")
    let tap = Input.point(0.3, 0.7, false)
    client.send(tap)
    client.controls = true
    client.send(tap, checkField: true)
    client.controls = false
    client.send(.point(0.3, 0.7, true), checkField: true)
    waitFor("three ordinary clicks") { inputs.contains(.point(0.3, 0.7, true)) }
    expect(queries.isEmpty, "laptop, manual controls and right clicks do not ask about focus")
    client.send(tap, checkField: true)
    client.send(tap, checkField: true)
    waitFor("two full screen queries") { queries.count == 2 }
    func reply(_ index: Int, _ value: Bool, wrongStream: Bool = false) {
        let (stream, query) = queries[index]
        clients.last?.send(.textFocus(wrongStream ? UUID() : stream, query, value))
    }
    reply(1, true, wrongStream: true)
    reply(0, true)
    reply(1, false)
    clients.last?.send(.notice("Focus checked"))
    waitFor("focus results arrived") { client.notice == "Focus checked" }
    expect(client.typingID == nil, "stale focus and non-field clicks keep keyboard closed")
    client.send(tap, checkField: true)
    waitFor("editable click") { queries.count == 3 }
    reply(2, true)
    waitFor("keyboard opens") { client.typingID != nil }
    expect(client.keyboardMode == .direct, "editable clicks never open a visible draft")
    let direct = client.typingID!
    client.editInline("ignored", session: direct)
    expect(client.draft.isEmpty, "direct typing cannot edit the local draft")
    client.useDraftKeyboard()
    expect(client.keyboardMode == .draft && client.typingID != direct, "explicit draft opens a separate editor")
    let editing = client.typingID!
    client.editInline("Dicta", session: editing)
    client.editInline("Dictated téxt", session: editing)
    client.type(.insert("partial"), session: editing)
    client.editInline("Dictated text", session: editing)
    expect(client.draft == "Dictated text", "dictation revisions replace the local text")
    client.insertInline(session: editing)
    client.insertInline(session: editing)
    waitFor("reviewed keyboard input") { inputs.contains(.insert("Dictated text")) }
    expect(client.draft.isEmpty && inputs.filter { $0 == .insert("Dictated text") }.count == 1,
           "one insert, no replay")
    expect(!inputs.contains(.insert("Dicta")) && !inputs.contains(.insert("partial"))
        && !inputs.contains(.insert("Dictated téxt")), "interim dictation stays local")
    client.editInline("one\ntwo", session: editing)
    client.insertInline(session: editing)
    expect(client.draft == "one\ntwo", "line breaks stay editable without submitting")
    client.editInline("", session: editing)
    client.send(tap, checkField: true)
    waitFor("tap outside editor") { queries.count == 4 }
    reply(3, false)
    waitFor("keyboard hides") { client.typingID == nil }
    client.useDirectKeyboard()
    client.editInline("stale", session: editing)
    expect(client.draft.isEmpty, "old draft callback ignored")
    client.type(.insert("é"), session: client.typingID!)
    waitFor("private direct input") { inputs.contains(.insert("é")) }
    client.type(.insert("stale"), session: editing)
    expect(client.typingID != nil && client.typingID != editing, "manual keyboard gets a fresh session")
    expect(client.keyboardMode == .direct, "manual input defaults to secure entry")
    let originalDeck = client.deck
    client.draft = "existing "
    let failed = ["x", "paste during stall", "first\nsecond\t", String(repeating: "🤝", count: 2100)]
    for text in failed {
        client.useDirectKeyboard()
        let session = client.typingID!
        client.lagging = Input.insert(text).valid
        client.type(.insert(text), session: session)
        client.lagging = false
        expect(client.draft == "existing " && client.deck == originalDeck && !client.controls,
               "failed direct typing leaves the draft and controls unchanged")
        expect(client.typingID == nil && !client.notice.isEmpty && !client.notice.contains(text),
               "failed direct input closes the receiver with a generic warning")
        client.type(.insert("stale"), session: session)
    }
    client.send(tap, checkField: true)
    waitFor("query before fold") { queries.count == 5 }
    client.cancelGesture()
    reply(4, true)
    clients.last?.send(.notice("Fold checked"))
    waitFor("reply after fold") { client.notice == "Fold checked" }
    expect(client.typingID == nil && !inputs.contains(.insert("stale")), "no reopen or stale typing")
    expect(!failed.contains { inputs.contains(.insert($0)) }, "no retry of rejected direct text")
    client.draft = "Draft 1"
    client.insert()
    waitFor("deliver text") { inputs.contains(.insert("Draft 1")) }
    expect(!inputs.contains(.key("return", [])), "insert does not press Return")
    client.useDirectKeyboard()
    client.choose(item, sound: true)
    expect(client.typingID == nil, "display change ends system typing")
    expect(!client.canInput, "no control during switch")
    waitFor("new stream and audio") { acknowledgements == 2 && Sound.received == 256 }
    client.useDraftKeyboard()
    let composing = client.typingID
    expect(!client.listening && composing != nil && client.keyboardMode == .draft, "release audio before dictation")
    client.insertInline(session: composing!)
    expect(client.draft == "Draft 1", "no dropped draft while silent video reopens")
    waitFor("silent stream ready") { client.canInput && acknowledgements == 3 }
    expect(client.typingID == composing && !client.listening, "silent stream keeps the same keyboard")
    for i in 1...10 {
        client.choose(item)
        client.send(.key("return", []))
        waitFor("switch \(i)") { client.canInput && acknowledgements == 3 + i }
    }
    expect(!inputs.contains(.key("return", [])), "no input queued across switches")
    expect(!client.listening, "audio resets on switch")
    expect(!client.showTips, "no repeat tip on display change")
    client.controls = true
    client.useDraftKeyboard()
    expect(!client.controls && client.typingID != nil, "switch from deck to system keyboard")
    client.beginDraft()
    expect(client.writingFor?.id == id && client.typingID == nil && client.deck == .write, "mic opens local draft")
    client.editDraft("Draft 1 edited", for: id)
    expect(client.draft == "Draft 1 edited", "review before sending")
    client.view.scale(2)
    let firstStream = sent
    expect(client.screenshot?.width == 960 && client.screenshot?.height == 540, "copy source at stream size")
    client.interrupt()
    expect(client.connected && !client.canInput && client.screenshot == nil, "inactive retains link privately")
    client.send(.key("return", []))
    client.foreground()
    expect(client.canInput && firstStream == sent, "temporary interruption keeps stream")
    client.background()
    expect(client.draftText(for: id) == "Draft 1 edited", "keep local editor when dictation leaves app")
    client.editDraft("Draft 1 dictated", for: id)
    expect(client.draftText(for: id) == "Draft 1 dictated", "finish dictation while disconnected")
    expect(!inputs.contains(.insert("Draft 1 edited")), "editing never sends text")
    expect(!client.canInput && client.picture.image == nil && !client.listening, "disconnect resets state")
    client.foreground()
    waitFor("automatic return to original Mac") { client.canInput && sent != firstStream }
    expect(client.current?.id == id && client.source == item && client.view.zoom == 2 && !client.listening,
           "resume matching Mac, display and framing muted")
    expect(client.controls && client.writingFor?.id == id && client.draft == "Draft 1 dictated",
           "resume editor without delivering text")
    expect(!inputs.contains(.key("return", [])), "inactive input is never replayed")
    client.controls = false
    client.send(.click(false), checkField: true)
    waitFor("pointer click asks for focus") { queries.count == 6 }
    reply(5, true)
    waitFor("cursor click opens direct keyboard") { client.typingID != nil }
    expect(client.keyboardMode == .direct && client.draft == "Draft 1 dictated", "click preserves existing draft")
    client.choose(window)
    waitFor("select a single window") { client.source == window && client.canInput }
    client.background()
    client.foreground()
    waitFor("restore a single window") { client.source == window && client.canInput }
    client.background()
    available = [item]
    client.foreground()
    waitFor("missing window") { client.connected && client.sources == [item] }
    expect(client.source == nil && !client.canInput && client.screenshot == nil,
           "no fallback to full monitor when the selected window disappears")
    client.choose(item)
    waitFor("select display again") { client.canInput }
    let now = ContinuousClock.now
    client.background(now: now)
    client.foreground(now: now + .seconds(301))
    expect(!client.connected && !client.busy, "expired background session stays disconnected")
    client.connect(record)
    expect(client.findingMac, "show search while awaiting transport")
    waitFor("ready to fold") { client.canInput }
    expect(!client.findingMac, "stop search on connected transport")
    client.background()
    client.closeCover()
    client.foreground()
    expect(!client.busy && client.current == nil, "fold cancels automatic resumption")
    var another = record
    another = Invitation(id: UUID(), name: "Other", addresses: another.addresses, port: another.port, key: key)
    client.connect(another)
    expect(client.writingFor == nil, "switching hosts dismisses editor")
    client.editDraft("late result", for: id)
    expect(client.draft.isEmpty, "isolate drafts")
    client.leave()
    client.connect(record)
    expect(client.draft == "Draft 1 dictated", "restore local draft")
    expect(client.controls && client.deck == .write, "return to draft review after app switch")
    client.leave()
    print("PASS · encrypted loopback, wrong key, video, audio routing, input, switching and drafts")
}

func enrollment() throws {
    let host = Host(vault: Vault("host-test", memoryOnly: true), loopbackOnly: true, targets: { [] })
    let client = Client(vault: Vault("client-test", memoryOnly: true), loopbackOnly: true)
    defer {
        client.leave()
        host.stop()
    }
    expect(!host.control && !host.allowWindows && !host.allowAudio, "new host starts private")
    host.start()
    waitFor("host invitation") { host.invitation != nil }
    let qr = host.invitation!
    client.pair(qr.text)
    waitFor("decline flow") { host.approval != nil }
    host.stop()
    waitFor("decline returns to setup") { !client.busy }
    expect(
        client.approvalCode == nil && client.retryMac == nil && client.macs.isEmpty, "decline clears invitation"
    )
    host.start()
    waitFor("fresh invitation") { host.invitation != nil }
    expect(host.invitation?.id != qr.id, "cancelled code is retired")
    let approved = host.invitation!
    client.pair(approved.text)
    waitFor("waiting for explicit approval") { host.approval != nil }
    expect(client.status.contains(host.approval!) && host.approval!.count == 6, "pairing code agreement")
    expect(!host.live && !client.connected && client.macs.isEmpty, "no preapproval stream")
    expect(client.approvalCode == host.approval, "same digits on each surface")
    let other = Client(vault: Vault("other", memoryOnly: true), loopbackOnly: true)
    other.pair(approved.text)
    waitFor("second contender declined") { !other.busy }
    expect(client.approvalCode == host.approval && host.approval != nil, "second request preserves approval")
    host.approve()
    expect(host.saved == nil && host.committing, "approval alone never persists a key")
    waitFor("host approval received") { client.hostApproved }
    expect(host.pendingDigits == client.approvalCode, "digits remain visible after Mac approval")
    client.confirmDigits("invalid")
    expect(client.macs.isEmpty && !client.connected && !client.savingPair && host.saved == nil,
           "host approval or stale UI cannot save without controller confirmation")
    client.confirmDigits(client.approvalCode!)
    waitFor("reconnect with rotated secret", seconds: 8) { host.live && client.connected }
    expect(
        host.saved?.key != approved.key && host.saved?.key == client.macs.first?.key,
        "fresh retained credentials")
    expect(client.approvalCode == nil && !client.savingPair, "matching code hidden in session")
    let previous = client.macs
    client.pair(approved.text)
    expect(client.macs == previous && client.connected && client.status.contains("Already paired"),
           "duplicate invitation cannot displace a saved Mac")
    other.connect(approved)
    waitFor("invitation retired") { !other.busy }
    expect(!other.connected && host.live, "expired PSK cannot interrupt active session")
    let second = Host(vault: Vault("host-test-B", memoryOnly: true), loopbackOnly: true, targets: { [] })
    defer { second.stop() }
    second.start()
    waitFor("second host invitation") { second.invitation != nil }
    client.draft = "Only the mini"
    client.pair(second.invitation!.text)
    waitFor("second approval") { second.approval != nil && !host.live }
    client.confirmDigits(client.approvalCode!)
    expect(!client.hostApproved && !client.savingPair && client.macs == previous, "viewer approval alone is insufficient")
    second.approve()
    waitFor("second machine saved", seconds: 8) { second.live && client.connected && client.macs.count == 2 }
    expect(client.draft.isEmpty, "initial draft on second host")
    client.draft = "Only the MacBook"
    for i in 0..<10 {
        let a = i % 2 == 0
        let active = a ? host : second
        let other = a ? second : host
        client.connect(client.macs[a ? 0 : 1])
        waitFor("Mac switch \(i)") { client.connected && active.live && !other.live }
        expect(client.current?.id == active.saved?.id, "machine matches")
        expect(client.draft == (a ? "Only the mini" : "Only the MacBook"), "independent text")
    }
    second.forget()
    waitFor("second Mac forgotten") { !client.connected }
    client.forget(client.macs[1])
    client.connect(client.macs[0])
    waitFor("resume first host") { host.live && client.connected }
    host.forget()
    waitFor("session closed on revoke") { !client.connected }
    expect(!host.online && host.saved == nil, "stop listener")
    expect(client.retryMac?.id == client.macs[0].id, "recovery identifies the disconnected host")
    client.forget(client.macs[0])
    expect(client.retryMac == nil, "forget clears retry target")
    expect(client.macs.isEmpty, "forget Mac")
    print("PASS · real host and client, approval, key rotation, reconnect and revocation")
}
@main struct Smoke {
    static func main() throws {
        testClipboard()
        try securityChecks()
        try units()
        try network(video())
        try enrollment()
        try multiHostChecks()
        print("PASS · \(passed) checks")
    }
}
