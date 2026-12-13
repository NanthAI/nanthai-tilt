import SwiftUI

// Practice and pairing state belongs to
// Macs, so rotating the phone never resets a practice gesture or pairing step.
struct TutorialPage<Visual: View, Actions: View>: View {
    var division: CGRect?
    @ViewBuilder var visual: () -> Visual
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        GeometryReader { g in
            let size = g.size
            if let d = division, d.width > d.height {
                let (a, b) = Pose.panels(size, d)
                VStack(spacing: 0) {
                    panel(visual(), height: a)
                    Spacer(minLength: 0)
                    panel(actions(), height: b)
                }
            } else if division != nil || (size.width > size.height && size.width > 620) {
                let left = max(0, division?.minX ?? size.width / 2)
                let right = max(0, size.width - (division?.maxX ?? size.width / 2))
                HStack(spacing: 0) {
                    panel(visual(), height: size.height).frame(width: left)
                    Spacer(minLength: 0)
                    panel(actions(), height: size.height).frame(width: right)
                }
            } else {
                panel(
                    VStack(spacing: 24) {
                        visual()
                        actions()
                    }, height: size.height)
            }
        }
    }
    func panel<V: View>(_ contents: V, height: CGFloat) -> some View {
        ScrollView {
            contents.frame(maxWidth: 440).padding(.horizontal, 22).padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: height)
        }.scrollBounceBehavior(.basedOnSize).frame(height: height)
    }
}
enum SetupStep: Int {
    case welcome = 0
    case prepare = 1
    case scan = 2
}
struct Macs: View {
    @ObservedObject var c: Client
    let cover: Bool
    let division: CGRect?
    @Local private var step: SetupStep = .welcome
    @Local private var practice = PracticeState()
    @Local private var scanning = false
    @Local private var paste = false
    @Local private var pasted = ""
    @Local private var cameraIssue = ""
    @Local private var remoteAccess = false
    @Local private var help = false
    @Local private var localHelp = false
    @Local private var selected: UUID?
    @Local private var editing: Invitation?
    @Local private var pairingChoice: Invitation?
    @Local private var confirm: Invitation?
    @Local private var address = ""
    @Environment(\.openURL) private var openURL
    private var returning: Bool { !c.macs.isEmpty }
    private var showingLibrary: Bool { returning && step == .welcome && !c.busy }
    var body: some View {
        ZStack {
            TiltInk.canvas.ignoresSafeArea()
            if cover || showingLibrary {
                library
            } else if c.busy {
                matching
            } else if step == .prepare {
                prepare
            } else if step == .scan {
                scan
            } else {
                welcome
            }
        }.foregroundStyle(TiltInk.text)
            .onChange(of: cover) { _, closed in
                if closed {
                    clearEntry()
                    remoteAccess = false
                    help = false
                    editing = nil
                    confirm = nil
                    step = .welcome
                }
            }
            .onChange(of: c.busy) { old, new in
                if old && !new && !c.connected && c.retryMac != nil { step = .welcome }
            }
            .sheet(isPresented: $remoteAccess) { RemoteAccessSetup(c: c, cover: cover) }
            .sheet(isPresented: $help) { Tips(c: c) }
            .alert(
                "Add a network address",
                isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
                presenting: editing
            ) { mac in
                TextField("Tailscale IP or DNS name", text: $address).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save") { c.addRoute(address, for: mac) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Find the address in Tailscale on the Mac. Your pairing stays the same.")
            }
            .alert(
                "Pair with this Mac?",
                isPresented: Binding(get: { pairingChoice != nil }, set: { if !$0 { pairingChoice = nil } }),
                presenting: pairingChoice
            ) { invitation in
                Button("Pair") { if !cover { c.pair(invitation.text) } }
                Button("Cancel", role: .cancel) {}
            } message: { invitation in
                Text("Only continue if you requested a code on " + invitation.name
                    + ". Compare the six digits on both screens before approving on the Mac.")
            }
            .confirmationDialog(
                "Forget this Mac?",
                isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                titleVisibility: .visible, presenting: confirm
            ) { mac in
                Button("Forget " + mac.name, role: .destructive) { c.forget(mac) }
            } message: { _ in
                Text("This removes the pairing and draft here. Use Forget Duo on the Mac to revoke access.")
            }
    }
    private func clearEntry() {
        pairingChoice = nil
        scanning = false
        paste = false
        pasted = ""
        cameraIssue = ""
    }
    private func beginPairing(_ code: String) {
        clearEntry()
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("tilt1:") else {
            c.status = "Update Tilt on both devices and create a new invitation on your Mac."
            return
        }
        do { pairingChoice = try Invitation.parse(code) }
        catch { c.status = error.localizedDescription }
    }
    private func go(_ next: SetupStep) {
        clearEntry()
        c.status = ""
        step = next
    }
    var welcome: some View {
        TutorialPage(division: division) {
            VStack(spacing: 18) {
                TiltBrand()
                MiniDesk(state: practice).frame(maxWidth: 368)
            }
        } actions: {
            VStack(spacing: 16) {
                PracticePad(state: $practice).frame(maxWidth: 368)
                WelcomeCopy(done: practice.clicked) { go(.prepare) }
                if !c.status.isEmpty { feedback }
                Text("Practice stays on this Duo. No account needed.").font(.footnote).foregroundStyle(
                    TiltInk.note
                ).multilineTextAlignment(.center)
                Button("I have a pairing code") { go(.scan) }.tiltLink()
            }
        }
    }
    var prepare: some View {
        TutorialPage(division: division) {
            VStack(spacing: 22) {
                Steps(index: 1)
                Image(systemName: "macbook.and.iphone").font(.system(size: 56)).foregroundStyle(TiltInk.action)
                    .accessibilityHidden(true)
                TiltHeading(
                    "Start on your Mac.",
                    "Update Tilt on both devices and connect them to the same Wi-Fi. You can set up remote access later.")
            }
        } actions: {
            VStack(spacing: 16) {
                PrepareMac()
                Button("I can see the code") { go(.scan) }.buttonStyle(TiltAction())
                DisclosureGroup("Where do I get Tilt Mac?", isExpanded: $localHelp) {
                    Text(
                        "Open the signed Tilt Mac app on your Mac. The app stays in the menu bar when you close its window."
                    ).padding(.top, 6)
                }.font(.subheadline).foregroundStyle(TiltInk.note)
                Button(returning ? "Back to Macs" : "Back") { go(.welcome) }.tiltLink()
            }
        }
    }
    var scan: some View {
        TutorialPage(division: division) {
            VStack(spacing: 18) {
                Steps(index: 2)
                if scanning {
                    Scanner(
                        found: beginPairing,
                        issue: {
                            cameraIssue = $0
                            scanning = false
                            paste = true
                        }
                    )
                    .frame(maxWidth: 320).frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TiltInk.action, lineWidth: 2))
                } else {
                    Image(systemName: paste ? "doc.on.clipboard" : "qrcode.viewfinder").font(.system(size: 64))
                        .foregroundStyle(TiltInk.action).accessibilityHidden(true)
                }
                TiltHeading(
                    paste ? "Paste your invitation" : "Scan the Mac’s code",
                    paste
                        ? "Choose Copy invitation in Tilt Mac, then paste it below. Keep the invitation private."
                        : scanning
                            ? "Point the camera at the code in Tilt Mac."
                            : "The camera reads the code. Local Network access lets Tilt reach your Mac.")
            }
        } actions: {
            VStack(spacing: 12) {
                if !cameraIssue.isEmpty {
                    Text(cameraIssue).foregroundStyle(TiltInk.caution)
                    Button("Open Settings") { settings() }.tiltLink()
                }
                if !c.status.isEmpty { feedback }
                if paste {
                    SecureField("tilt2:…", text: $pasted).font(.body.monospaced()).textInputAutocapitalization(
                        .never
                    ).autocorrectionDisabled().tiltPanel()
                    Button("Pair with invitation") { beginPairing(pasted) }.buttonStyle(TiltAction()).disabled(
                        pasted.isEmpty)
                } else if !scanning {
                    Button("Open camera", systemImage: "camera") {
                        c.status = ""
                        scanning = true
                    }.buttonStyle(TiltAction())
                }
                Button(paste ? "Scan instead" : "Paste instead") {
                    scanning = false
                    paste.toggle()
                    cameraIssue = ""
                    pasted = ""
                }.tiltLink()
                Text("Pairing requires the latest Tilt on both devices. If your code expires, cancel on the Mac and choose Pair Duo again.").font(.footnote)
                    .foregroundStyle(TiltInk.note).multilineTextAlignment(.center)
                Button("Back to setup") { go(.prepare) }.tiltLink()
            }
        }
    }
    var matching: some View {
        TutorialPage(division: division) {
            VStack(spacing: 22) {
                if let code = c.approvalCode {
                    CheckCode(code: code, mac: c.current?.name ?? "your Mac")
                } else {
                    ConnectionArtwork(searching: c.findingMac, name: c.current?.name ?? "Mac")
                    TiltHeading(c.savingPair ? "Finishing setup" : c.findingMac ? "Searching" : "Connecting", c.status)
                }
            }
        } actions: {
            VStack(spacing: 12) {
                if c.approvalCode != nil {
                    ApprovalHint()
                }
                Button("Cancel") {
                    c.leave()
                    step = .welcome
                }.tiltLink()
            }
        }
    }
    var feedback: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(c.status, systemImage: "info.circle").font(.subheadline)
            if let mac = c.retryMac, !cover { Button("Retry " + mac.name) { c.retry() }.tiltLink() }
            if !cover && (c.retryMac != nil || step == .scan) {
                Text("Check that sharing is on, the Mac is unlocked and both devices are on the same network.")
                    .font(.footnote).foregroundStyle(TiltInk.note)
                Button("Check local network access") { settings() }.tiltLink()
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tiltPanel()
    }
    func settings() { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
    var library: some View {
        TutorialPage(division: division) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    TiltBrand()
                    Spacer()
                    Button("Controls", systemImage: "questionmark.circle") { help = true }.labelStyle(.iconOnly)
                        .font(.title2).frame(width: 44, height: 44)
                }
                MacShelfHeading(count: c.macs.count, nearby: c.macs.filter { c.near.contains($0.id) }.count)
                if cover { Text("Open Duo to pair or control a Mac.").foregroundStyle(TiltInk.note) }
                if !c.status.isEmpty { feedback }
                if c.discoveryIssue {
                    Button("Check Local Network access", systemImage: "wifi.exclamationmark") { settings() }
                        .tiltLink()
                }
                ForEach(c.macs) { mac in macRow(mac) }
                if !cover { Button("Pair another Mac", systemImage: "plus") { go(.prepare) }.tiltLink() }
            }
        } actions: {
            Button {
                remoteAccess = true
            } label: {
                HStack {
                    Instruction(
                        symbol: "network", title: "Remote access",
                        text: "Use Tailscale to connect from another network.")
                    Image(systemName: "chevron.right").foregroundStyle(TiltInk.note)
                }.tiltPanel()
            }.buttonStyle(.plain)
            if !cover { LockSetting() }
        }
    }
    func macRow(_ mac: Invitation) -> some View {
        HStack(spacing: 10) {
            Button {
                if cover { selected = mac.id } else { c.connect(mac) }
            } label: {
                MacLabel(
                    name: mac.name,
                    detail: selected == mac.id
                        ? (cover ? "Open Duo to continue" : "Tap to resume")
                        : c.near.contains(mac.id) ? "Nearby" : "Paired", result: c.checks[mac.id]?.summary,
                    confirmed: c.checks[mac.id]?.confirmed ?? false)
            }.accessibilityHint(cover ? "Select this Mac for later" : "Connect to this Mac")
            Divider().frame(height: 32)
            Menu {
                if !cover {
                    Button("Test via Tailscale", systemImage: "point.3.connected.trianglepath.dotted") { c.connect(mac, away: true) }
                }
                Button("Add network address", systemImage: "network") {
                    address = ""
                    editing = mac
                }
                Button("Forget Mac", systemImage: "trash", role: .destructive) { confirm = mac }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Options for " + mac.name)
        }.buttonStyle(.plain).tiltPanel()
    }
}

struct RemoteAccessSetup: View {
    @ObservedObject var c: Client
    var cover: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Kicker("Tailscale")
                    RemoteAccessGuide()
                    if let url = URL(
                        string:
                            "https://tailscale.com/docs/features/access-control/device-management/how-to/set-up"
                    ) {
                        SwiftUI.Link("Tailscale setup guide ↗", destination: url)
                    }
                    ForEach(c.macs) { mac in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(mac.name).font(.headline)
                            if let check = c.checks[mac.id] {
                                Text(check.summary).foregroundStyle(TiltInk.note)
                            }
                            if cover {
                                Text("Open Duo to run the test.")
                            } else if mac.addresses.contains(where: {
                                Invitation.tailAddress($0) || $0.lowercased().hasSuffix(".ts.net")
                            }) {
                                Button("Test via Tailscale") {
                                    dismiss()
                                    c.connect(mac, away: true)
                                }.buttonStyle(TiltAction())
                            } else {
                                Text(
                                    "In Your Macs, open the menu beside this Mac and choose Add network address. Enter its Tailscale IP."
                                ).foregroundStyle(TiltInk.note)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).tiltPanel()
                    }
                }.frame(maxWidth: 500).padding(20)
            }.frame(maxWidth: .infinity).background(TiltInk.canvas)
                .navigationTitle("Remote access").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}
struct Tips: View {
    @ObservedObject var c: Client
    @Environment(\.dismiss) private var dismiss
    @Local private var practice = PracticeState()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    MiniDesk(state: practice).frame(maxWidth: 300)
                    PracticePad(state: $practice)
                    Text("Practice here stays on your Duo.").font(.footnote).foregroundStyle(TiltInk.note)
                    VStack(spacing: 20) {
                        Instruction(
                            symbol: "hand.draw", title: "Point and click",
                            text: "Slide one finger to move the pointer. In full screen, lift and quickly tap anywhere to click at the pointer. Wait half a second to tap a location directly. The trackpad always clicks at the pointer. To drag, hold still for a moment, slide, then lift."
                        )
                        Instruction(
                            symbol: "camera", title: "Copy a screenshot",
                            text: "Tap the camera to copy the full Mac display or window, without Tilt’s controls. Switch apps to paste it on Duo. Come back within five minutes to reconnect automatically."
                        )
                        Instruction(
                            symbol: "rectangle.expand.vertical", title: "Get a closer look",
                            text:
                                "Pinch to zoom on either surface. Slide both fingers during the pinch to reframe. Choose Fit to reset."
                        )
                        Instruction(
                            symbol: "hand.tap", title: "Use two fingers",
                            text: "Slide to scroll in either direction. Tap to right-click at the pointer."
                        )
                        Instruction(
                            symbol: "rectangle.3.group", title: "Swipe with three fingers",
                            text: "Swipe left or right to switch Spaces, up for Mission Control or down for app windows. These use your Mac’s standard Control–arrow shortcuts."
                        )
                        Instruction(
                            symbol: "keyboard.badge.ellipsis", title: "Type in full screen",
                            text: "Tap an editable field to open the Duo keyboard. If the app doesn’t report a field, choose Show system keyboard in View options. Type or dictate, then tap Insert. Return on the Mac is separate. Laptop mode keeps Tilt’s controls."
                        )
                        Instruction(
                            symbol: "text.cursor", title: "Edit text",
                            text: "Double-tap Shift for Caps Lock. Hold Delete to repeat. Hold the space bar and slide left or right to move the text cursor."
                        )
                        Instruction(
                            symbol: "keyboard", title: "Make room for the trackpad",
                            text:
                                "In Keyboard, slide on the narrow pad to move. Tap it to expand. Your first tap won’t click the Mac."
                        )
                        Instruction(
                            symbol: "square.and.pencil", title: "Write before sending",
                            text:
                                "The globe opens a draft with autocorrect and Apple dictation. Tap Insert when ready. Use the lock for direct typing without predictions. The mic opens a larger editor."
                        )
                        Instruction(
                            symbol: "macwindow", title: "Choose a window",
                            text:
                                "Bring the window to the front in Mirror before selecting it. Window mode crops the picture. Shortcuts and audio can still reach other apps on the Mac."
                        )
                    }.tiltPanel()
                }.frame(maxWidth: 500).padding(20)
            }.frame(maxWidth: .infinity).background(TiltInk.canvas)
                .navigationTitle("Using Tilt").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button("Done") {
                        if c.connected { c.finishTips() }
                        dismiss()
                    }
                }
        }
    }
}
