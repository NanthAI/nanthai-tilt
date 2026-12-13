import AppKit
import ServiceManagement
import SwiftUI

/// The menu bar owns the lifetime of the host, even with every window closed.
final class TiltAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct StartupOptions: View {
    @Local private var status = SMAppService.mainApp.status
    @Local private var problem: String?
    @AppStorage("shareOnLaunch") private var shareOnLaunch = false
    let paired: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Kicker("Startup")
            Toggle("Open Tilt at login", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: configure))
            if status == .requiresApproval {
                Button("Approve Tilt in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let problem { Text(problem).foregroundStyle(TiltInk.caution) }
            if paired {
                Toggle("Start sharing when Tilt opens", isOn: $shareOnLaunch)
                Text("Only your trusted devices can connect. Closing this window keeps Tilt in the menu bar. Choose Stop sharing or Quit Tilt there to disconnect.")
                    .font(.callout).foregroundStyle(TiltInk.note)
            }
        }
        .toggleStyle(.switch).tiltPanel()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func configure(_ enabled: Bool) {
        problem = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = L10n.format("Couldn’t change Login Items. %@", error.localizedDescription)
        }
        status = SMAppService.mainApp.status
    }
}
