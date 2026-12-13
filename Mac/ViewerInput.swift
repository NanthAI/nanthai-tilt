import AppKit
import SwiftUI

/// All coordinates are in points in a flipped AppKit view. Fit to the received
/// frame, including its encoder rounding, even when Retina scaling changes.
enum ViewerMapping {
    static func location(_ point: CGPoint, in size: CGSize, image: CGSize, clamp: Bool) -> CGPoint? {
        guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else { return nil }
        let r = Viewport().rect(size, image)
        guard clamp || r.contains(point) else { return nil }
        return CGPoint(
            x: min(1, max(0, (point.x - r.minX) / r.width)),
            y: min(1, max(0, (point.y - r.minY) / r.height)))
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> Set<Modifier> {
        var result = Set<Modifier>()
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.option) { result.insert(.option) }
        return result
    }

    private static let names = Dictionary(uniqueKeysWithValues: MacKeys.codes.map { ($1, $0) })

    // Let the viewer Mac own its app and window management. Those commands
    // remain available for the remote Mac in the viewer's keyboard menu.
    static func local(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.contains(.command) else { return false }
        return [12, 13, 4, 46, 48, 50, 49].contains(code) || (code == 3 && flags.contains(.control))
    }

    static func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags, characters: String?) -> Input? {
        guard !local(code, flags) else { return nil }
        // Send physical shortcuts (and dead keys) so the target Mac handles
        // them in its active input source. Ignore ambient modifier state.
        let mods = modifiers(flags)
        if let name = names[code] {
            if flags.contains(.capsLock), mods.isDisjoint(with: [.command, .control, .option]),
               name.count == 1, let characters, Input.insert(characters).valid {
                return .insert(characters)
            }
            return .key(name, mods)
        }
        guard mods.isDisjoint(with: [.command, .control]), let characters, Input.insert(characters).valid,
              !characters.unicodeScalars.contains(where: { (0xf700...0xf8ff).contains($0.value) })
        else { return nil }
        return .insert(characters)
    }
}

/// The remote image and hit surface occupy the same rectangle. Only a click
/// inside the live picture gives it keyboard focus. No global event taps.
struct ViewerInput: NSViewRepresentable {
    let client: Client
    let imageSize: CGSize
    let generation: UUID

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ surface: Surface, context: Context) {
        surface.client = client
        surface.imageSize = imageSize
        surface.updateGeneration(generation)
    }

    final class Surface: NSView {
        weak var client: Client?
        var imageSize: CGSize = .zero
        private var generation: UUID?
        private var clicks: Int?
        private var scrolling = false
        private var movement: (CGPoint, PointerPhase, Set<Modifier>)?
        private var timer: Timer?
        private var area: NSTrackingArea?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        func updateGeneration(_ value: UUID) {
            guard value != generation else { return }
            generation = value
            clear()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let tracking = NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                owner: self)
            addTrackingArea(tracking)
            area = tracking
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
                disarm()
            }
            super.viewWillMove(toWindow: newWindow)
            if let newWindow {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(disarm), name: NSWindow.didResignKeyNotification, object: newWindow)
            }
        }

        override func resignFirstResponder() -> Bool {
            disarm()
            return super.resignFirstResponder()
        }

        private func clear() {
            timer?.invalidate()
            timer = nil
            movement = nil
            clicks = nil
            scrolling = false
        }

        @objc private func disarm() {
            if (clicks != nil || scrolling), let client, generation == client.gestures {
                client.send(.release)
            }
            clear()
        }

        private var ready: Bool {
            guard let client, client.canInput, generation == client.gestures, window?.isKeyWindow == true else {
                return false
            }
            return true
        }

        private func normalized(_ event: NSEvent, clamp: Bool = false) -> CGPoint? {
            guard ready else { return nil }
            let point = convert(event.locationInWindow, from: nil)
            return ViewerMapping.location(point, in: bounds.size, image: imageSize, clamp: clamp)
        }

        private var precise: Bool { client?.source?.desktopPointer == true }

        private func sendPointer(_ point: CGPoint, _ phase: PointerPhase, _ modifiers: Set<Modifier>) {
            if precise {
                client?.send(.pointer(point.x, point.y, phase, modifiers, clicks ?? 1))
            } else if phase == .down || phase == .secondary {
                client?.send(.point(point.x, point.y, phase == .secondary))
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard let point = normalized(event) else {
                window?.makeFirstResponder(nil)
                return
            }
            window?.makeFirstResponder(self)
            disarm()
            let mods = ViewerMapping.modifiers(event.modifierFlags)
            if mods.contains(.control) {
                sendPointer(point, .secondary, mods.subtracting([.control]))
                return
            }
            clicks = min(3, max(1, event.clickCount))
            sendPointer(point, .down, mods)
        }

        override func rightMouseDown(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard let point = normalized(event) else { return }
            window?.makeFirstResponder(self)
            disarm()
            sendPointer(point, .secondary, ViewerMapping.modifiers(event.modifierFlags))
        }

        override func mouseUp(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard clicks != nil else { return }
            guard let point = normalized(event, clamp: true) else { disarm(); return }
            flushMovement()
            sendPointer(point, .up, ViewerMapping.modifiers(event.modifierFlags))
            clear()
        }

        override func mouseDragged(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard clicks != nil, let point = normalized(event, clamp: true) else { return }
            queueMove(point, .drag, ViewerMapping.modifiers(event.modifierFlags))
        }

        override func mouseMoved(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard clicks == nil, let point = normalized(event) else { return }
            queueMove(point, .hover, [])
        }

        // Limit motion traffic from high-polling mice. Always flush the last
        // sample before ending a drag, even during an AppKit tracking loop.
        private func queueMove(_ point: CGPoint, _ phase: PointerPhase, _ modifiers: Set<Modifier>) {
            guard precise else { return }
            movement = (point, phase, modifiers)
            guard timer == nil else { return }
            let next = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(flushMovement),
                             userInfo: nil, repeats: false)
            timer = next
            RunLoop.main.add(next, forMode: .common)
        }

        @objc private func flushMovement() {
            timer?.invalidate()
            timer = nil
            defer { movement = nil }
            if ready, let (point, phase, modifiers) = movement { sendPointer(point, phase, modifiers) }
        }

        override func scrollWheel(with event: NSEvent) {
            guard !MacInput.isViewerEvent(event.cgEvent) else { return }
            guard clicks == nil, let point = normalized(event) else {
                if scrolling { disarm() }
                return
            }
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 20
            let x = event.scrollingDeltaX * factor, y = event.scrollingDeltaY * factor
            if x != 0 || y != 0 {
                if !scrolling {
                    flushMovement()
                    sendPointer(point, .hover, [])
                    scrolling = true
                }
                client?.send(.scroll(x, y))
            }
            if !event.hasPreciseScrollingDeltas || event.phase.contains(.cancelled)
                || event.phase.contains(.ended) || event.momentumPhase.contains(.ended) {
                disarm()
            }
        }

        private func forward(_ event: NSEvent) -> Bool {
            guard ready, window?.firstResponder === self, event.type == .keyDown else { return false }
            if MacInput.isViewerEvent(event.cgEvent) { return true }
            guard let input = ViewerMapping.key(event.keyCode, event.modifierFlags, characters: event.characters)
            else { return false }
            if clicks != nil || scrolling { disarm() }
            client?.send(input)
            return true
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.contains(.command), forward(event) { return true }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if !forward(event) { super.keyDown(with: event) }
        }
    }
}
