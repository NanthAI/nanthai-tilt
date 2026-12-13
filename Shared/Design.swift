import SwiftUI

// Edge’s NanthPrimary on white. Scribe’s Brand.coral on Studio’s near-black surfaces.
// Reserve sky for live status and the desktop illustration.
enum TiltInk {
    static let night = Color(rgb: 0x0a0e14)
    // Keep controls dark while displaying a remote desktop in either system appearance.
    private static let baseRGB: UInt32 = 0x080b10
    private static let panelRGB: UInt32 = 0x111620
    static let base = Color(rgb: baseRGB)
    static let deck = Color(rgb: 0x0d1118)
    static let panel = Color(rgb: panelRGB)
    static let raised = Color(rgb: 0x171e2b)
    static let paper = Color(rgb: 0xf2f4f7)
    static let sky = Color(rgb: 0x1ec8ff)
    static let amber = Color(rgb: 0xffc235)
    static let coral = Color(rgb: 0xff7a59)
    static let orange = Color(rgb: 0xff6b3d)
    static let action = Color(day: 0xff6b3d, night: 0xff7a59)
    static let canvas = Color(day: 0xffffff, night: baseRGB)
    static let surface = Color(day: 0xf2f2f2, night: panelRGB)
    static let text = Color(day: 0x0a0e14, night: 0xf2f4f7)
    static let note = Color(day: 0x545961, night: 0xb2c4d6)
    // The saturated fills need a darker companion for small text on light grey.
    static let link = Color(day: 0xb33617, night: 0xff7a59)
    static let caution = Color(day: 0xaa1828, night: 0xff8a80)
    static let line = text.opacity(0.13)
}
extension Color {
    fileprivate init(rgb: UInt32) {
        self.init(
            .sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
            blue: Double(rgb & 255) / 255)
    }
    fileprivate init(day: UInt32, night: UInt32) {
        #if os(macOS)
            self.init(
                nsColor: NSColor(name: nil) { appearance in
                    NSColor(
                        Color(rgb: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day))
                })
        #else
            self.init(
                uiColor: UIColor { traits in
                    UIColor(Color(rgb: traits.userInterfaceStyle == .dark ? night : day))
                })
        #endif
    }
}
struct TiltAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var destructive = false
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(compact ? .subheadline : .body, design: .monospaced, weight: .bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(destructive ? TiltInk.caution : TiltInk.night)
            .padding(.horizontal, 16).padding(.vertical, compact ? 9 : 14)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 36 : 52)
            .background(
                destructive ? TiltInk.caution.opacity(0.06) : TiltInk.action,
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay {
                if destructive { RoundedRectangle(cornerRadius: 14).strokeBorder(TiltInk.caution.opacity(0.6)) }
            }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
            .contentShape(Rectangle())
    }
}
struct Kicker: View {
    let label: String
    init(_ label: String) { self.label = label }
    var body: some View {
        Text(label.uppercased()).font(.system(.caption, design: .monospaced, weight: .bold)).tracking(1.3)
            .foregroundStyle(TiltInk.link)
    }
}
struct TiltHeading: View {
    let title: String
    let copy: String
    init(_ title: String, _ copy: String) {
        self.title = title
        self.copy = copy
    }
    var body: some View {
        VStack(spacing: 12) {
            Text(title).font(.system(.title, design: .monospaced, weight: .bold)).foregroundStyle(TiltInk.text)
                .accessibilityAddTraits(.isHeader)
            Text(copy).font(.body).lineSpacing(3).foregroundStyle(TiltInk.note)
        }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}
struct Instruction: View {
    var symbol: String
    var title: String
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 32, height: 26).foregroundStyle(TiltInk.action)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(TiltInk.text)
                Text(text).font(.subheadline).foregroundStyle(TiltInk.note).lineSpacing(2)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}
extension View {
    func tiltPanel(_ spacing: CGFloat = 16) -> some View {
        padding(spacing).background(TiltInk.surface, in: RoundedRectangle(cornerRadius: 12))
    }
    func tiltLink() -> some View {
        buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(TiltInk.link)
            .frame(minHeight: 44)
    }
}
struct Steps: View {
    var index: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { step in
                Capsule().fill(step <= index ? TiltInk.action : TiltInk.line).frame(
                    width: step == index ? 32 : 14, height: 5)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Step \(index) of 3")
    }
}

struct PracticeState: Equatable {
    var position = CGPoint(x: 0.32, y: 0.69)
    var clicked = false
    var moved = false
    mutating func slide(_ offset: CGSize, from origin: CGPoint, within size: CGSize) {
        guard size.width > 0 && size.height > 0 else { return }
        moved = true
        position.x = min(0.91, max(0.05, origin.x + offset.width / size.width))
        position.y = min(0.83, max(0.18, origin.y + offset.height / size.height))
    }
    mutating func click() { clicked = true }
}

// A local first interaction. There is no connection or event sink in this view.
struct MiniDesk: View {
    var state: PracticeState
    var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Local private var entered = false
    var body: some View {
        ZStack {
            TiltContours().opacity(0.82)
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let card = CGRect(x: w * 0.117, y: h * 0.175, width: w * 0.46, height: h * 0.57)
                ctx.fill(Path(roundedRect: card, cornerRadius: 10), with: .color(TiltInk.night.opacity(0.95)))
                for (i, color) in [TiltInk.coral, TiltInk.amber, TiltInk.sky].enumerated() {
                    ctx.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: w * (0.158 + CGFloat(i) * 0.035), y: h * 0.25, width: w * 0.018,
                                height: w * 0.018)), with: .color(color))
                }
                for (i, length) in [0.236, 0.33, 0.173].enumerated() {
                    let r = CGRect(
                        x: w * 0.165, y: h * (0.395 + CGFloat(i) * 0.095), width: w * length, height: h * 0.032)
                    ctx.fill(
                        Path(roundedRect: r, cornerRadius: 3),
                        with: .color([TiltInk.coral, TiltInk.paper.opacity(0.77), TiltInk.amber][i]))
                }
            }
            GeometryReader { g in
                let pt = CGPoint(x: g.size.width * state.position.x, y: g.size.height * state.position.y)
                Image(systemName: state.clicked ? "checkmark.circle.fill" : "cursorarrow")
                    .symbolRenderingMode(.palette).foregroundStyle(
                        state.clicked ? TiltInk.amber : .white, TiltInk.deck
                    )
                    .font(.system(size: 31, weight: .bold)).shadow(color: .black.opacity(0.6), radius: 3)
                    .position(pt)
            }
        }
        .background(
            LinearGradient(
                colors: [TiltInk.raised, TiltInk.panel], startPoint: .topLeading, endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5))
        .aspectRatio(1.88, contentMode: .fit)
        .rotation3DEffect(
            .degrees(entered || reduce || !animate ? 0 : -68), axis: (x: 1, y: 0, z: 0), anchor: .bottom
        )
        .onAppear { withAnimation(reduce ? nil : .easeOut(duration: 0.52)) { entered = true } }
        .accessibilityHidden(true)
    }
}
struct PracticePad: View {
    @Binding var state: PracticeState
    @Local private var origin: CGPoint?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(TiltInk.surface)
            TiltContours().opacity(0.12).clipShape(RoundedRectangle(cornerRadius: 14))
            RoundedRectangle(cornerRadius: 14).strokeBorder(TiltInk.line)
            VStack(spacing: 9) {
                Image(systemName: state.clicked ? "checkmark.circle.fill" : "hand.draw")
                    .font(.title2).foregroundStyle(TiltInk.action)
                Text(
                    state.clicked
                        ? "Click registered"
                        : state.moved ? "Now tap to click" : "Slide here to move the pointer"
                )
                .font(.system(.subheadline, design: .monospaced, weight: .medium))
                .foregroundStyle(TiltInk.text).multilineTextAlignment(.center)
            }.padding(10)
            GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4).onChanged { v in
                            if origin == nil { origin = state.position }
                            state.slide(v.translation, from: origin ?? state.position, within: g.size)
                        }.onEnded { _ in origin = nil }.exclusively(
                            before: TapGesture().onEnded { state.click() }))
            }
        }.frame(minHeight: 105)
            .accessibilityElement(children: .ignore).accessibilityLabel(
                state.clicked ? "Practice click registered" : "Practice trackpad. Double tap to click."
            )
            .accessibilityAddTraits(.isButton).accessibilityAction { state.click() }
    }
}

struct WelcomeCopy: View {
    let done: Bool
    let begin: () -> Void
    var body: some View {
        VStack(spacing: 20) {
            TiltHeading(
                done ? "You’ve got it." : "Your Mac, right here.",
                done
                    ? "That was a practice click. Pair your Mac to pick up where you left off."
                    : "See your Mac above the fold. Use the space below to point, type or dictate.")
            Button("Set up my Mac", systemImage: "arrow.right", action: begin).buttonStyle(TiltAction())
        }
    }
}

struct PrepareMac: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Instruction(
                symbol: "macwindow", title: "Open Tilt Mac",
                text: "Use the companion app on the Mac you want to control. Keep it awake and unlocked.")
            Instruction(
                symbol: "display", title: "Choose what to share",
                text:
                    "Allow screen recording to see your desktop. Allow Accessibility if you want to type and click."
            )
            Instruction(
                symbol: "qrcode", title: "Choose Pair Duo",
                text: "A private code appears for two minutes. Keep this window open.")
        }.tiltPanel(20)
    }
}

struct RemoteAccessGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Instruction(
                symbol: "point.3.connected.trianglepath.dotted", title: "Connect both devices",
                text:
                    "Sign in to the same Tailscale network on this Duo and your Mac. Already connected? You’re ready for the next step."
            )
            Instruction(
                symbol: "moon.zzz", title: "Check the Mac",
                text:
                    "Leave Tilt Mac sharing. A locked or sleeping Mac can’t be controlled. Keep your usual lock settings and a backup way to connect."
            )
            Instruction(
                symbol: "antenna.radiowaves.left.and.right", title: "Test another network",
                text:
                    "Switch the Duo to mobile data or another Wi-Fi network. Connect to each Mac and try typing in a blank document."
            )
        }.tiltPanel(20)
    }
}

struct ModeBar: View {
    let deck: Deck
    let select: (Deck) -> Void
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Deck.allCases, id: \.self) { mode in
                Button {
                    select(mode)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) {
                            Image(systemName: mode.icon)
                            Text(mode.rawValue)
                        }.fixedSize()
                        Text(mode.rawValue).fixedSize()
                        Image(systemName: mode.icon)
                    }.font(.subheadline.weight(.semibold)).padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(deck == mode ? TiltInk.night : TiltInk.note)
                        .background(
                            deck == mode ? TiltInk.coral : .clear, in: RoundedRectangle(cornerRadius: 11)
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(mode.rawValue)
                    .accessibilityAddTraits(deck == mode ? .isSelected : [])
            }
        }.padding(3).background(TiltInk.base, in: RoundedRectangle(cornerRadius: 14))
    }
}
struct CapStyle: ButtonStyle {
    var active: Bool
    func makeBody(configuration: Configuration) -> some View {
        let down = active || configuration.isPressed
        configuration.label.foregroundStyle(down ? TiltInk.night : TiltInk.paper)
            .background(
                down ? (active ? TiltInk.amber : TiltInk.coral) : TiltInk.raised,
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(TiltInk.paper.opacity(0.07)))
    }
}
// The same sloping contours run through the demo desktop, hardware and touch surfaces.
// Keep the live video free of decoration. No per-frame work while the pad is idle.
struct TiltContours: View {
    var active = false
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for n in 0..<18 {
                let t = CGFloat(n) / 17
                var curve = Path()
                curve.move(to: CGPoint(x: -1, y: h * (0.16 + 0.96 * t)))
                curve.addCurve(to: CGPoint(x: w + 1, y: h * (-0.14 + 0.94 * t)),
                    control1: CGPoint(x: w * 0.35, y: h * (1.16 + t * 0.35)),
                    control2: CGPoint(x: w * 0.68, y: h * (-0.56 + t * 0.46)))
                context.stroke(curve, with: .color(active ? TiltInk.amber : TiltInk.coral), lineWidth: n == 8 ? 2 : 0.8)
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct MacPortrait: View {
    let name: String
    var size: CGFloat = 66
    var body: some View {
        let book = name.localizedCaseInsensitiveContains("book")
        let mini = name.localizedCaseInsensitiveContains("mini")
        ZStack {
            if mini {
                // Recessed lower shell, top plate and front status light.
                RoundedRectangle(cornerRadius: 12).fill(TiltInk.raised)
                    .frame(width: 51, height: 39).offset(y: 6)
                RoundedRectangle(cornerRadius: 12).fill(TiltInk.panel)
                    .overlay(TiltContours().opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(TiltInk.coral, lineWidth: 2))
                    .frame(width: 51, height: 36).offset(y: -1)
                HStack(spacing: 3) {
                    ForEach(0..<2, id: \.self) { _ in Capsule().fill(TiltInk.paper.opacity(0.65)).frame(width: 6, height: 2) }
                    Spacer()
                    Circle().fill(TiltInk.paper).frame(width: 3)
                }.frame(width: 35).offset(y: 21)
            } else {
                if !book {
                    Rectangle().fill(TiltInk.coral).frame(width: 5, height: 9).offset(y: 18)
                }
                TiltContours().opacity(0.86).background(TiltInk.night)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(TiltInk.coral, lineWidth: 2.5))
                    .frame(width: book ? 47 : 54, height: 33).offset(y: book ? -1 : -4)
                Capsule().fill(TiltInk.paper).frame(width: book ? 60 : 25, height: 3.5).offset(y: book ? 19 : 22)
            }
        }.frame(width: 66, height: 60)
            .scaleEffect(size / 66).frame(width: size, height: size * 60 / 66)
            .background(TiltInk.night, in: RoundedRectangle(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }
}

struct MacShelfHeading: View {
    var count: Int
    var nearby: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Your Macs").font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 7) {
                Image(systemName: nearby > 0 ? "dot.radiowaves.left.and.right" : "network")
                    .foregroundStyle(TiltInk.link).accessibilityHidden(true)
                Text("\(nearby) nearby · \(count) paired").monospacedDigit()
            }.font(.subheadline).foregroundStyle(TiltInk.note)
        }
    }
}

struct ConnectionArtwork: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Local private var sent = false
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "iphone").font(.system(size: 36, weight: .medium)).foregroundStyle(TiltInk.text)
            Capsule().fill(TiltInk.line).frame(width: 84, height: 2)
                .overlay {
                    Capsule().fill(TiltInk.action).frame(width: 20, height: 5)
                        .offset(x: reduce ? 0 : sent ? 32 : -32)
                }
            MacPortrait(name: name)
        }
        .onAppear {
            if !reduce { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { sent = true } }
        }
        .accessibilityHidden(true)
    }
}

struct PadSurface: View {
    let compact: Bool
    let drag: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: compact ? 12 : 19).fill(TiltInk.panel)
            if !compact {
                TiltContours(active: drag).opacity(drag ? 0.45 : 0.32)
                    .mask(LinearGradient(colors: [.white, .clear, .clear, .white],
                        startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 19))
            }
            RoundedRectangle(cornerRadius: compact ? 12 : 19).strokeBorder(
                drag ? TiltInk.amber : TiltInk.line, lineWidth: drag ? 2 : 1)
            if compact {
                Label("Slide to move  ·  Tap to expand", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.footnote.weight(.medium)).foregroundStyle(TiltInk.note)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: drag ? "hand.draw.fill" : "hand.draw").font(.title2).foregroundStyle(
                        drag ? TiltInk.amber : TiltInk.coral)
                    Text(drag ? "Drag, then lift to release" : "Tap to click").font(
                        .system(.callout, design: .monospaced, weight: .semibold))
                    if !drag {
                        Text("Slide two fingers to scroll · Tap with two to right-click").font(.footnote).foregroundStyle(
                            TiltInk.note)
                    }
                }.multilineTextAlignment(.center).padding(.bottom, 36)
            }
        }.accessibilityHidden(true)
    }
}

struct MacLabel: View {
    let name: String
    let detail: String
    let result: String?
    let confirmed: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    private var largeType: Bool { typeSize.isAccessibilitySize }
    var body: some View {
        HStack(spacing: 14) {
            if !largeType { MacPortrait(name: name) }
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.headline).foregroundStyle(TiltInk.text).fixedSize(horizontal: false, vertical: true)
                Text(detail).foregroundStyle(TiltInk.note).font(.subheadline)
                if let result {
                    Text("Tailscale · " + result).font(.caption).foregroundStyle(
                        confirmed ? TiltInk.link : TiltInk.note)
                }
            }
            Spacer(minLength: 0)
            if !largeType {
                Image(systemName: "arrow.up.right").font(.subheadline.bold()).foregroundStyle(TiltInk.link)
                    .accessibilityHidden(true)
            }
        }.contentShape(Rectangle())
    }
}

struct CheckCode: View {
    let code: String
    let mac: String
    var body: some View {
        VStack(spacing: 22) {
            Steps(index: 3)
            Text(code).font(.system(size: 48, weight: .bold, design: .monospaced)).tracking(6)
                .minimumScaleFactor(0.6).lineLimit(1).accessibilityLabel(
                    code.map(String.init).joined(separator: " ")
                ).tiltPanel(22)
            TiltHeading(
                "Do the numbers match?",
                "Compare these six digits with the ones on \(mac).")

        }
    }
}
struct ApprovalHint: View {
    var body: some View {
        Instruction(
            symbol: "checkmark.shield", title: "Approve on your Mac",
            text:
                "If the digits match, choose Approve Duo. If they differ, cancel here and create a fresh code."
        ).tiltPanel()

    }
}
