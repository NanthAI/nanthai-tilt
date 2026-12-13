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
        "right": 124, "down": 125, "up": 126,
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
    private let src = CGEventSource(stateID: .privateState)
    func release() {
        if let p = held {
            mouse(.leftMouseUp, p)
            held = nil
        }
    }
    func expire(_ now: UInt64) {
        if dragging && now > dragTime + 3000 { release() }
    }
    private func mouse(_ type: CGEventType, _ point: CGPoint, right: Bool = false) {
        guard
            let event = CGEvent(
                mouseEventSource: src, mouseType: type, mouseCursorPosition: point,
                mouseButton: right ? .right : .left)
        else { return }
        if type == .leftMouseUp || type == .leftMouseDown || type == .rightMouseUp || type == .rightMouseDown {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        event.post(tap: .cghidEventTap)
    }
    private func click(_ p: CGPoint, _ right: Bool) {
        mouse(right ? .rightMouseDown : .leftMouseDown, p, right: right)
        mouse(right ? .rightMouseUp : .leftMouseUp, p, right: right)
    }
    static func clickPosition(_ x: Double, _ y: Double, in bounds: CGRect) -> CGPoint {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    // macOS authentication panels can be frontmost without a normal window.
    // Never direct typing to the app underneath or suggest switching monitors.
    static func authenticationNotice(for input: Input, frontmost: @autoclosure () -> String?) -> String? {
        switch input {
        case .key, .insert:
            guard frontmost() == "com.apple.SecurityAgent" else { return nil }
            return "Tilt can’t type in this security prompt. Use the keyboard on your Mac."
        default: return nil
        }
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
        if let notice = Self.authenticationNotice(
            for: input, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        ) { return notice }
        if let id = target.displayID {
            guard CGDisplayIsOnline(id) != 0, CGDisplayBounds(id) == target.bounds else {
                release()
                return "Display changed. Select a display again."
            }
            switch input {
            case .key, .insert:
                guard Self.focusVisible(in: target.bounds) else {
                    return "Focus a window on this display first."
                }
            default: break
            }
        }
        let rect = target.bounds.insetBy(dx: 0.5, dy: 0.5)
        guard let actual = CGEvent(source: nil)?.location else { return "Pointer unavailable." }
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: max(rect.minX, min(rect.maxX, p.x)), y: max(rect.minY, min(rect.maxY, p.y)))
        }
        let location = clamp(held ?? actual)
        if target.owner != nil && !Self.windowIsFront(target) {
            release()
            return "Window moved or lost focus. Return to Mirror and select it again."
        }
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
            guard held == nil, target.bounds.contains(actual) else {
                return "Move the pointer onto this display first."
            }
            click(actual, right)
            if !right { primaryClick(actual) }
        case .point(let x, let y, let right):
            release()
            let p = Self.clickPosition(x, y, in: target.bounds)
            mouse(.mouseMoved, p)
            click(p, right)
            if !right { primaryClick(p) }
        case .drag(let active):
            if !active {
                release()
            } else if held == nil && target.bounds.contains(actual) {
                held = actual
                dragTime = millis()
                mouse(.leftMouseDown, actual)
            }
        case .scroll(let x, let y):
            guard target.bounds.contains(actual) else { return "Move the pointer onto this display first." }
            CGEvent(
                scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: Int32(y.rounded()),
                wheel2: Int32(x.rounded()), wheel3: 0)?.post(tap: .cghidEventTap)
        case .key(let name, let mods):
            guard let code = MacKeys.codes[name] else { return "That key isn’t supported." }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
                event?.flags = MacKeys.flags(mods)
                event?.post(tap: .cghidEventTap)
            }
        case .insert(let s):
            // Send pairs of Unicode events without replacing the Mac clipboard.
            // Never split a UTF-16 surrogate pair or generate a Return here.
            var batch = [UniChar]()
            func flush() {
                guard !batch.isEmpty else { return }
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: batch.count, unicodeString: batch)
                    e?.post(tap: .cghidEventTap)
                }
                batch.removeAll(keepingCapacity: true)
            }
            for character in s {
                if batch.count + character.utf16.count > 20 { flush() }
                batch.append(contentsOf: character.utf16)
            }
            flush()
        case .release: release()
        }
        return nil
    }

    // Mirror must not type into a window on another monitor.
    static func focusVisible(in bounds: CGRect) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
            let focused = windows.first(where: {
                ($0[kCGWindowLayer as String] as? Int) == 0
                    && ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
            }),
            let raw = focused[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: raw)
        else { return false }
        return bounds.contains(CGPoint(x: rect.midX, y: rect.midY))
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
        role: String, subrole: String?, enabled: Bool, writable: Bool,
        frame: CGRect, point: CGPoint
    ) -> Bool {
        enabled && writable && subrole != kAXSecureTextFieldSubrole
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
            role: role, subrole: attribute(field, kAXSubroleAttribute) as? String,
            enabled: attribute(field, kAXEnabledAttribute) as? Bool == true,
            writable: writable.boolValue, frame: frame, point: point)
    }
}
