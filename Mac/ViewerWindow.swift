import AppKit
import SwiftUI

/// Outgoing trust belongs to this window’s client, never to the local share.
/// Closing the viewer must leave any incoming session on this Mac alone.
struct ViewerWindow: View {
    @ObservedObject var host: Host
    @StateObject private var client = Client(vault: Vault("mac-client"), desktopViewer: true)
    @Local private var adding = false
    @Local private var addressFor: Invitation?
    @Local private var forgetting: Invitation?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if client.connected {
                ViewerSession(client: client).environment(\.colorScheme, .dark)
            } else if client.busy {
                progress
            } else {
                shelf
            }
        }
        .frame(minWidth: 600, maxWidth: .infinity, minHeight: 430, maxHeight: .infinity)
        .foregroundStyle(TiltInk.text).background(TiltInk.canvas).tint(TiltInk.link)
        .navigationTitle(client.current?.name ?? L10n.text("My Macs"))
        .sheet(isPresented: $adding) {
            ViewerInvitation(host: host, client: client)
        }
        .sheet(item: $addressFor) { mac in ViewerRoute(client: client, mac: mac) }
        .alert("Forget this Mac?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting
        ) { mac in
            Button("Forget", role: .destructive) { client.forget(mac) }
            Button("Cancel", role: .cancel) {}
        } message: { mac in
            Text(L10n.format("You’ll need a new invitation to connect to %@ again. This Mac’s sharing settings stay unchanged.", mac.name))
        }
        .onAppear { client.discover() }
        .onDisappear { close() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in close() }
    }

    private func close() {
        adding = false
        addressFor = nil
        forgetting = nil
        if client.current != nil { client.leave() }
    }

    private var shelf: some View {
        VStack(spacing: 0) {
            HStack {
                TiltBrand()
                Spacer()
                Button("Share this Mac", systemImage: "rectangle.portrait.and.arrow.forward") {
                    openWindow(id: "settings")
                }
            }.padding(.horizontal, 22).padding(.vertical, 12)
            Divider()
            ScrollView {
                VStack(spacing: 20) {
                    if client.macs.isEmpty {
                        HStack(spacing: 15) {
                            MacPortrait(name: host.name, size: 90)
                            Image(systemName: "arrow.right").font(.title).foregroundStyle(TiltInk.link)
                            MacPortrait(name: "Mac mini", size: 90)
                        }.accessibilityHidden(true)
                        TiltHeading("Use another Mac here.",
                                    "Open Tilt on the Mac you want to reach. Start pairing there and bring its invitation to this Mac.")
                        pairButton
                    } else {
                        HStack {
                            MacShelfHeading(count: client.macs.count, nearby: client.near.count)
                            Spacer()
                            pairButton
                        }
                    }
                    if !client.status.isEmpty {
                        HStack {
                            Text(client.status).textSelection(.enabled)
                            Spacer()
                            if let mac = client.retryMac, !host.ownsPairing(mac.id) {
                                Button("Retry") { client.retry() }
                            }
                        }.tiltPanel()
                    }
                    if client.discoveryIssue {
                        Instruction(symbol: "network.slash", title: "Nearby discovery is unavailable",
                                    text: "Allow Local Network access for Tilt in System Settings. Saved addresses still work.")
                    }
                    ForEach(client.macs) { mac in row(mac) }
                    if client.macs.isEmpty {
                        Text("You can connect on the same network or through Tailscale. The other Mac must be awake, unlocked and sharing.")
                            .foregroundStyle(TiltInk.note).multilineTextAlignment(.center).frame(maxWidth: 420)
                    }
                }
                .frame(maxWidth: 640).padding(32).frame(maxWidth: .infinity)
            }.defaultScrollAnchor(client.macs.isEmpty ? .center : .top, for: .alignment)
        }
    }

    private var pairButton: some View {
        Button("Pair a Mac", systemImage: "plus") { adding = true }
            .buttonStyle(TiltAction(compact: true))
    }

    private func row(_ mac: Invitation) -> some View {
        let nearby = client.near.contains(mac.id)
        let local = host.ownsPairing(mac.id)
        return HStack(spacing: 16) {
            MacPortrait(name: mac.name, size: 60)
            VStack(alignment: .leading, spacing: 6) {
                Text(mac.name).font(.headline).lineLimit(2)
                Label(nearby ? L10n.text("Nearby") : L10n.text("Paired"), systemImage: nearby ? "wifi" : "lock.fill")
                    .foregroundStyle(TiltInk.note)
            }
            Spacer()
            Button("Connect") { client.connect(mac) }.disabled(local).controlSize(.large)
            Menu {
                Button("Connect via Tailscale") { client.connect(mac, away: true) }.disabled(local)
                Button("Add an address…") { addressFor = mac }
                Divider()
                Button("Forget Mac…", role: .destructive) { forgetting = mac }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(L10n.format("Manage %@", mac.name))
        }.tiltPanel()
    }

    private var progress: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let code = client.approvalCode, let mac = client.current {
                    CheckCode(code: code, mac: mac.name)
                    Instruction(symbol: "checkmark.shield", title: "Approve on the other Mac",
                                text: "Approve only if all six digits match. Otherwise, cancel here and start again.")
                        .tiltPanel()
                    if !client.confirmedDigits {
                        Button("The digits match") { client.confirmDigits(code) }.buttonStyle(.borderedProminent)
                    }
                } else {
                    CanopyMark(form: .named(client.current?.name ?? ""), searching: true)
                        .frame(width: 112, height: 112)
                    Text(client.status).font(.headline).multilineTextAlignment(.center)
                }
                if !client.savingPair {
                    Button("Cancel") { client.leave() }.keyboardShortcut(.cancelAction)
                }
            }.frame(maxWidth: 420).padding(24).frame(maxWidth: .infinity)
        }.defaultScrollAnchor(.center, for: .alignment)
    }
}

private struct ViewerInvitation: View {
    let host: Host
    @ObservedObject var client: Client
    @Environment(\.dismiss) private var dismiss
    @Local private var raw = ""
    @Local private var error = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Steps(index: 2)
            Text("Pair a Mac").font(.system(.title, design: .monospaced, weight: .bold))
            Instruction(symbol: "macwindow", title: "Get an invitation from the other Mac",
                        text: "Choose Copy invitation in Tilt there. Transfer it privately to this Mac within two minutes. Universal Clipboard is off for invitations.")
            HStack {
                SecureField("Paste the invitation here", text: $raw)
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .onChange(of: raw) { _, _ in error = "" }
                Button("Paste") {
                    guard let value = NSPasteboard.general.string(forType: .string),
                          (try? Invitation.parse(value)) != nil else {
                        error = L10n.text("The clipboard doesn’t contain a Tilt invitation.")
                        return
                    }
                    raw = value
                    error = ""
                }
            }
            if !error.isEmpty {
                Text(error).foregroundStyle(TiltInk.caution)
            } else if let mac = try? Invitation.parse(raw) {
                Label(mac.name, systemImage: "desktopcomputer").lineLimit(2)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pair", action: pair).keyboardShortcut(.defaultAction).disabled(raw.isEmpty)
            }
        }.padding(24).frame(width: 440).background(TiltInk.canvas)
            .onAppear { focused = true }
            .onDisappear { raw = "" }
    }

    private func pair() {
        do {
            let mac = try Invitation.parse(raw)
            guard !host.ownsPairing(mac.id) else {
                error = L10n.text("That invitation belongs to this Mac. Use one from another Mac.")
                return
            }
            guard !client.macs.contains(where: { $0.id == mac.id }) else {
                error = L10n.text("This Mac is already paired. Connect from My Macs.")
                return
            }
            client.pair(raw)
            raw = ""
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct ViewerRoute: View {
    @ObservedObject var client: Client
    let mac: Invitation
    @Environment(\.dismiss) private var dismiss
    @Local private var address = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(mac.name).font(.title2.bold())
            Text("Add the Tailscale IPv4 address or full DNS name of this Mac. Tilt keeps the current pairing.")
            TextField("100.x.x.x or name.tailnet.ts.net", text: $address)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    client.addRoute(address, for: mac)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(!Invitation.validAddress(address.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }.padding(24).frame(width: 420)
    }
}

private struct ViewerSession: View {
    @ObservedObject var client: Client

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                MacPortrait(name: client.current?.name ?? "", size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(client.current?.name ?? "Mac").font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(client.lagging ? TiltInk.amber : TiltInk.sky).frame(width: 7, height: 7)
                        Text(status).lineLimit(1).font(.caption).foregroundStyle(TiltInk.note)
                    }
                }
                Spacer(minLength: 0)
                sourceMenu
                keyboardMenu
                Button {
                    guard let source = client.source else { return }
                    client.choose(source, sound: !client.listening)
                } label: {
                    Image(systemName: client.listening ? "speaker.wave.2" : "speaker.slash")
                }.help(client.listening ? L10n.text("Mute Mac audio") : L10n.text("Listen to all audio from the other Mac"))
                    .accessibilityLabel(client.listening ? L10n.text("Mute Mac audio") : L10n.text("Listen to Mac audio"))
                    .disabled(!client.pictureReady)
                settingsMenu
                Divider().frame(height: 24)
                Button("Disconnect") { client.leave() }
                    .buttonStyle(TiltAction(destructive: true, compact: true))
            }.padding(.horizontal, 16).padding(.vertical, 10)
            if !client.notice.isEmpty {
                HStack {
                    Text(client.notice).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { client.notice = "" }
                }.padding(10).background(TiltInk.raised)
            }
            ZStack {
                Color.black
                if client.pictureReady {
                    ViewerPicture(picture: client.picture, client: client, generation: client.gestures)
                } else {
                    VStack(spacing: 16) {
                        if client.source != nil { ProgressView() }
                        Text(client.status).font(.headline).multilineTextAlignment(.center)
                        if client.source == nil {
                            HStack {
                                Button("Refresh list", systemImage: "arrow.clockwise") { client.refresh() }
                                if let item = client.sources.first(where: { !$0.window }) {
                                    Button(L10n.format("Open %@", item.displayName)) { client.choose(item) }
                                }
                            }
                        }
                    }.padding(24)
                }
                if client.lagging {
                    Label("Connection slow · Input paused", systemImage: "wifi.exclamationmark")
                        .padding().background(TiltInk.panel, in: Capsule())
                }
            }
        }
        .background(TiltInk.deck).foregroundStyle(TiltInk.paper).tint(TiltInk.coral)
        .onChange(of: client.pictureReady) { _, ready in
            guard ready, client.showTips else { return }
            if client.notice.isEmpty {
                client.notice = client.interactive
                    ? L10n.text("Click the picture to type. Copy and paste use the other Mac’s clipboard.")
                    : L10n.text("View only. Allow remote control on the other Mac to use your mouse and keyboard.")
            }
            client.finishTips()
        }
    }

    private var status: String {
        let mode = client.interactive ? L10n.text("Remote control") : L10n.text("View only")
        let detail = client.source?.window == true ? " · " + L10n.text("Window") : ""
        return client.route + " · " + mode + detail
    }

    private var sourceMenu: some View {
        Menu {
            Section("Displays") {
                ForEach(client.sources.filter { !$0.window }) { item in sourceButton(item) }
            }
            if client.sources.contains(where: \.window) {
                Section("Windows · Shortcuts affect the whole Mac") {
                    ForEach(client.sources.filter(\.window)) { item in sourceButton(item) }
                }
            }
            Divider()
            Button("Refresh list") { client.refresh() }
            Button("Wake display") { client.wakeDisplay() }.disabled(!client.interactive)
        } label: { Image(systemName: "display.2") }
            .fixedSize().help(client.source?.displayName ?? L10n.text("Choose a display or window"))
            .accessibilityLabel("Choose display or window")
    }

    private func sourceButton(_ item: Source) -> some View {
        Button {
            client.choose(item, sound: client.listening)
        } label: {
            if item.id == client.source?.id {
                Label(item.displayName, systemImage: "checkmark")
            } else { Text(item.displayName) }
        }
    }

    private var keyboardMenu: some View {
        Menu {
            Section("Send to the other Mac") {
                Button("Switch app   ⌘Tab") { client.send(.key("tab", [.command])) }
                Button("Switch window   ⌘`") { client.send(.key("`", [.command])) }
                Button("Spotlight   ⌘Space") { client.send(.key("space", [.command])) }
                Button("Full screen   ⌃⌘F") { client.send(.key("f", [.command, .control])) }
                Button("Minimise   ⌘M") { client.send(.key("m", [.command])) }
                Button("Hide app   ⌘H") { client.send(.key("h", [.command])) }
                Button("Close window   ⌘W") { client.send(.key("w", [.command])) }
                Button("Quit app   ⌘Q") { client.send(.key("q", [.command])) }
            }
            Divider()
            ForEach(DesktopAction.allCases, id: \.self) { action in
                Button(L10n.text(action.rawValue)) { client.perform(action) }
            }
        } label: { Image(systemName: "keyboard") }
            .fixedSize().disabled(!client.canInput).help("Send a shortcut to the other Mac")
            .accessibilityLabel("Send remote shortcut")
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Picture quality", selection: Binding(
                get: { client.quality },
                set: { quality in
                    client.quality = quality
                    if let source = client.source { client.choose(source, sound: client.listening) }
                }
            )) {
                ForEach(Quality.allCases, id: \.self) { quality in Text(quality.label).tag(quality) }
            }.pickerStyle(.inline)
            Divider()
            Button("Copy screenshot") {
                guard let image = client.screenshot else { return }
                let board = NSPasteboard.general
                board.prepareForNewContents(with: .currentHostOnly)
                client.notice = board.writeObjects([NSImage(cgImage: image, size: .zero)])
                    ? L10n.text("Screenshot copied on this Mac.") : L10n.text("Couldn’t copy the screenshot.")
            }.disabled(client.screenshot == nil)
        } label: { Image(systemName: "slider.horizontal.3") }
            .fixedSize().help("Picture quality and screenshot").accessibilityLabel("Picture settings")
    }
}

// Observe the separate picture object here so frames don't invalidate the
// window, menus, and pairing controls up to thirty times a second.
private struct ViewerPicture: View {
    @ObservedObject var picture: Picture
    let client: Client
    let generation: UUID

    var body: some View {
        if let frame = picture.image {
            Image(decorative: frame, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    ViewerInput(client: client, imageSize: CGSize(width: frame.width, height: frame.height),
                                generation: generation)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Remote Mac desktop")
        }
    }
}
