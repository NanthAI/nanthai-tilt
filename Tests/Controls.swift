import CoreGraphics
import Foundation

func keyboardChecks() {
    let inner = CGSize(width: 912, height: 640)
    let cover = CGSize(width: 466, height: 678)
    let landscapeCover = CGSize(width: 678, height: 466)
    for screen in [CGSize.zero, cover, landscapeCover] {
        expect(Pose.resolve(size: inner, screen: screen, division: nil) == .cover,
               "unknown hinge protects cover and initial attachment")
    }
    expect(Pose.resolve(size: cover, screen: inner, division: nil) == .laptop, "narrow inner window")
    expect(Pose.resolve(size: inner, screen: inner, division: nil) == .desktop, "open Duo")
    for (w,h) in [(375,667), (390,844), (402,874), (430,932), (440,956)] {
        let portrait = CGSize(width: w, height: h)
        let wide = CGSize(width: h, height: w)
        expect(Pose.resolve(size: portrait, screen: portrait, division: nil) == .laptop, "iPhone portrait")
        expect(Pose.resolve(size: wide, screen: wide, division: nil) == .desktop, "iPhone landscape")
        expect(Pose.resolve(size: wide, screen: portrait, division: nil) == .desktop, "rotating iPhone")
        expect(Pose.resolve(size: portrait, screen: portrait, division: nil, closed: true) == .cover,
               "a closed hinge overrides size during transitions")
    }
    func insetForBar(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        SessionBar.clearance(width: 640, occlusion: CGRect(x: x, y: y, width: 60, height: 30))
    }
    expect(insetForBar(40, 70) == (0, 0, 0), "no wasted status row below the bar")
    expect(insetForBar(5, 0) == (0, 65, 0), "clear the sensor on the left")
    expect(insetForBar(575, 0) == (0, 0, 65), "clear the sensor on the right")
    expect(insetForBar(300, 0) == (34, 0, 0), "avoid a central sensor")
    let bounds = CGRect(origin: .zero, size: inner)
    func inset(_ guide: CGRect) -> CGFloat {
        KeyboardGeometry.inset(for: guide, in: bounds, safeBottom: 20)
    }
    expect(inset(CGRect(x: 0, y: 360, width: 912, height: 280)) == 280, "docked keyboard")
    expect(inset(CGRect(x: 40, y: 360, width: 832, height: 280)) == 280, "docked with safe margins")
    expect(inset(CGRect(x: 0, y: 360, width: 0, height: 280)) == 0, "hardware keyboard")
    expect(inset(CGRect(x: 0, y: 620, width: 912, height: 20)) == 0, "only the home indicator")
    expect(inset(CGRect(x: 80, y: 360, width: 320, height: 180)) == 0, "floating keyboard")
    expect(inset(.zero) == 0, "dismissed keyboard")

    for size in [
        CGSize(width: 340, height: 154), CGSize(width: 608, height: 192), CGSize(width: 912, height: 205),
    ] {
        for page in [TypingLayout.Page.letters, .digits, .symbols] {
            let layout = TypingLayout(size: size, page: page)
            expect(Set(layout.cells.map(\.id)).count == layout.cells.count, "stable unique keyboard keys")
            expect(
                layout.cells.allSatisfy { $0.hit.insetBy(dx: -0.001, dy: -0.001).contains($0.cap) },
                "key belongs to its hit area")
            for row in 0..<4 {
                let y = (CGFloat(row) + 0.5) * size.height / 4
                let covered = (0..<Int(size.width)).allSatisfy {
                    layout.key(at: CGPoint(x: CGFloat($0) + 0.5, y: y)) != nil
                }
                expect(covered, "no untappable gutters")
            }
            if page == .letters {
                let last = layout.cells.first { $0.id == .delete }!.cap
                expect(
                    layout.key(at: CGPoint(x: last.minX - 1, y: last.midY)) == .character("m"),
                    "M owns gap before Delete")
                expect(
                    layout.key(at: CGPoint(x: 0, y: size.height * 0.4)) == .character("a"), "A owns left edge")
            }
        }
    }
    var keys = KeyTouches<Int>()
    _ = keys.begin(1, key: .character("a"), x: 0)
    expect(keys.begin(2, key: .character("b"), x: 0) == .character("a"), "overlap commits earlier tap")
    expect(
        keys.finish(2) == .character("b") && keys.finish(1) == nil,
        "reverse lift cannot transpose or double type")
    _ = keys.begin(3, key: .character("x"), x: 0)
    _ = keys.move(3, to: .character("c"), x: 40)
    expect(keys.finish(3) == .character("c"), "correct by sliding before lift")
    _ = keys.begin(4, key: .character("m"), x: 0)
    _ = keys.move(4, to: .enter, x: 40)
    expect(keys.finish(4) == nil, "no slide into Return")
    _ = keys.begin(5, key: .delete, x: 0)
    expect(
        keys.hold(5) && keys.hold(5) && keys.finish(5) == nil && !keys.hold(5),
        "delete repeat ends without extra key")
    _ = keys.begin(6, key: .space, x: 50)
    expect(
        keys.hold(6) && keys.move(6, to: nil, x: 25) == -2 && keys.move(6, to: .space, x: 50) == 2,
        "space scrubs in both directions")
    expect(keys.finish(6) == nil, "scrub adds no space")
    _ = keys.begin(7, key: .enter, x: 10)
    expect(
        keys.begin(8, key: .character("z"), x: 35) == nil && keys.finish(7) == nil,
        "an overlapping touch cannot submit a command")
    var typing = TypingState()
    var mods = Set<Modifier>()
    func press(_ key: TypingKey, _ time: Double = 1) -> Input? { typing.press(key, mods: &mods, at: time) }
    expect(
        press(.shift) == nil && press(.character("z")) == .key("z", [.shift]) && mods.isEmpty, "one-shot Shift")
    _ = press(.shift, 2)
    _ = press(.shift, 2.2)
    expect(
        typing.locked && press(.character("a")) == .key("a", [.shift])
            && press(.character("b")) == .key("b", [.shift]), "local Caps Lock")
    mods = [.command]
    expect(press(.character("z")) == .key("z", [.command]), "Caps Lock does not turn Undo into Redo")
    _ = press(.shift, 3)
    expect(!typing.locked && mods.isEmpty, "tap Shift to unlock")
    _ = press(.shift, 4)
    _ = press(.page)
    expect(mods.isEmpty, "no hidden Shift on number page")
    _ = press(.symbols)
    expect(typing.page == .symbols && press(.character("|")) == .insert("|"), "literal shell symbol")
    mods = [.command]
    expect(
        press(.character("+")) == .key("=", [.command, .shift]) && mods.isEmpty,
        "physical shortcut for shifted symbol")
    expect(press(.space) == .key("space", []) && typing.page == .letters, "space restores letters")
    print("PASS · keyboard layout, overlap, correction, holds, modifiers and symbols")
}

func gestureChecks() {
    let start = CGPoint(x: 100, y: 90)
    func contacts(_ count: Int, _ x: CGFloat = 0, _ y: CGFloat = 0) -> [CGPoint] {
        (0..<count).map { CGPoint(x: start.x + CGFloat($0) * 40 + x, y: start.y + y) }
    }
    var pad = TrackpadMotion()
    pad.begin([start], at: 0)
    expect(pad.end(remaining: 0, at: 0.12) == .tap(start), "tap retains display position")
    pad.begin([start], at: 0)
    expect(pad.move(contacts(1, 3), at: 0.02).isEmpty, "touch slop")
    expect(pad.move(contacts(1, 10), at: 0.1) == [.input(.move(13, 0))], "one finger drives pointer")
    expect(pad.end(remaining: 0, at: 0.12) == nil, "movement never clicks")
    pad.begin([start], at: 0)
    expect(pad.move(contacts(1, 12), at: 0.4).first == .startDrag, "hold before sliding starts drag")
    expect(pad.move(contacts(1, 16), at: 0.5).count == 1, "only one drag start")
    _ = pad.end(remaining: 0, at: 0.6)
    pad.begin(contacts(2), at: 0)
    expect(
        pad.end(remaining: 1, at: 0.08) == nil && pad.end(remaining: 0, at: 0.1) == .input(.click(true)),
        "two-finger tap right-clicks once")
    pad.begin(contacts(2), at: 0)
    expect(pad.move(contacts(2, 9, -11), at: 0.1) == [.input(.scroll(18, -22))], "two-axis scroll")
    _ = pad.end(remaining: 1, at: 0.2)
    expect(
        pad.move(contacts(1, 60), at: 0.3).isEmpty && pad.end(remaining: 0, at: 0.32) == .input(.release),
        "lifting one finger never moves or taps")
    pad.begin(contacts(2), at: 0)
    let mid = CGPoint(x: 120, y: 90)
    expect(
        pad.move([CGPoint(x: 80, y: 90), CGPoint(x: 160, y: 90)], at: 0.1) == [.zoom(2, mid, mid)],
        "pinch never scrolls")
    _ = pad.end(remaining: 0, at: 0.2)
    pad.begin(contacts(2), at: 0)
    _ = pad.move(contacts(2, 0, 20), at: 0.1)
    pad.begin(contacts(3), at: 0.2)
    expect(
        pad.move(contacts(3, 70), at: 0.25).isEmpty && pad.end(remaining: 0, at: 0.3) == .input(.release),
        "late third finger cannot promote scrolling to a shortcut")
    var view = Viewport()
    let size = CGSize(width: 400, height: 300)
    view.pinch(2, from: mid, to: mid, in: size, content: size)
    expect(view.hit(mid, in: size, content: size) == .point(0.3, 0.3, false), "keep content under pinch centre")
    for count in 3...5 {
        for fullScreen in [true, false] {
            for (x, y) in [(-60, 0), (60, 0), (0, -60), (0, 60), (60, 60), (0, 0)] {
                for n in 1...count { pad.begin(contacts(n), at: 0) }
                expect(pad.move(contacts(count, CGFloat(x), CGFloat(y)), at: 0.1).isEmpty,
                       "extra fingers never send shortcuts")
                for remaining in (0..<count).reversed() {
                    expect(pad.end(remaining: remaining, at: 0.2, fullScreen: fullScreen) == nil,
                           "lifting extra fingers never clicks")
                    if remaining > 0 {
                        expect(pad.move(contacts(remaining, 80), at: 0.21).isEmpty,
                               "partial lift cannot turn into scroll or movement")
                    }
                }
                pad.begin([start], at: 0.25)
                expect(pad.end(remaining: 0, at: 0.3, fullScreen: fullScreen) == .tap(start),
                       "ordinary tap immediately after ignored gesture")
            }
        }
    }
    pad.begin(contacts(1), at: 0)
    expect(
        pad.move(contacts(1, 10), at: 0.6, viewOnly: true) == [.pan(CGSize(width: 10, height: 0))],
        "view-only pans without dragging")
    func slide(fullScreen: Bool = true, held: Bool = false, viewing: Bool = false) -> TrackpadMotion {
        var motion = TrackpadMotion()
        motion.begin([start], at: 0)
        _ = motion.move(contacts(1, 35), at: 0.1, dragging: held, viewOnly: viewing)
        _ = motion.end(remaining: 0, at: 1, fullScreen: fullScreen)
        return motion
    }
    let elsewhere = CGPoint(x: 24, y: 60)
    func tap(_ motion: inout TrackpadMotion, at time: Double) -> TrackpadMotion.Effect? {
        motion.begin([elsewhere], at: time)
        return motion.end(remaining: 0, at: time + 0.12, fullScreen: true)
    }
    var moved = slide()
    expect(tap(&moved, at: 1.44) == .input(.click(false)), "quick tap after slide uses cursor at lift")
    expect(tap(&moved, at: 1.6) == .tap(elsewhere), "only the next tap gets grace")
    moved = slide()
    expect(tap(&moved, at: 1.46) == .tap(elsewhere), "late tap is absolute")
    for var motion in [slide(fullScreen: false), slide(held: true), slide(viewing: true)] {
        expect(tap(&motion, at: 1.1) == .tap(elsewhere), "no grace after pad, drag or pan")
    }
    moved = slide()
    moved.begin(contacts(2), at: 1.05)
    expect(moved.end(remaining: 0, at: 1.15, fullScreen: true) == .input(.click(true)), "right click wins")
    expect(tap(&moved, at: 1.18) == .tap(elsewhere), "multitouch cancels grace")
    pad.begin(contacts(1), at: 2)
    pad.begin(contacts(2), at: 2.5)
    expect(pad.end(remaining: 0, at: 2.6) == nil, "a late second finger cannot revive a held tap")
    moved = slide()
    moved.begin(contacts(3), at: 1.05)
    expect(moved.end(remaining: 0, at: 1.15, fullScreen: true) == nil, "ignore simultaneous three-finger tap")
    expect(tap(&moved, at: 1.18) == .tap(elsewhere), "ignored contacts cancel pointer grace")
    print("PASS · taps, pointer, drag, scroll, anchored zoom and extra-finger cancellation")
}

func focusChecks() {
    var events = [CGEvent]()
    let mouse = MacInput { events.append($0) }
    let tab = CGPoint(x: 346, y: 68)
    let screen = CGRect(x: 0, y: 0, width: 1280, height: 720)
    func send(_ input: Input) {
        expect(mouse.deliver(input, bounds: screen, actual: tab) == nil, "valid test input")
    }
    func number(_ index: Int) -> Int64 { events[index].getIntegerValueField(.mouseEventNumber) }
    for (action, arrow) in [(DesktopAction.previousSpace, "left"), (.missionControl, "up"),
                            (.appWindows, "down"), (.nextSpace, "right")] {
        events.removeAll()
        expect(action.input == .key(arrow, [.control]), "desktop button mapping")
        send(action.input)
        send(.click(false))
        expect(events.map(\.type) == [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp],
               "desktop action emits one key pair before the click")
        let traits: CGEventFlags = [.maskSecondaryFn, .maskNumericPad]
        expect(events[0].flags == traits.union(.maskControl) && events[1].flags == traits,
               "arrow events preserve the native flags for system shortcut matching")
        expect(events.suffix(2).allSatisfy { $0.flags.isEmpty },
               "Control ends with the desktop shortcut and cannot reach a click")
        expect(events[2].location == tab && events[3].location == tab
               && number(2) > 0 && number(2) == number(3), "matching click at the tab")
        send(.point(0.5, 0.3, false))
        expect(events.suffix(3).map(\.type) == [.mouseMoved, .leftMouseDown, .leftMouseUp]
               && events.suffix(3).allSatisfy { $0.flags.isEmpty }, "screen tap also clears modifiers")
    }
    events.removeAll()
    send(.key("up", []))
    send(.key("c", [.command]))
    expect(events.map(\.flags) == [[.maskSecondaryFn, .maskNumericPad], [.maskSecondaryFn, .maskNumericPad],
                                  [.maskCommand], []], "arrow traits do not spill into ordinary keys")
    events.removeAll()
    send(.click(true))
    send(.click(false))
    expect(events.map(\.type) == [.rightMouseDown, .rightMouseUp, .leftMouseDown, .leftMouseUp]
           && number(0) != number(2), "right-click cannot stick")
    events.removeAll()
    send(.drag(true))
    send(.move(8, 4))
    send(.click(false))
    expect(events.map(\.type) == [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .leftMouseDown, .leftMouseUp]
           && !mouse.dragging, "a new click releases a stale drag")
    events.removeAll()
    send(.scroll(0, 4))
    send(.scroll(-8, 0))
    mouse.release()
    mouse.release()
    expect(events.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) } == [1, 2, 4]
           && events.allSatisfy { $0.flags.isEmpty && $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 },
           "continuous scroll begins, changes and ends once")
    send(.scroll(0, 6))
    mouse.expire(millis() + 1000)
    expect(events.last?.getIntegerValueField(.scrollWheelEventScrollPhase) == 4, "missing lift ends scroll")
    send(.drag(true))
    mouse.expire(millis() + 4000)
    expect(!mouse.dragging && events.last?.type == .leftMouseUp, "idle drag releases")
    let display = CGMainDisplayID()
    let bounds = CGDisplayBounds(display)
    var queriedWindow = false
    func noNormalWindow() -> Bool {
        queriedWindow = true
        return false
    }
    expect(MacInput.targetNotice(display: display, bounds: bounds, windowIsFront: noNormalWindow()) == nil,
           "Mirror allows a focused system panel without a normal window")
    expect(!queriedWindow, "Mirror leaves keyboard focus to macOS")
    expect(MacInput.targetNotice(display: display, bounds: .zero, windowIsFront: true) != nil,
           "changed display requires fresh pointer coordinates")
    expect(MacInput.targetNotice(display: nil, bounds: bounds, windowIsFront: false) != nil,
           "single-window mode still checks the selected window")
    expect(MacInput.targetNotice(display: nil, bounds: bounds, windowIsFront: true) == nil,
           "selected window is frontmost")
    let field = CGRect(x: -500, y: 70, width: 230, height: 34)
    let p = CGPoint(x: -460, y: 85)
    func accepts(
        _ role: String, enabled: Bool = true, writable: Bool = true,
        point: CGPoint? = nil
    ) -> Bool {
        TextFocus.accepts(
            role: role, enabled: enabled, writable: writable,
            frame: field, point: point ?? p)
    }
    expect(accepts("AXTextField"), "any writable text field")
    expect(accepts("AXTextArea"), "editor")
    expect(accepts("AXComboBox"), "editable combo box")
    expect(!accepts("AXTextField", enabled: false), "disabled field")
    expect(!accepts("AXTextArea", writable: false), "read-only field")
    expect(!accepts("AXButton"), "button")
    expect(!accepts("AXTextArea", point: .zero), "focused field elsewhere")
    expect(
        MacInput.clickPosition(0.5, 0.5, in: field) == CGPoint(x: field.midX, y: field.midY),
        "same click coordinates on auxiliary display")
}
