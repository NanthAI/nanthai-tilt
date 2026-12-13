import AVFAudio
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

@main struct TiltDuo: App {
    @StateObject var client = Client()
    var body: some Scene {
        WindowGroup { Home(c: client).tint(TiltInk.link) }
    }
}
struct ScreenProbe: UIViewRepresentable {
    @Binding var screen: CGSize
    @Binding var closed: Bool?
    class Probe: UIView {
        var changed: ((CGSize) -> Void)?
        // Cover the entire app window synchronously, including presented
        // sheets, before the system takes an app-switcher snapshot.
        private let curtain = UIView()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: UIScene.willDeactivateNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
            curtain.removeFromSuperview()
            guard let scene = window?.windowScene else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(conceal), name: UIScene.willDeactivateNotification, object: scene)
            NotificationCenter.default.addObserver(
                self, selector: #selector(reveal), name: UIScene.didActivateNotification, object: scene)
            if scene.activationState != .foregroundActive { conceal() }
            measure()
        }
        @objc private func conceal() {
            guard let window else { return }
            curtain.backgroundColor = .black
            curtain.frame = window.bounds
            curtain.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            curtain.accessibilityViewIsModal = true
            window.addSubview(curtain)
        }
        @objc private func reveal() { curtain.removeFromSuperview() }
        override func layoutSubviews() {
            super.layoutSubviews()
            measure()
        }
        func measure() {
            if let size = window?.windowScene?.screen.bounds.size {
                DispatchQueue.main.async { [weak self] in self?.changed?(size) }
            }
        }
    }
    func makeUIView(context: Context) -> Probe {
        let p = Probe()
        p.changed = { if screen != $0 { screen = $0 } }
        // Only use hinge status for the privacy transition. Layout follows
        // the reserved regions in this particular window.
        p.addInteraction(
            UIHingeInteraction { _, update in
                guard let hinge = update.hinge else {
                    if closed == false { closed = nil }
                    return
                }
                switch hinge.status {
                case .closed: if closed != true { closed = true }
                case .fullyOpen, .partiallyOpen: if closed != false { closed = false }
                default: if closed == false { closed = nil }
                }
            })
        return p
    }
    func updateUIView(_ uiView: Probe, context: Context) { uiView.measure() }
}
@MainActor
private final class DeviceAuthentication: ObservableObject {
    private var token = UUID()
    @Published private(set) var attempt: LAContext?
    @Published private(set) var failed = false

    func check(_ reason: String, onSuccess: @escaping () -> Void) {
        guard attempt == nil else { return }
        let context = LAContext()
        let token = UUID()
        self.token = token
        attempt = context
        failed = false
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            DispatchQueue.main.async {
                guard let self, self.token == token, self.attempt != nil else { return }
                self.attempt = nil
                self.failed = !success
                if success { onSuccess() }
            }
        }
    }
    func cancel() {
        token = UUID()
        attempt?.invalidate()
        attempt = nil
    }
}

struct LockSetting: View {
    static let key = "tilt.requireUnlock"
    @AppStorage(LockSetting.key) private var required = false
    @StateObject private var auth = DeviceAuthentication()
    @Environment(\.scenePhase) private var phase
    @Local private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Lock Tilt", isOn: Binding(
                get: { required },
                set: { enabled in
                    if !enabled {
                        auth.check(L10n.text("Turn off Lock Tilt")) { required = false }
                    } else if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
                        required = true
                    } else {
                        unavailable = true
                    }
                }
            )).disabled(auth.attempt != nil || phase != .active)
            Text("Use Face ID, Touch ID or your passcode to open Tilt after switching apps.")
                .font(.footnote).foregroundStyle(TiltInk.note)
        }.tiltPanel()
        .onDisappear { auth.cancel() }
        .onChange(of: phase) { _, next in if next == .background { auth.cancel() } }
        .alert("Set a device passcode first", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tilt uses your device’s authentication settings. Check them in Settings and try again.")
        }
    }
}

private struct UnlockTilt: View {
    @Binding var unlocked: Bool
    @Environment(\.scenePhase) private var phase
    @StateObject private var auth = DeviceAuthentication()

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(TiltInk.action)
            Text("Tilt is locked").font(.title2.bold())
            if auth.failed {
                Text("Tilt stayed locked. Try again or check your device passcode settings.")
                    .foregroundStyle(TiltInk.note).multilineTextAlignment(.center)
            }
            Button("Unlock Tilt") {
                auth.check(L10n.text("Open your Macs in Tilt")) { unlocked = true }
            }.buttonStyle(TiltAction()).disabled(auth.attempt != nil || phase != .active)
        }.frame(maxWidth: 360).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(TiltInk.text).background(TiltInk.canvas.ignoresSafeArea())
        .onDisappear { auth.cancel() }
        .onChange(of: phase) { _, next in if next == .background { auth.cancel() } }
    }
}

struct Home: View {
    @ObservedObject var c: Client
    @Environment(\.scenePhase) var phase
    @Local var screen: CGSize = .zero
    @Local var closed: Bool? = nil
    @AppStorage(LockSetting.key) private var requireUnlock = false
    @Local private var unlocked = false
    private var locked: Bool { requireUnlock && !unlocked }

    var body: some View {
        GeometryReader { g in
            let division = g.reservedRegions(kind: .division).first?.frame
            let occlusion = g.reservedRegions(kind: .occlusion).first?.frame
            let pose = Pose.resolve(size: g.size, screen: screen, division: division, closed: closed)
            ZStack {
                Color.black.ignoresSafeArea()
                if locked {
                    if c.writingFor == nil { UnlockTilt(unlocked: $unlocked) }
                } else if phase == .active || (phase == .inactive && !c.connected) {
                    if pose == .cover || !c.connected {
                        Macs(c: c, cover: pose == .cover, division: division)
                    } else {
                        Session(c: c, size: g.size, division: division, pose: pose, occlusion: occlusion)
                            .environment(\.colorScheme, .dark)
                    }
                } else {
                    Image(systemName: "lock.fill").font(.largeTitle)
                }
            }
            .background(ScreenProbe(screen: $screen, closed: $closed))
            .onChange(of: pose) { _, pose in
                if pose == .cover { c.closeCover() } else { c.cancelGesture() }
            }
            .onChange(of: phase == .active && !locked && pose != .cover, initial: true) { _, ready in
                if ready { c.foreground() }
            }
            .onChange(of: division) { _, _ in c.cancelGesture() }
            .onChange(of: g.size) { _, _ in c.cancelGesture() }
        }.ignoresSafeArea(.keyboard, edges: c.connected ? .bottom : [])
        .statusBarHidden(c.connected && !locked)
        // On a standard portrait iPhone the sensor housing sits over the toolbar.
        .ignoresSafeArea(.container, edges: c.connected && !locked && !Pose.isPhoneDisplay(screen) ? .top : [])
        .onChange(of: locked, initial: true) { _, locked in
            if !locked && !c.macs.isEmpty { c.discover() }
        }
        .onChange(of: requireUnlock) { _, _ in unlocked = false }
        .sheet(item: $c.writingFor) { target in
            if locked {
                UnlockTilt(unlocked: $unlocked).interactiveDismissDisabled()
            } else {
                Composer(c: c, target: target)
                    .environment(\.colorScheme, .dark)
            }
        }
        .onChange(of: phase) { _, value in
            if value == .inactive { c.interrupt() }
            if value == .background {
                unlocked = false
                c.background()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) {
            _ in
            if c.listening, let item = c.source { c.choose(item) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) {
            note in
            if c.listening, let item = c.source,
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            {
                c.choose(item)
            }
        }
    }
}
struct Session: View {
    @ObservedObject var c: Client
    let size: CGSize
    let division: CGRect?
    let pose: Pose
    let occlusion: CGRect?
    @Local private var keyboardMeasurement: (id: UUID, height: CGFloat)?
    @Local private var returnRequest: UUID?
    @Local private var help = false
    @Local private var confirmSound = false
    @Local private var choosingSource = false
    @Local private var copied = false
    private var toolbarWidth: CGFloat {
        pose == .book ? division?.minX ?? size.width : size.width
    }
    private var clearance: EdgeInsets {
        let inset = SessionBar.clearance(width: toolbarWidth, occlusion: occlusion)
        return EdgeInsets(top: inset.top, leading: inset.leading + 12, bottom: 0, trailing: inset.trailing + 4)
    }
    private var screenshot: some View {
        Button {
            guard let image = c.screenshot else { return }
            guard let png = UIImage(cgImage: image).pngData() else {
                c.notice = L10n.text("Couldn’t copy the screenshot. Try again.")
                return
            }
            UIPasteboard.general.setItems([[UTType.png.identifier: png]], options: [.localOnly: true])
            copied = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: L10n.text("Screenshot copied to iPhone"))
        } label: {
            Image(systemName: copied ? "checkmark" : "camera")
                .foregroundStyle(copied ? TiltInk.sky : TiltInk.paper)
                .frame(width: 44, height: 44)
        }
        .disabled(c.screenshot == nil)
        .accessibilityLabel("Copy Mac screenshot")
        .accessibilityHint("Copies the full display or window to this device’s clipboard.")
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
    }
    var body: some View {
        let (top, base) = Pose.panels(size, division)
        if let id = c.typingID, !c.controls {
            // Use the selected system keyboard in any pose on explicit request.
            // Leave the Mac above the horizontal fold when there is room.
            let keyboardInset = keyboardMeasurement?.id == id ? keyboardMeasurement?.height ?? 0 : 0
            let available = max(0, size.height - keyboardInset)
            let height = pose == .laptop ? min(top, available) : available
            VStack(spacing: 0) {
                if pose == .book, let fold = division {
                    HStack(spacing: 0) {
                        remote.frame(width: max(0, fold.minX))
                        Spacer(minLength: 0)
                    }.frame(maxHeight: height)
                } else {
                    remote.frame(maxHeight: height)
                }
                if c.keyboardMode == .draft {
                    Spacer(minLength: 0)
                    InlineComposer(c: c, session: id).id(id).fixedSize(horizontal: false, vertical: true)
                } else if pose == .laptop, available - height >= 50 {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Button("Esc") { c.send(.key("esc", [])) }
                        Button("Tab") { c.send(.key("tab", [])) }
                        Button("Undo") { c.send(.key("z", [.command])) }
                        Spacer()
                        Button("Dictate draft", systemImage: "mic") { c.beginDraft() }
                        Button("Tilt keys") { c.dismissKeyboard() }
                    }.buttonStyle(.bordered).tint(TiltInk.coral).padding(.horizontal, 10).frame(height: 48)
                }
                if c.keyboardMode == .direct { Spacer(minLength: 0) }
            }
            .padding(.bottom, keyboardInset)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background {
                SystemKeyboard(c: c, session: id) { height in
                    if keyboardMeasurement?.id != id || keyboardMeasurement?.height != height {
                        keyboardMeasurement = (id, height)
                    }
                } requestReturn: { pending in
                    returnRequest = pending ? id : nil
                }.id(id)
            }
        } else if pose == .laptop {
            VStack(spacing: 0) {
                remote.frame(height: top)
                Spacer(minLength: 0)
                controls.frame(height: base).clipped()
            }
        } else if pose == .book, let fold = division {
            HStack(spacing: 0) {
                remote.frame(width: max(0, fold.minX))
                Spacer(minLength: 0)
                controls.frame(width: max(0, size.width - fold.maxX))
            }
        } else {
            VStack(spacing: 0) {
                remote
                if c.controls { controls.frame(height: min(342, size.height * 0.59)) }
            }
        }
    }
    @ViewBuilder var controls: some View {
        if !c.interactive && c.pictureReady {
            ScrollView {
                VStack(spacing: 16) {
                    Instruction(
                        symbol: "eye", title: "Viewing only",
                        text:
                            "To click and type, allow Tilt Mac in System Settings → Privacy & Security → Accessibility. Turn on Allow remote control in Tilt Mac."
                    )
                    Button("Check again") { c.refresh() }.buttonStyle(TiltAction(compact: true))
                }.frame(maxWidth: 430).padding(18)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(TiltInk.deck)
        } else if c.pictureReady {
            DeckPanel(c: c).disabled(c.lagging)
        } else {
            VStack(spacing: 14) {
                ConnectionArtwork(name: c.current?.name ?? "Mac")
                Text("Controls will appear with your desktop.").font(.callout)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(TiltInk.note).background(
                TiltInk.deck)
        }
    }
    var devices: some View {
        Menu {
            Section("Switch Mac") {
                ForEach(c.macs) { mac in
                    if mac.id == c.current?.id {
                        Label(mac.name, systemImage: "checkmark")
                    } else {
                        Button(mac.name) { c.connect(mac) }
                    }
                }
            }
            Button("Using Tilt", systemImage: "questionmark.circle") {
                c.cancelGesture()
                help = true
            }
            Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { c.leave() }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(c.lagging || !c.pictureReady ? TiltInk.amber : TiltInk.sky).frame(
                    width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.current?.name ?? "Mac").font(
                        .system(.subheadline, design: .monospaced, weight: .bold))
                    Text(c.route + (c.interactive ? "" : " · " + L10n.text("View only"))).font(.caption2).foregroundStyle(
                        TiltInk.note)
                }.lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }.frame(minHeight: 44)
        }
    }
    var displays: some View {
        Button {
            choosingSource = true
        } label: {
            Image(systemName: c.source?.window == true ? "macwindow" : "display.2").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Display or window").accessibilityValue(c.source?.displayName ?? L10n.text("Choose a display"))
        .popover(isPresented: $choosingSource) {
            SourcePicker(c: c)
                .frame(idealWidth: 364, idealHeight: 420)
                .presentationCompactAdaptation(.popover)
        }
    }
    var settings: some View {
        Menu {
            Button("Fit to screen", systemImage: "arrow.down.right.and.arrow.up.left") { c.view = Viewport() }
            Section("Mac desktop") {
                ForEach(DesktopAction.allCases, id: \.self) { action in
                    Button(L10n.text(action.rawValue), systemImage: action.symbol) { c.perform(action) }
                        .disabled(!c.canInput)
                }
                Button("Reset input", systemImage: "arrow.counterclockwise", action: c.cancelGesture)
            }
            Section("iPhone keyboard") {
                Button("Type directly on Mac", systemImage: "keyboard", action: c.useDirectKeyboard)
                    .disabled(!c.canInput)
                Button("Compose a draft", systemImage: "globe", action: c.useDraftKeyboard)
                    .disabled(!c.canInput)
                Button("Dictate a draft", systemImage: "mic", action: c.beginDraft)
                    .disabled(!c.canInput)
                if pose == .desktop {
                    Toggle("Open on text fields", isOn: $c.automaticKeyboard)
                }
            }
            Section("Video quality") {
                ForEach(Quality.allCases, id: \.self) { level in
                    Button {
                        c.quality = level
                        if let s = c.source { c.choose(s, sound: c.listening) }
                    } label: {
                        Label(
                            level.label + " · " + String(level.pixels) + " px",
                            systemImage: c.quality == level ? "checkmark" : "display")
                    }
                }
            }
            Button("Control guide", systemImage: "questionmark.circle") {
                c.cancelGesture()
                help = true
            }
        } label: {
            Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
        }
        .accessibilityLabel("View options").accessibilityValue(c.quality.label)
    }
    var remote: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                devices
                Spacer(minLength: 0)
                displays
                screenshot
                if toolbarWidth - clearance.leading - clearance.trailing >= 480 && pose != .book {
                    Button("Fit") { c.view = Viewport() }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7).frame(minWidth: 44, minHeight: 44)
                }
                settings
                Button {
                    if let item = c.source, c.listening { c.choose(item) } else { confirmSound = true }
                } label: {
                    Image(systemName: c.listening ? "speaker.wave.2.fill" : "speaker.slash")
                        .foregroundStyle(c.listening ? TiltInk.amber : TiltInk.paper).frame(
                            width: 44, height: 44)
                }.disabled(!c.pictureReady).accessibilityLabel(
                    c.listening ? L10n.text("Mute Mac") : L10n.text("Listen to all Mac audio")
                )
                .confirmationDialog(
                    "Listen to all Mac audio?", isPresented: $confirmSound, titleVisibility: .visible
                ) {
                    Button("Listen") { if let source = c.source { c.choose(source, sound: true) } }
                } message: {
                    Text(
                        "Includes other apps, even in Window mode. Your Mac’s speakers stay on. Allow audio in Tilt Mac first."
                    )
                }
                if c.typingID != nil {
                    if c.keyboardMode == .direct && pose == .desktop {
                        Button(action: c.useDraftKeyboard) {
                            Image(systemName: "globe").frame(width: 44, height: 44)
                        }.accessibilityLabel("Compose a draft with autocorrect and dictation")
                    }
                    Button { c.dismissKeyboard() } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }.accessibilityLabel("Hide system keyboard")
                } else if pose == .desktop {
                    Button {
                        c.cancelGesture()
                        c.controls.toggle()
                    } label: {
                        Image(systemName: c.controls ? "keyboard.chevron.compact.down" : "keyboard").frame(
                            width: 44, height: 44)
                    }.accessibilityLabel(c.controls ? L10n.text("Hide controls") : L10n.text("Show controls"))
                }
                Button {
                    c.leave()
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(TiltInk.note).frame(
                        width: 44, height: 44)
                }.accessibilityLabel("Disconnect")
            }.buttonStyle(.plain).padding(clearance)
                .foregroundStyle(TiltInk.paper).background(TiltInk.base)
            if let check = c.activeCheck, !check.confirmed {
                HStack {
                    Text(
                        check.typed
                            ? L10n.text("Did your typing appear on this Mac?") : L10n.text("Tailscale test · Type in a blank document."))
                    if check.typed { Button("Confirm") { c.confirmTyping() } }
                }.font(.callout).padding(8).frame(maxWidth: .infinity).background(TiltInk.deck)
            } else if c.showTips && c.pictureReady {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(TiltInk.sky)
                    Text(c.interactive ? L10n.text("Connected. Try moving the pointer.") : L10n.text("Connected in view-only mode."))
                        .font(.subheadline)
                    Spacer(minLength: 0)
                    Button("Guide") { help = true }.font(.subheadline.bold())
                    Button {
                        c.finishTips()
                    } label: {
                        Image(systemName: "xmark").frame(width: 40, height: 44)
                    }.accessibilityLabel("Dismiss tip")
                }.padding(.leading, 14).background(TiltInk.deck)
            }
            ZStack {
                if c.pictureReady {
                    Display(c: c, picture: c.picture, checkField: pose == .desktop && !c.controls)
                        .id(c.gestures)
                } else {
                    VStack(spacing: 12) {
                        if c.source != nil { ProgressView() }
                        Text(c.status).font(.system(.callout, design: .monospaced)).multilineTextAlignment(
                            .center)
                        if c.source == nil {
                            HStack {
                                Button("Refresh displays") { c.refresh() }
                                if let first = c.sources.first(where: { !$0.window }) {
                                    Button("Mirror main display") { c.choose(first) }
                                }
                            }.buttonStyle(.bordered)
                        }
                    }.padding(.horizontal, 14)
                }
                if let id = c.typingID, returnRequest == id {
                    HStack(spacing: 14) {
                        Button("Send Return") {
                            returnRequest = nil
                            c.type(.key("return", []), session: id)
                        }.disabled(!c.canInput)
                        Button("Cancel", role: .cancel) { returnRequest = nil }
                    }.buttonStyle(.bordered).padding(10)
                        .background(TiltInk.raised, in: RoundedRectangle(cornerRadius: 14))
                } else if c.lagging {
                    Label("Waiting for the Mac · input paused", systemImage: "wifi.exclamationmark").padding()
                        .background(.regularMaterial, in: Capsule())
                } else if !c.notice.isEmpty {
                    VStack {
                        Button {
                            c.notice = ""
                        } label: {
                            Label(c.notice, systemImage: "xmark.circle").font(.callout).padding(12).background(
                                TiltInk.raised, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).padding(8)
                        Spacer()
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(.black).sheet(isPresented: $help) { Tips(c: c) }
    }
}

// A Menu snapshots its actions before a round trip to the Mac can finish.
// Keep the picker observing the catalog until the user chooses a source.
private struct SourcePicker: View {
    @ObservedObject var c: Client
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("Mirror") {
                ForEach(c.sources.filter { !$0.window }) { row($0) }
            }
            Section {
                let windows = c.sources.filter(\.window)
                if windows.isEmpty {
                    Text("Open a window on your Mac and enable window selection in Tilt Mac.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(windows) { row($0) }
                }
            } header: {
                Text("Windows")
            } footer: {
                Text("Window selection changes the picture only. Controls and audio can reach other apps.")
            }
            Section {
                Button("Refresh list", systemImage: "arrow.clockwise") { c.refresh() }
                Button("Wake Mac display", systemImage: "sun.max") {
                    c.wakeDisplay()
                    dismiss()
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(TiltInk.coral)
        .environment(\.colorScheme, .dark)
        .task {
            while !Task.isCancelled && c.connected {
                c.refresh()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private func row(_ item: Source) -> some View {
        let selected = item.id == c.source?.id
        return Button {
            c.choose(item)
            dismiss()
        } label: {
            HStack {
                Text(item.displayName).foregroundStyle(TiltInk.paper).lineLimit(2)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").foregroundStyle(TiltInk.sky) }
            }.frame(minHeight: 32).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Display: View {
    @ObservedObject var c: Client
    @ObservedObject var picture: Picture
    let checkField: Bool
    var body: some View {
        GeometryReader { g in
            if let image = picture.image {
                let content = CGSize(width: image.width, height: image.height)
                let rect = c.view.rect(g.size, content)
                ZStack {
                    Image(decorative: image, scale: 1).resizable().frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    TouchPad(client: c, compact: false, display: content, checkField: checkField)
                        .frame(width: g.size.width, height: g.size.height)
                        .onChange(of: g.size, initial: true) { _, size in c.displayArea = size }
                        .accessibilityLabel("Mac display")
                }.frame(width: g.size.width, height: g.size.height).clipped()
            }
        }
    }
}
