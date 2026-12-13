import Combine
import SwiftUI
import UserNotifications

@main struct TiltMac: App {
    @NSApplicationDelegateAdaptor(TiltAppDelegate.self) private var delegate
    @StateObject private var host: Host
    @Environment(\.openWindow) private var openWindow
    private let clipboard: InvitationClipboard
    private let alerts: SessionAlerts
    private let startInMenuBar: Bool

    init() {
        let host = Host()
        _host = StateObject(wrappedValue: host)
        clipboard = InvitationClipboard(
            board: .general, invitations: host.$invitation.map { $0?.id }.eraseToAnyPublisher())
        alerts = SessionAlerts(host: host)
        startInMenuBar = host.saved != nil && host.screen && UserDefaults.standard.bool(forKey: "shareOnLaunch")
        if startInMenuBar {
            host.start()
        }
    }

    private var mode: String { host.control && host.access ? L10n.text("Remote control") : L10n.text("View only") }
    private var icon: MenuMark {
        if host.live { return host.control && host.access ? .control : .view }
        return host.online ? .ready : .idle
    }

    var body: some Scene {
        Window("Share this Mac", id: "settings") { Setup(host: host, clipboard: clipboard) }
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(startInMenuBar ? .suppressed : .presented)
        Window("My Macs", id: "viewer") { ViewerWindow(host: host) }
            .restorationBehavior(.disabled)
            .defaultSize(width: 1060, height: 700)
            .defaultLaunchBehavior(.suppressed)
        MenuBarExtra {
            Text(host.live ? L10n.format("%@ connected", host.connectedName) + " · " + mode : host.status)
            if !host.live && host.devices.count == 1 { Text(mode) }
            Button("My Macs") {
                openWindow(id: "viewer")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Share this Mac") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            if host.online || host.live { Button("Stop sharing") { host.stop() } }
            Button("Quit Tilt") {
                host.stop()
                NSApp.terminate(nil)
            }
        } label: {
            Image(nsImage: icon.image)
                .accessibilityLabel(host.live ? L10n.text("Tilt connected") + " · " + mode : "Tilt · " + host.status)
        }
    }
}

/// MenuBarExtra accepts an image label. Rasterize the same Canopy artwork once per state.
@MainActor
private enum MenuMark: CaseIterable {
    case idle, ready, view, control

    private static let images = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.render()) })
    var image: NSImage { Self.images[self]! }

    private func render() -> NSImage {
        let mark = CanopyMark()
            .frame(width: 23, height: 23)
            .frame(width: 18, height: 18)
            .opacity(self == .idle ? 0.75 : 1)
        let light = ImageRenderer(content: mark.environment(\.colorScheme, .light))
        let dark = ImageRenderer(content: mark.environment(\.colorScheme, .dark))
        light.scale = 2
        dark.scale = 2
        let day = light.nsImage
        let night = dark.nsImage
        let badge: NSImage? = switch self {
        case .idle: nil
        case .ready: NSImage(systemSymbolName: "circle", accessibilityDescription: nil)
        case .view: NSImage(systemSymbolName: "eye.fill", accessibilityDescription: nil)
        case .control: NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: nil)
        }
        let width: CGFloat = self == .idle ? 18 : self == .ready ? 26 : 33
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (isDark ? night : day)?.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
            if let badge, let context = NSGraphicsContext.current?.cgContext {
                let size = width - 20
                let height = size * badge.size.height / badge.size.width
                let rect = NSRect(x: 20, y: (18 - height) / 2, width: size, height: height)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                badge.draw(in: rect)
                NSColor.labelColor.setFill()
                rect.fill(using: .sourceAtop)
                context.endTransparencyLayer()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Observe connections for the whole app lifetime, including with both windows and menus closed.
@MainActor
private final class SessionAlerts: NSObject, UNUserNotificationCenterDelegate {
    private var observers = Set<AnyCancellable>()

    init(host: Host) {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        host.$live.removeDuplicates().filter { $0 }.sink { [weak host] _ in
            let content = UNMutableNotificationContent()
            content.title = L10n.format("%@ connected", host?.connectedName ?? L10n.text("Device"))
            content.body = L10n.text("Open Tilt on this Mac to review access or stop sharing.")
            let request = UNNotificationRequest(identifier: "tilt.connection", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak host] _ in host?.stop() }.store(in: &observers)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}

struct Setup: View {
    @ObservedObject var host: Host
    let clipboard: InvitationClipboard
    @Environment(\.openWindow) private var openWindow
    @Local private var copied = false
    @Local private var details = false

    @Environment(\.scenePhase) private var phase
    var body: some View {
        VStack(spacing: 0) {
            MacHeader(
                name: host.name,
                step: host.approval != nil ? 3 : host.invitation != nil ? 2 : host.saved == nil ? 1 : nil,
                online: host.online, live: host.live)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let invitation = host.invitation {
                        if let code = host.approval {
                            MacApproval(code: code, seconds: host.seconds, control: host.newDeviceControl && host.access)
                            TextField("Device nickname (optional)", text: $host.newDeviceName)
                                .textFieldStyle(.roundedBorder)
                            controlOption
                        } else {
                            invitationPanel(invitation)
                        }
                    } else if host.committing {
                        VStack(spacing: 20) {
                            if let code = host.pendingDigits {
                                Text(code).font(.system(size: 42, weight: .bold, design: .monospaced))
                                    .tracking(8).accessibilityLabel(code.map(String.init).joined(separator: " "))
                            }
                            Text(host.status).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity)
                    } else if host.saved != nil {
                        sharingPanel
                    } else {
                        Text("Set up this Mac").font(.system(.title, design: .monospaced, weight: .bold))
                        Text(
                            "To share this Mac, keep Tilt open on the same network as your other Mac or Duo. Only a device you approve can connect."
                        ).foregroundStyle(TiltInk.note)
                        permissions
                        if !host.screen {
                            Text(
                                "After granting access, reopen Tilt Mac if prompted. You can also check access again here."
                            ).foregroundStyle(TiltInk.note)
                        }
                        if host.status != L10n.text("Sharing is off") { Text(host.status).foregroundStyle(TiltInk.link) }
                    }
                    if host.invitation == nil && !host.committing {
                        StartupOptions(paired: host.saved != nil)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            Divider()
            HStack(spacing: 16) {
                if host.invitation != nil {
                    Button(host.approval == nil ? L10n.text("Cancel pairing") : L10n.text("Decline")) { host.cancelPairing() }
                    Spacer()
                    if host.approval != nil {
                        Button("Approve device") {
                            clipboard.clear()
                            host.approve()
                        }.buttonStyle(TiltAction(compact: true))
                    }
                } else if host.committing {
                    Button("Cancel pairing") { host.cancelPairing() }
                } else {
                    Button("My Macs", systemImage: "desktopcomputer") { openWindow(id: "viewer") }
                    Button("Check access", systemImage: "arrow.clockwise") { host.check() }
                    Spacer()
                    if host.live || host.online {
                        Button("Stop sharing") { host.stop() }.buttonStyle(
                            TiltAction(destructive: true, compact: true))
                    } else {
                        Button(host.saved == nil ? L10n.text("Pair a device") : L10n.text("Start sharing")) {
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
                            host.start()
                        }.buttonStyle(TiltAction(compact: true)).disabled(!host.screen || host.committing)
                    }
                }
            }.padding(20)
        }.frame(minWidth: 540, idealWidth: 560, maxWidth: 680, minHeight: 500, idealHeight: 570, maxHeight: 780)
            .background(TiltInk.canvas).foregroundStyle(TiltInk.text).tint(TiltInk.link)
            .onChange(of: host.invitation?.id) { _, _ in copied = false }
            .onChange(of: phase) { _, value in if value == .active { host.check() } }
    }
    private func invitationPanel(_ invitation: Invitation) -> some View {
        HStack(spacing: 22) {
            if let image = PairCode.qr(invitation.text) {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(
                    width: 200, height: 200
                ).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("Pair a device")).font(.system(.title2, design: .monospaced, weight: .bold))
                Text("On Duo, choose I have a pairing code, then Open camera.")
                Text("On another Mac, open My Macs and paste the invitation.")
                Label(L10n.format("Expires in %@s", String(host.seconds)), systemImage: "timer").monospacedDigit()
                    .foregroundStyle(TiltInk.link)
                ViewThatFits(in: .horizontal) {
                    HStack { transferActions(invitation) }
                    VStack(alignment: .leading) { transferActions(invitation) }
                }
                Text("Transfer privately. Universal Clipboard won’t copy this to another device.")
                    .font(.callout).foregroundStyle(TiltInk.note)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private func transferActions(_ invitation: Invitation) -> some View {
        Button(copied ? L10n.text("Copied") : L10n.text("Copy invitation"), systemImage: "doc.on.doc") {
            copied = clipboard.copy(invitation.text, id: invitation.id, seconds: host.seconds)
        }
        if let share = NSSharingService(named: .sendViaAirDrop),
            share.canPerform(withItems: [invitation.text]) {
            Button("AirDrop…") { share.perform(withItems: [invitation.text]) }
        }
    }
    @ViewBuilder private var sharingPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(host.live ? L10n.format("%@ connected", host.connectedName) : L10n.text("Trusted devices"))
                .font(.system(.title, design: .monospaced, weight: .bold))
            Text(host.status).foregroundStyle(TiltInk.note).textSelection(.enabled)
            if let date = host.lastConnected {
                Text(L10n.format("Last connected %@", date.formatted(date: .abbreviated, time: .shortened)))
                    .font(.callout).foregroundStyle(TiltInk.note)
            }
        }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(host.devices) { device in
                TrustedDevice(host: host, id: device.id)
                Divider()
            }
            Button("Pair another device", systemImage: "plus") { host.pairAnother() }
                .disabled(!host.canPairAnother)
            Text(host.live ? L10n.text("Disconnect first to pair another device.")
                : host.online ? L10n.text("One device can connect at a time.") : L10n.text("Start sharing to pair another device."))
                .font(.callout).foregroundStyle(TiltInk.note)
        }.tiltPanel()
        if !host.screen || (!host.access && host.devices.contains(where: { host.allowsControl($0.id) })) {
            permissions
        }
        optionsPanel
        DisclosureGroup("Network & pairing", isExpanded: $details) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(host.devices) { device in
                    Text(host.deviceName(device.id) + " · " + L10n.format("Port %@", String(device.port))).monospaced()
                }
                ForEach(Array(Set(routes())).sorted(), id: \.self) { address in
                    Text((Invitation.tailAddress(address) ? "Tailscale  " : L10n.text("Local") + "  ") + address)
                        .monospaced().textSelection(.enabled)
                }
                Text("Locking this Mac ends the session.").foregroundStyle(TiltInk.note)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
        }.tiltPanel()
    }
    var permissions: some View {
        VStack(spacing: 16) {
            permission("Screen recording", "Required to see this Mac. Audio starts off.", host.screen) {
                if !CGRequestScreenCaptureAccess() { privacy("ScreenCapture") }
                host.check()
            }
            Divider()
            permission(
                "Accessibility", "Enables typing and clicking. You can stay in view-only mode.", host.access
            ) { privacy("Accessibility") }
            if !host.access {
                Text("If Tilt Mac isn’t listed, use + in Accessibility to add this app.").font(.caption)
                    .foregroundStyle(TiltInk.note)
            }
            if host.saved == nil { controlOption }
        }.tiltPanel()
    }
    var controlOption: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Allow remote control", isOn: $host.newDeviceControl).toggleStyle(.switch)
            if host.newDeviceControl && !host.access {
                Text("View only until you grant Accessibility access.").font(.callout).foregroundStyle(TiltInk.note)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var optionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Kicker("All trusted devices")
            Toggle("Share window titles and allow window selection", isOn: $host.allowWindows)
            Text(host.allowWindows
                ? L10n.text("Devices see window titles. Selecting a window limits the picture only. Shortcuts and clicks can affect other apps.")
                : L10n.text("Devices list displays only. Everything visible on a shared display can be seen."))
                .font(.callout).foregroundStyle(TiltInk.note)
            Divider()
            Toggle("Allow devices to request audio", isOn: $host.allowAudio)
            Text("Includes other apps, even when viewing one window. The Mac’s speakers stay unchanged.").font(
                .callout
            ).foregroundStyle(TiltInk.note)
            Divider()
            Toggle("Keep Mac awake while sharing", isOn: $host.preventSleep)
            Text("Prevents idle system sleep. Screen lock and lid settings stay unchanged.").font(.callout)
                .foregroundStyle(TiltInk.note)
        }.toggleStyle(.switch).tiltPanel()
    }
    func permission(_ title: String, _ description: String, _ enabled: Bool, _ action: @escaping () -> Void)
        -> some View
    {
        HStack(spacing: 12) {
            Instruction(symbol: enabled ? "checkmark.circle.fill" : "circle", title: title, text: description)
            if !enabled { Button("Allow…", action: action) }
        }
    }
    func privacy(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + page) {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct TrustedDevice: View {
    @ObservedObject var host: Host
    let id: UUID
    @Local private var confirm = false
    @Local private var rename = false
    @Local private var nickname = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(host.deviceName(id), systemImage: host.activeID == id ? "record.circle.fill" : "checkmark.shield")
                    .font(.headline).lineLimit(1)
                if host.activeID == id { Text("Live").foregroundStyle(TiltInk.caution) }
                Spacer()
                Menu {
                    Button("Rename…") {
                        nickname = host.deviceName(id)
                        rename = true
                    }
                    Button("Forget device", role: .destructive) { confirm = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L10n.format("Manage %@", host.deviceName(id)))
                    .confirmationDialog(L10n.format("Revoke access for %@?", host.deviceName(id)), isPresented: $confirm) {
                        Button("Forget device", role: .destructive) { host.forget(id) }
                    }
                    .alert("Rename device", isPresented: $rename) {
                        TextField("Nickname", text: $nickname)
                        Button("Cancel", role: .cancel) {}
                        Button("Save") { host.rename(id, to: nickname) }
                    }
            }
            Toggle("Allow remote control", isOn: Binding(
                get: { host.allowsControl(id) }, set: { host.setControl($0, for: id) }
            )).toggleStyle(.switch)
            if host.allowsControl(id) && !host.access {
                Text("View only until you grant Accessibility access.").font(.callout).foregroundStyle(TiltInk.note)
            }
            if let issue = host.routeProblems[id] { Text(issue).foregroundStyle(TiltInk.caution) }
        }
    }
}
