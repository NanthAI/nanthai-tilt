import SwiftUI
import UIKit

struct TouchPad: UIViewRepresentable {
    let client: Client
    let compact: Bool
    func makeUIView(context: Context) -> UIView {
        let surface = UIView()
        surface.backgroundColor = .clear
        surface.isMultipleTouchEnabled = true
        let c = context.coordinator
        let tap = UITapGestureRecognizer(target: c, action: #selector(Driver.tap(_:)))
        let secondary = UITapGestureRecognizer(target: c, action: #selector(Driver.secondary))
        secondary.numberOfTouchesRequired = 2
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Driver.pan(_:)))
        pan.maximumNumberOfTouches = 2
        tap.require(toFail: pan)
        secondary.require(toFail: pan)
        [tap, secondary, pan].forEach { surface.addGestureRecognizer($0) }
        surface.accessibilityLabel = compact ? "Expand trackpad" : "Trackpad"
        return surface
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func makeCoordinator() -> Driver { Driver(client, compact) }
    final class Driver: NSObject {
        let c: Client
        let compact: Bool
        let stamp: UUID
        var scroll = false
        init(_ c: Client, _ compact: Bool) {
            self.c = c
            self.compact = compact
            self.stamp = c.gestures
        }
        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard stamp == c.gestures else { return }
            if compact {
                c.expanded = true
                c.cancelGesture()
            } else if c.drag {
                c.cancelGesture()
            } else {
                c.send(.click(false))
            }
        }
        @objc func secondary() {
            guard stamp == c.gestures else { return }
            if compact {
                c.expanded = true
                c.cancelGesture()
            } else {
                c.send(.click(true))
            }
        }
        @objc func pan(_ p: UIPanGestureRecognizer) {
            guard stamp == c.gestures else { return }
            if p.state == .cancelled || p.state == .failed {
                c.cancelGesture()
                return
            }
            if p.state == .began { scroll = false }
            if p.numberOfTouches >= 2 { scroll = true }
            let d = p.translation(in: p.view)
            p.setTranslation(.zero, in: p.view)
            if scroll {
                c.send(.scroll(d.x * 2, d.y * 2))
            } else {
                let speed = p.velocity(in: p.view)
                let gain = 1.1 + min(3, hypot(speed.x, speed.y) / 500)
                c.send(.move(d.x * gain, d.y * gain))
            }
            if p.state == .ended && c.drag { c.cancelGesture() }
        }
    }
}
struct Composer: View {
    @Binding var draft: String
    let name: String
    @FocusState private var writing: Bool
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Kicker(name)
                Text("Use the keyboard or dictate. Done keeps your draft here until you choose Insert.")
                    .font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $draft)
                    .focused($writing).font(.body).scrollContentBackground(.hidden)
                    .padding(12).background(TiltInk.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Local draft")
            }.padding().background(TiltInk.canvas).navigationTitle("Draft on Duo")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .onAppear { writing = true }
        }
    }
}
