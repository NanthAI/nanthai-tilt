import AppKit
import SwiftUI

@main struct Snapshots {
    @MainActor static func render<V: View>(
        _ name: String, _ width: CGFloat, inset: CGFloat = 26, scheme: ColorScheme = .dark,
        @ViewBuilder view: () -> V
    ) throws {
        let v = view().padding(inset).frame(width: width).background(TiltInk.canvas)
            .foregroundStyle(TiltInk.text).tint(TiltInk.link).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: v)
        renderer.scale = 2
        guard let cg = renderer.cgImage,
            let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: URL(fileURLWithPath: "Design/" + name + ".png"))
        print(name, cg.width, cg.height)
    }
    @MainActor static func main() throws {
        let _ = NSApplication.shared
        for scheme in [ColorScheme.dark, .light] {
            let suffix = scheme == .light ? "Light" : ""
            try render("Welcome" + suffix, 405, scheme: scheme) {
                VStack(spacing: 18) {
                    Kicker("NanthAi  /  Tilt")
                    MiniDesk(state: PracticeState(), animate: false)
                    PracticePad(state: .constant(PracticeState())).frame(height: 108)
                    WelcomeCopy(done: false) {}
                    Text("Practice stays on this Duo. No account needed.").font(.footnote).foregroundStyle(
                        TiltInk.note)
                    Text("I have a pairing code").tiltLink()
                }
            }
            try render("Prepare" + suffix, 405, scheme: scheme) {
                VStack(spacing: 20) {
                    Steps(index: 1)
                    Image(systemName: "macbook.and.iphone").font(.system(size: 56)).foregroundStyle(
                        TiltInk.action)
                    TiltHeading(
                        "Start on your Mac.",
                        "Connect both devices to the same Wi-Fi. You can set up access away from home later.")
                    PrepareMac()
                    Button("I can see the code") {}.buttonStyle(TiltAction())
                    Text("Where do I get Tilt Mac?").tiltLink()
                }
            }

            try render("Scan" + suffix, 405, scheme: scheme) {
                VStack(spacing: 20) {
                    Steps(index: 2)
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 64)).foregroundStyle(
                        TiltInk.action)
                    TiltHeading(
                        "Scan the Mac’s code",
                        "The camera reads the code. Local Network access lets Tilt reach your Mac.")
                    Button("Open camera", systemImage: "camera") {}.buttonStyle(TiltAction())
                    Text("Paste instead").tiltLink()
                    Text("Code expired? Cancel pairing on your Mac and choose Pair Duo again.").font(.footnote)
                        .foregroundStyle(TiltInk.note)
                    Text("Back to setup").tiltLink()
                }
            }
            try render("Check" + suffix, 405, scheme: scheme) {
                VStack(spacing: 22) {
                    CheckCode(code: "482109", mac: "Mac mini")
                    ApprovalHint()
                    Text("Cancel").tiltLink()
                }
            }
            try render("Mac" + suffix, 560, inset: 0, scheme: scheme) {
                VStack(spacing: 0) {
                    MacHeader(name: "Mac mini", step: 3)
                    MacApproval(code: "482109", seconds: 105, control: true).padding(22)
                    Divider()
                    HStack {
                        Button("Decline") {}.buttonStyle(.plain)
                        Spacer()
                        Button("Approve Duo") {}.buttonStyle(TiltAction(compact: true))
                    }.padding(20)
                }
            }
            try render("Macs" + suffix, 405, scheme: scheme) {
                VStack(alignment: .leading, spacing: 16) {
                    Kicker("NanthAi  /  Tilt")
                    Text("Your Macs").font(.system(.largeTitle, design: .monospaced, weight: .bold))
                    ForEach(["Mac mini", "MacBook Pro"], id: \.self) { name in
                        HStack(spacing: 10) {
                            MacLabel(
                                name: name, detail: name == "Mac mini" ? "Nearby" : "Paired",
                                result: name == "Mac mini" ? "Input confirmed" : nil, confirmed: true)
                            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                        }.tiltPanel()
                    }
                    Label("Pair another Mac", systemImage: "plus").tiltLink()
                    HStack {
                        Instruction(
                            symbol: "airplane", title: "Before you leave",
                            text: "Set up Tailscale and test each Mac on mobile data.")
                        Image(systemName: "chevron.right").foregroundStyle(TiltInk.note)
                    }.tiltPanel()
                }
            }
            try render("Travel" + suffix, 405, scheme: scheme) {
                VStack(alignment: .leading, spacing: 18) {
                    Kicker("Access away from home")
                    Text("Before you leave").font(.system(.title, design: .monospaced, weight: .bold))
                    TravelGuide()
                    Text("Tailscale setup guide ↗").foregroundStyle(TiltInk.link)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Mac mini").font(.headline)
                        Button("Test via Tailscale") {}.buttonStyle(TiltAction())
                    }.tiltPanel()
                }
            }
        }
        let client = Client(vault: Vault("render", memoryOnly: true), loopbackOnly: true)
        client.draft = "Please check the latest build and summarise any failures before making changes."
        for mode in Deck.allCases {
            client.change(mode)
            try render(mode.rawValue, 680) {
                VStack(spacing: 14) {
                    HStack {
                        Text("Mac mini").font(.system(.headline, design: .monospaced, weight: .bold))
                        Spacer()
                        Label("Mirror", systemImage: "display.2")
                    }
                    MiniDesk(state: PracticeState(), animate: false)
                    Rectangle().fill(TiltInk.night).frame(height: 12)
                    DeckPanel(c: client).frame(height: 354)
                }
            }
        }
    }
}
// Stand in for device-only input and audio. The controller remains disconnected.
struct TouchPad: View {
    let client: Client
    let compact: Bool
    var body: some View { Color.clear }
}
struct Composer: View {
    @Binding var draft: String
    var name: String
    var body: some View { EmptyView() }
}
final class Sound {
    func start() throws {}
    func stop() {}
    func enqueue(_ data: Data) {}
}
