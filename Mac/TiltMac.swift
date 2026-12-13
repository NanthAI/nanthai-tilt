import SwiftUI

@main struct TiltMac: App {
    @StateObject var host = Host()
    @Environment(\.openWindow) var openWindow
    var body: some Scene {
        Window("Tilt for Mac", id: "settings") { Setup(host: host) }
            .windowResizability(.contentSize)
        MenuBarExtra("Tilt", systemImage: host.live ? "rectangle.connected.to.line.below" : "macbook") {
            Text(host.status)
            Button("Show Tilt") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            if host.online || host.live { Button("Stop sharing") { host.stop() } }
            Button("Quit Tilt") {
                host.stop()
                NSApp.terminate(nil)
            }.keyboardShortcut("q")
        }
    }
}
struct Setup: View {
    @ObservedObject var host: Host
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
                                        copy(invitation)
                                    }
                                    Text("Keep the code and invitation private.").font(.callout)
                                        .foregroundStyle(TiltInk.note)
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
                        }
                        if !host.screen || (host.control && !host.access) { permissions }
                        optionsPanel
                        DisclosureGroup("Network & pairing", isExpanded: $details) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Port " + String(pairing.port)).monospaced()
                                ForEach(Array(Set(routes())).sorted(), id: \.self) { address in
                                    Text(
                                        (Invitation.tailAddress(address) ? "Tailscale  " : "Local  ") + address
                                    ).monospaced().textSelection(.enabled)
                                }
                                Text(
                                    "For away access, run Test via Tailscale on your Duo before leaving. Locking this Mac ends the session."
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
                        Button("Approve Duo") { host.approve() }.buttonStyle(TiltAction(compact: true))
                    }
                } else {
                    Button("Check access", systemImage: "arrow.clockwise") { host.check() }
                    Spacer()
                    if host.live || host.online {
                        Button("Stop sharing") { host.stop() }.buttonStyle(
                            TiltAction(destructive: true, compact: true))
                    } else {
                        Button(host.saved == nil ? "Pair Duo" : "Start sharing") { host.start() }
                            .buttonStyle(TiltAction(compact: true)).disabled(!host.screen || host.committing)
                    }
                }
            }.padding(20)
        }.frame(minWidth: 540, idealWidth: 560, maxWidth: 680, minHeight: 500, idealHeight: 570, maxHeight: 780)
            .background(TiltInk.canvas).foregroundStyle(TiltInk.text).tint(TiltInk.link)
            .onChange(of: host.invitation?.id) { _, _ in copied = false }
            .onChange(of: phase) { _, value in if value == .active { host.check() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
                _ in host.stop()
            }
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
            } else if host.saved == nil {
                Toggle("Allow remote control", isOn: $host.control).toggleStyle(.switch).frame(
                    maxWidth: .infinity, alignment: .leading)
            }
        }.tiltPanel()
    }
    var optionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if host.access { Toggle("Allow remote control", isOn: $host.control) }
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
    func copy(_ invitation: Invitation) {
        let paste = NSPasteboard.general
        paste.clearContents()
        copied = paste.setString(invitation.text, forType: .string)
        let count = paste.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(host.seconds)) {
            if paste.changeCount == count { paste.clearContents() }
        }
    }
}
