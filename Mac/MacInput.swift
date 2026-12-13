import AppKit
import Carbon.HIToolbox

enum MacKeys {
    static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32,
        "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43,
        "/": 44, "n": 45, "m": 46,
        ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "esc": 53, "home": 115, "end": 119, "left": 123,
        "right": 124, "down": 125, "up": 126, "pageUp": 116, "pageDown": 121, "forwardDelete": 117,
        "enter": 76, "clear": 71, "keypadEqual": 81, "keypadMinus": 78, "keypadPlus": 69,
        "keypadDecimal": 65, "keypadMultiply": 67, "keypadDivide": 75,
        "keypad0": 82, "keypad1": 83, "keypad2": 84, "keypad3": 85, "keypad4": 86,
        "keypad5": 87, "keypad6": 88, "keypad7": 89, "keypad8": 91, "keypad9": 92,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111, "iso": 10,
    ]
    static func flags(_ mods: Set<Modifier>) -> CGEventFlags {
        var flags = CGEventFlags()
        if mods.contains(.command) { flags.insert(.maskCommand) }
        if mods.contains(.control) { flags.insert(.maskControl) }
        if mods.contains(.option) { flags.insert(.maskAlternate) }
        if mods.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }
}

final class MacInput {
    private var held: CGPoint?
    private var dragTime: UInt64 = 0
    var dragging: Bool { held != nil }
    private var lastScroll: UInt64?
    // Keep shortcuts (especially Control–arrow for Spaces) out of pointer state.
    private let keys = CGEventSource(stateID: .privateState)
    private let pointer = CGEventSource(stateID: .privateState)
    // An event originating in a Mac viewer must stop when it arrives at a
    // second viewer surface. This is a loop guard, not an authentication check.
    private static let viewerMarker: Int64 = 0x54696c742e4d6163
    var fromViewer = false
    static func isViewerEvent(_ event: CGEvent?) -> Bool {
        event?.getIntegerValueField(.eventSourceUserData) == viewerMarker
    }

    private let output: (CGEvent) -> Void
    private func post(_ event: CGEvent) {
        if fromViewer { event.setIntegerValueField(.eventSourceUserData, value: Self.viewerMarker) }
        output(event)
    }
    private var eventNumber: Int64 = 0

    init(post: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.output = post
    }

    func release() {
        endScroll()
        if let p = held {
            mouse(.leftMouseUp, p)
            held = nil
        }
    }
    func expire(_ now: UInt64) {
        if dragging && now > dragTime + 3000 { release() }
        // A lost lift or an older Duo must not leave a scroll in progress.
        if let lastScroll, now > lastScroll + 600 { endScroll() }
    }
    private func endScroll() {
        guard lastScroll != nil else { return }
        lastScroll = nil
        scroll(0, 0, phase: .ended)
    }
    private func scroll(_ x: Double, _ y: Double, phase: CGScrollPhase) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: pointer, units: .pixel, wheelCount: 2,
            wheel1: Int32(y.rounded()), wheel2: Int32(x.rounded()), wheel3: 0)
        else { return }
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        post(event)
    }
    private func mouse(
        _ type: CGEventType, _ point: CGPoint, right: Bool = false,
        modifiers: Set<Modifier> = [], clicks: Int = 1
    ) {
        guard
            let event = CGEvent(
                mouseEventSource: pointer, mouseType: type, mouseCursorPosition: point,
                mouseButton: right ? .right : .left)
        else { return }
        event.flags = MacKeys.flags(modifiers)
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        if type == .leftMouseDown || type == .rightMouseDown {
            eventNumber = eventNumber % 65535 + 1
        }
        if type != .mouseMoved {
            event.setIntegerValueField(.mouseEventNumber, value: eventNumber)
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        }
        post(event)
    }

    // Only an explicit drag can leave a button down between input messages.
    private func click(_ p: CGPoint, _ right: Bool) {
        mouse(right ? .rightMouseDown : .leftMouseDown, p, right: right)
        mouse(right ? .rightMouseUp : .leftMouseUp, p, right: right)
    }

    static func clickPosition(_ x: Double, _ y: Double, in bounds: CGRect) -> CGPoint {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    // In Mirror the selected display defines pointer coordinates. macOS routes
    // keyboard events to its current focus, including panels and other displays.
    static func targetNotice(
        display: CGDirectDisplayID?, bounds: CGRect, windowIsFront: @autoclosure () -> Bool
    ) -> String? {
        if let display {
            guard CGDisplayIsOnline(display) != 0, CGDisplayBounds(display) == bounds else {
                return "Display changed. Select a display again."
            }
        } else if !windowIsFront() {
            return "Window moved or lost focus. Return to Mirror and select it again."
        }
        return nil
    }
    func apply(_ input: Input, target: Target, primaryClick: (CGPoint) -> Void = { _ in }) -> String? {
        if input == .release {
            release()
            return nil
        }
        guard input.valid, AXIsProcessTrusted() else {
            release()
            return "Enable Accessibility for Tilt on the Mac."
        }
        if let notice = Self.targetNotice(
            display: target.displayID, bounds: target.bounds, windowIsFront: Self.windowIsFront(target)
        ) {
            release()
            return notice
        }
        guard let actual = CGEvent(source: nil)?.location else {
            release()
            return "Pointer unavailable."
        }
        return deliver(input, bounds: target.bounds, actual: actual, primaryClick: primaryClick)
    }

    // Called after target and permission checks. Tests inject an event sink
    // and synthetic coordinates so no input is posted to the user's desktop.
    func deliver(_ input: Input, bounds: CGRect, actual: CGPoint, primaryClick: (CGPoint) -> Void = { _ in }) -> String? {
        switch input {
        case .move, .pointer(_, _, .drag, _, _), .pointer(_, _, .up, _, _): endScroll()
        case .scroll where !dragging: break
        default: release()
        }
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: max(rect.minX, min(rect.maxX, p.x)), y: max(rect.minY, min(rect.maxY, p.y)))
        }
        let location = clamp(held ?? actual)
        switch input {
        case .move(let x, let y):
            let p = clamp(CGPoint(x: location.x + x, y: location.y + y))
            if held != nil {
                held = p
                dragTime = millis()
                mouse(.leftMouseDragged, p)
            } else {
                mouse(.mouseMoved, p)
            }
        case .click(let right):
            guard bounds.contains(actual) else {
                return "Move the pointer onto this display first."
            }
            click(actual, right)
            if !right { primaryClick(actual) }
        case .point(let x, let y, let right):
            let p = Self.clickPosition(x, y, in: bounds)
            mouse(.mouseMoved, p)
            click(p, right)
            if !right { primaryClick(p) }
        case .pointer(let x, let y, let phase, let mods, let clicks):
            let p = Self.clickPosition(x, y, in: bounds)
            switch phase {
            case .hover:
                mouse(.mouseMoved, p)
            case .secondary:
                mouse(.mouseMoved, p)
                mouse(.rightMouseDown, p, right: true, modifiers: mods, clicks: clicks)
                mouse(.rightMouseUp, p, right: true, modifiers: mods, clicks: clicks)
            case .down:
                held = p
                dragTime = millis()
                mouse(.mouseMoved, p)
                mouse(.leftMouseDown, p, modifiers: mods, clicks: clicks)
            case .drag:
                guard held != nil else { return nil }
                held = p
                dragTime = millis()
                mouse(.leftMouseDragged, p, modifiers: mods, clicks: clicks)
            case .up:
                guard held != nil else { return nil }
                held = nil
                mouse(.leftMouseUp, p, modifiers: mods, clicks: clicks)
            }
        case .drag(let active):
            if active {
                guard bounds.contains(actual) else { return "Move the pointer onto this display first." }
                held = actual
                dragTime = millis()
                mouse(.leftMouseDown, actual)
            }
        case .scroll(let x, let y):
            guard bounds.contains(actual) else {
                endScroll()
                return "Move the pointer onto this display first."
            }
            scroll(x, y, phase: lastScroll == nil ? .began : .changed)
            lastScroll = millis()
        case .key(let name, let mods):
            guard let code = MacKeys.codes[name] else { return "That key isn’t supported." }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: keys, virtualKey: code, keyDown: down) else { continue }
                // Quartz marks arrow keys as Fn + numeric pad on both edges.
                // macOS matches Control–arrow system shortcuts using that Fn bit.
                // Retain only the key's own traits, never ambient user modifiers.
                let traits = event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
                event.flags = down ? traits.union(MacKeys.flags(mods)) : traits
                post(event)
            }
        case .insert(let s):
            // Send pairs of Unicode events without replacing the Mac clipboard.
            // Never split a UTF-16 surrogate pair or generate a Return here.
            var batch = [UniChar]()
            func flush() {
                guard !batch.isEmpty else { return }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: keys, virtualKey: 0, keyDown: down) else { continue }
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: batch.count, unicodeString: batch)
                    post(event)
                }
                batch.removeAll(keepingCapacity: true)
            }
            for character in s {
                if batch.count + character.utf16.count > 20 { flush() }
                batch.append(contentsOf: character.utf16)
            }
            flush()
        case .release: break
        }
        return nil
    }

    static func windowIsFront(_ target: Target) -> Bool {
        guard let owner = target.owner, NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
            let list = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
            let first = list.first(where: { ($0[kCGWindowLayer as String] as? Int) == 0 }),
            let wid = first[kCGWindowNumber as String] as? Int,
            target.source.id == "w:\(owner):\(wid)",
            let bounds = first[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: bounds)
        else { return false }
        return rect == target.bounds
    }
}

// Query metadata only. In particular, never copy AXValue or the selected text.
// AX calls can wait on a slow editor, so run them off the streaming thread.
enum TextFocus {
    static func accepts(
        role: String, enabled: Bool, writable: Bool,
        frame: CGRect, point: CGPoint
    ) -> Bool {
        enabled && writable
            && [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
            && frame.contains(point)
    }

    static func check(_ pid: pid_t, point: CGPoint) async -> Bool {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard !Task.isCancelled,
                AXUIElementCopyAttributeValue(item, key as CFString, &result) == .success
            else { return nil }
            return result
        }
        guard let raw = attribute(app, kAXFocusedUIElementAttribute),
            CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { return false }
        let field = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.12)
        guard let role = attribute(field, kAXRoleAttribute) as? String,
            let origin = attribute(field, kAXPositionAttribute), CFGetTypeID(origin) == AXValueGetTypeID(),
            let size = attribute(field, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return false }
        var frame = CGRect.zero
        var writable = DarwinBoolean(false)
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &frame.origin),
            AXValueGetValue(size as! AXValue, .cgSize, &frame.size),
            AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &writable) == .success
        else { return false }
        return accepts(
            role: role,
            enabled: attribute(field, kAXEnabledAttribute) as? Bool == true,
            writable: writable.boolValue, frame: frame, point: point)
    }
}
