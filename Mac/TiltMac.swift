import Combine
import SwiftUI
import UserNotifications

@main struct TiltMac: App {
    @StateObject private var host: Host
    @Environment(\.openWindow) private var openWindow
    private let clipboard: InvitationClipboard
    private let alerts: SessionAlerts

    init() {
        let host = Host()
        _host = StateObject(wrappedValue: host)
        clipboard = InvitationClipboard(
            board: .general, invitations: host.$invitation.map { $0?.id }.eraseToAnyPublisher())
        alerts = SessionAlerts(host: host)
    }

    private var mode: String { host.control && host.access ? "Remote control" : "View only" }
    private var icon: MenuMark {
        if host.live { return host.control && host.access ? .control : .view }
        return host.online ? .ready : .idle
    }

    var body: some Scene {
        Window("Tilt for Mac", id: "settings") { Setup(host: host, clipboard: clipboard) }
            .windowResizability(.contentSize)
        MenuBarExtra {
            Text(host.live ? "Duo connected · " + mode : host.status)
            if !host.live { Text(mode) }
            Button("Show Tilt") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            if host.online || host.live { Button("Stop sharing") { host.stop() } }
            Button("Quit Tilt") {
                host.stop()
                NSApp.terminate(nil)
            }.keyboardShortcut("q")
        } label: {
            Image(nsImage: icon.image)
                .accessibilityLabel(host.live ? "Tilt connected · " + mode : "Tilt · " + host.status)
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
        host.$live.removeDuplicates().filter { $0 }.sink { _ in
            let content = UNMutableNotificationContent()
            content.title = "Duo connected"
            content.body = "Open Tilt on this Mac to review access or stop sharing."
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
    @Local private var confirm = false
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
                            MacApproval(code: code, seconds: host.seconds, control: host.control && host.access)
                        } else {
                            HStack(spacing: 22) {
                                if let image = PairCode.qr(invitation.text) {
                                    Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(
                                        width: 218, height: 218
                                    ).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
                                }
                                VStack(alignment: .leading, spacing: 14) {
                                    Text("Scan on Duo").font(
                                        .system(.title2, design: .monospaced, weight: .bold))
                                    Text("Open Tilt and choose I have a pairing code, then Open camera.")
                                        .fixedSize(horizontal: false, vertical: true)
                                    Label("Expires in \(host.seconds)s", systemImage: "timer").monospacedDigit()
                                        .foregroundStyle(TiltInk.link)
                                    Button(copied ? "Copied" : "Copy invitation", systemImage: "doc.on.doc") {
                                        copied = clipboard.copy(invitation.text, id: invitation.id, seconds: host.seconds)
                                    }
                                    Text("Keep this private. Universal Clipboard won’t transfer the invitation.")
                                        .font(.callout).foregroundStyle(TiltInk.note)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Text("Next, compare the number on both screens.").foregroundStyle(TiltInk.note)
                        }
                    } else if let pairing = host.saved {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(
                                host.live ? "Duo connected" : host.online ? "Ready for your Duo" : "Duo paired"
                            )
                            .font(.system(.title, design: .monospaced, weight: .bold))
                            Text(host.status).foregroundStyle(TiltInk.note).textSelection(.enabled)
                            Label(
                                host.control && host.access ? "Remote control allowed" : "View only",
                                systemImage: host.control && host.access ? "cursorarrow.rays" : "eye"
                            ).font(.headline)
                            if let date = host.lastConnected {
                                Text("Last connected \(date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.callout).foregroundStyle(TiltInk.note)
                            }
                        }
                        if !host.screen || (host.control && !host.access) { permissions }
                        optionsPanel
                        DisclosureGroup("Network & pairing", isExpanded: $details) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Saved port " + String(pairing.port)).monospaced()
                                ForEach(Array(Set(routes())).sorted(), id: \.self) { address in
                                    Text(
                                        (Invitation.tailAddress(address) ? "Tailscale  " : "Local  ") + address
                                    ).monospaced().textSelection(.enabled)
                                }
                                Text(
                                    "To check remote access, choose Test via Tailscale on your Duo. Locking this Mac ends the session."
                                ).foregroundStyle(TiltInk.note)
                                Button("Forget Duo", role: .destructive) { confirm = true }
                                    .confirmationDialog(
                                        "Stop sharing and revoke this Duo’s access?", isPresented: $confirm
                                    ) {
                                        Button("Forget Duo", role: .destructive) { host.forget() }
                                    }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                        }.tiltPanel()
                    } else {
                        Text("Set up this Mac").font(.system(.title, design: .monospaced, weight: .bold))
                        Text(
                            "Keep Tilt open on the same network as your Duo. Only a device you approve can connect."
                        ).foregroundStyle(TiltInk.note)
                        permissions
                        if !host.screen {
                            Text(
                                "After granting access, reopen Tilt Mac if prompted. You can also check access again here."
                            ).foregroundStyle(TiltInk.note)
                        }
                        if host.status != "Sharing is off" { Text(host.status).foregroundStyle(TiltInk.link) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            Divider()
            HStack(spacing: 16) {
                if host.invitation != nil {
                    Button(host.approval == nil ? "Cancel pairing" : "Decline") { host.stop() }
                    Spacer()
                    if host.approval != nil {
                        Button("Approve Duo") {
                            clipboard.clear()
                            host.approve()
                        }.buttonStyle(TiltAction(compact: true))
                    }
                } else {
                    Button("Check access", systemImage: "arrow.clockwise") { host.check() }
                    Spacer()
                    if host.live || host.online {
                        Button("Stop sharing") { host.stop() }.buttonStyle(
                            TiltAction(destructive: true, compact: true))
                    } else {
                        Button(host.saved == nil ? "Pair Duo" : "Start sharing") {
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
            Toggle("Allow remote control", isOn: $host.control).toggleStyle(.switch)
            if host.control && !host.access {
                Text("View only until you grant Accessibility access.").font(.callout).foregroundStyle(TiltInk.note)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var optionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            controlOption
            Toggle("Share window titles and allow window selection", isOn: $host.allowWindows)
            Text(host.allowWindows
                ? "Duo sees window titles. Selecting a window limits the picture only. Shortcuts and clicks can affect other apps."
                : "Duo lists displays only. Everything visible on a shared display can be seen.")
                .font(.callout).foregroundStyle(TiltInk.note)
            Divider()
            Toggle("Allow Duo to request audio", isOn: $host.allowAudio)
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
