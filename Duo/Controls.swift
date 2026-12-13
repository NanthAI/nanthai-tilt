import SwiftUI
import UIKit

struct TouchPad: UIViewRepresentable {
    let client: Client
    let compact: Bool
    var display: CGSize? = nil
    var checkField = false

    func makeUIView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        surface.isMultipleTouchEnabled = true
        surface.client = client
        surface.stamp = client.gestures
        surface.compact = compact
        surface.display = display
        surface.checkField = checkField
        return surface
    }
    func updateUIView(_ surface: Surface, context: Context) {
        surface.display = display
        surface.checkField = checkField
    }

    final class Surface: UIView {
        weak var client: Client?
        var stamp = UUID()
        var compact = false
        var display: CGSize?
        var checkField = false
        private var fingers = Set<UITouch>()
        private var contacts: [UITouch: CAShapeLayer] = [:]

        // A ring around each fingertip confirms contact.
        // Follow UIKit's existing events without adding recognizers or publishing finger positions.
        private func showContacts(_ touches: Set<UITouch>) {
            guard display == nil, !compact, fingers.count <= 2, let client, client.canInput else {
                clearContacts()
                return
            }
            clipsToBounds = true
            layer.cornerRadius = 19
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for touch in touches {
                let ring: CAShapeLayer
                if let existing = contacts[touch] {
                    ring = existing
                } else {
                    guard contacts.count < 2 else { continue }
                    ring = CAShapeLayer()
                    ring.path = CGPath(ellipseIn: CGRect(x: -32, y: -32, width: 64, height: 64), transform: nil)
                    ring.lineWidth = 1.5
                    layer.addSublayer(ring)
                    contacts[touch] = ring
                }
                let ink = UIColor(client.drag ? TiltInk.amber : TiltInk.coral)
                ring.strokeColor = ink.withAlphaComponent(0.72).cgColor
                ring.fillColor = ink.withAlphaComponent(0.09).cgColor
                ring.position = touch.location(in: self)
            }
        }
        private func clearContacts() {
            for ring in contacts.values { ring.removeFromSuperlayer() }
            contacts.removeAll()
        }
        private func resetTouches() {
            clearContacts()
            fingers.removeAll()
            motion = TrackpadMotion()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window == nil else { return }
            let interrupted = !fingers.isEmpty
            resetTouches()
            if interrupted {
                DispatchQueue.main.async { [weak client, stamp] in
                    guard let client, client.gestures == stamp else { return }
                    client.cancelGesture()
                }
            }
        }
        private var motion = TrackpadMotion()
        private var positions: [CGPoint] { fingers.map { $0.location(in: self) } }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let c = client, c.gestures == stamp else { return }
            // UIKit can retire a contact while the surface is being replaced.
            // Never count an ended or missing contact as the second finger.
            if !fingers.isEmpty, let live = event?.touches(for: self),
               !fingers.allSatisfy({ live.contains($0) && $0.phase != .ended && $0.phase != .cancelled }) {
                resetTouches()
                c.cancelGesture()
                return
            }
            fingers.formUnion(touches)
            if c.drag && fingers.count > 1 {
                c.cancelGesture()
                return
            }
            showContacts(touches)
            motion.begin(positions, at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            processMotion(event)
            showContacts(touches)
        }
        private func processMotion(_ event: UIEvent?) {
            guard let c = client, c.gestures == stamp, !c.lagging else { return }
            let t = event?.timestamp ?? ProcessInfo.processInfo.systemUptime
            for effect in motion.move(positions, at: t, dragging: c.drag, viewOnly: !c.interactive) {
                apply(effect, to: c)
            }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let c = client, c.gestures == stamp else { return }
            // A fast flick may arrive with its last displacement only at lift.
            processMotion(event)
            for touch in touches { contacts.removeValue(forKey: touch)?.removeFromSuperlayer() }
            fingers.subtract(touches)
            let t = event?.timestamp ?? ProcessInfo.processInfo.systemUptime
            let effect = motion.end(remaining: fingers.count, at: t, fullScreen: display != nil && checkField)
            if c.drag {
                c.cancelGesture()
                return
            }
            if let effect { apply(effect, to: c) }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            resetTouches()
            if let c = client, c.gestures == stamp { c.cancelGesture() }
        }

        private func apply(_ effect: TrackpadMotion.Effect, to c: Client) {
            switch effect {
            case .startDrag:
                guard c.canInput else { return }
                c.send(.drag(true))
                if c.drag { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            case .input(let input): c.send(input, checkField: checkField && input == .click(false))
            case .tap(let p):
                if compact {
                    c.expanded = true
                    c.cancelGesture()
                } else if let display {
                    if let input = c.view.hit(p, in: bounds.size, content: display) {
                        c.send(input, checkField: checkField)
                    } else {
                        c.dismissKeyboard()
                    }
                } else {
                    c.send(.click(false))
                }
            case .pan(let d):
                if let display { c.view.pan(d, in: bounds.size, content: display) }
            case .zoom(let factor, let from, let to):
                if let display {
                    c.view.pinch(factor, from: from, to: to, in: bounds.size, content: display)
                } else if let image = c.picture.image, c.displayArea != .zero {
                    // Pinches on the separate pad start at the centre of the picture.
                    let centre = CGPoint(x: c.displayArea.width / 2, y: c.displayArea.height / 2)
                    let next = CGPoint(x: centre.x + to.x - from.x, y: centre.y + to.y - from.y)
                    c.view.pinch(
                        factor, from: centre, to: next, in: c.displayArea,
                        content: CGSize(width: image.width, height: image.height))
                } else {
                    c.view.scale(factor)
                }
            }
        }
    }
}

struct Composer: View {
    @ObservedObject var c: Client
    let target: DraftTarget
    @FocusState private var writing: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Kicker(verbatim: target.name)
                Text(c.current?.id == target.id
                     ? L10n.text("Type here or tap the microphone on the Apple keyboard. Review your text before inserting it on the Mac.")
                     : L10n.text("Your session paused. Finish your draft here, then reconnect to this Mac and open Write."))
                    .font(.callout).foregroundStyle(.secondary)
                TextEditor(text: Binding(
                    get: { c.draftText(for: target.id) },
                    set: { c.editDraft($0, for: target.id) }
                ))
                    .autocorrectionDisabled(false).focused($writing).font(.body).scrollContentBackground(.hidden)
                    .padding(12).background(TiltInk.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Local draft")
            }.padding().background(TiltInk.canvas).navigationTitle("Draft on iPhone")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .onAppear { writing = true }
                .onChange(of: phase) { _, next in if next == .active { writing = true } }
        }
        .overlay { if phase != .active { TiltInk.canvas.ignoresSafeArea() } }
    }
}
