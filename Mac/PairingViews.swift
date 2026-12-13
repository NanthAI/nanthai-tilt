import SwiftUI

struct MacHeader: View {
    var name: String
    var step: Int?
    var online: Bool = false
    var live: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: name.lowercased().contains("book") ? "laptopcomputer" : "macmini").font(
                    .largeTitle
                ).foregroundStyle(TiltInk.action)
                VStack(alignment: .leading, spacing: 4) {
                    Kicker("NanthAi  /  Tilt Mac")
                    Text(name).font(.system(.title2, design: .monospaced, weight: .bold)).lineLimit(1)
                }
                Spacer()
                if let step {
                    Steps(index: step)
                } else {
                    Label(
                        live ? "Live" : online ? "Ready" : "Off",
                        systemImage: live
                            ? "record.circle.fill" : online ? "checkmark.circle.fill" : "pause.circle"
                    ).foregroundStyle(live ? TiltInk.caution : TiltInk.link).font(.headline)
                }
            }.padding(22)
            Divider()
        }
    }
}

struct MacApproval: View {
    var code: String
    var seconds: Int
    var control: Bool
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.shield").font(.system(size: 52)).foregroundStyle(
                TiltInk.action)
            TiltHeading(
                "Check your Duo",
                "Only approve if these six digits match. Your Duo will be able to see this Mac"
                    + (control ? " and control it." : "."))
            Text(code).font(.system(size: 42, weight: .bold, design: .monospaced)).tracking(
                8
            )
            .accessibilityLabel(code.map(String.init).joined(separator: " ")).tiltPanel(22)
            Text("Expires in \(seconds)s").monospacedDigit().foregroundStyle(
                TiltInk.note)
        }.frame(maxWidth: .infinity)

    }
}
