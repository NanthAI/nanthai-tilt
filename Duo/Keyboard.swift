import SwiftUI

// Logical keys are independent of their visible case. Use physical shortcuts
// and literal punctuation so Shift on the Mac can't rewrite a symbol twice.
enum TypingKey: Hashable {
    case character(String)
    case shift, option, delete, space, enter, page, symbols

    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

struct TypingLayout {
    enum Page { case letters, digits, symbols }
    struct Cell: Identifiable {
        let id: TypingKey
        let hit: CGRect
        let cap: CGRect
    }
    let cells: [Cell]
    init(size: CGSize, page: Page) {
        var result: [Cell] = []
        let unit = max(0, size.width) / 10
        let pitch = max(0, size.height) / 4
        let gap = min(3, unit * 0.07)
        func add(
            _ key: TypingKey, _ row: CGFloat, _ start: CGFloat, _ width: CGFloat,
            left: CGFloat? = nil, right: CGFloat? = nil
        ) {
            let box = CGRect(x: start * unit, y: row * pitch, width: width * unit, height: pitch)
            let x = left ?? start
            let end = right ?? (start + width)
            let hit = CGRect(x: x * unit, y: row * pitch, width: end * unit - x * unit, height: pitch)
            result.append(Cell(id: key, hit: hit, cap: box.insetBy(dx: gap, dy: min(3, pitch * 0.07))))
        }
        func characters(
            _ string: String, row: CGFloat, start: CGFloat, width: CGFloat, left: CGFloat, right: CGFloat
        ) {
            for (index, char) in string.enumerated() {
                add(
                    .character(String(char)), row, start + CGFloat(index) * width, width,
                    left: index == 0 ? left : nil, right: index == string.count - 1 ? right : nil)
            }
        }
        let first: String
        let second: String
        switch page {
        case .letters:
            first = "qwertyuiop"
            second = "asdfghjkl"
        case .digits:
            first = "1234567890"
            second = "-/:;()$&@\""
        case .symbols:
            first = "[]{}#%^*+="
            second = "_\\|~<>€£•`"
        }
        characters(first, row: 0, start: 0, width: 1, left: 0, right: 10)
        characters(second, row: 1, start: page == .letters ? 0.5 : 0, width: 1, left: 0, right: 10)
        let edge: CGFloat = 1.25
        add(page == .letters ? .shift : .symbols, 2, 0, edge, right: edge - gap / max(1, unit))
        characters(
            page == .letters ? "zxcvbnm" : ".,?!'", row: 2, start: page == .letters ? 1.5 : edge,
            width: page == .letters ? 1 : 1.5, left: edge - gap / max(1, unit),
            right: 10 - edge + gap / max(1, unit))
        add(.delete, 2, 10 - edge, edge, left: 10 - edge + gap / max(1, unit))
        add(.page, 3, 0, 1.35)
        add(.option, 3, 1.35, 1.15)
        add(.space, 3, 2.5, 5.5)
        add(.enter, 3, 8, 2)
        cells = result
    }
    func key(at point: CGPoint) -> TypingKey? {
        cells.first { $0.hit.contains(point) }?.id
    }
}

struct TypingState {
    var page = TypingLayout.Page.letters
    var locked = false
    private var lastShift: TimeInterval?
    mutating func press(_ key: TypingKey, mods: inout Set<Modifier>, at time: TimeInterval) -> Input? {
        let previous = lastShift
        lastShift = nil
        switch key {
        case .shift:
            if locked {
                locked = false
                mods.remove(.shift)
            } else if let previous, time - previous < 0.35, mods.contains(.shift) {
                locked = true
                mods.remove(.shift)
            } else if mods.remove(.shift) == nil {
                lastShift = time
                mods.insert(.shift)
            }
            return nil
        case .option:
            if mods.remove(.option) == nil { mods.insert(.option) }
            return nil
        case .page:
            // The symbols page has its own layout key in place of Shift.
            mods.remove(.shift)
            page = page == .letters ? .digits : .letters
            return nil
        case .symbols:
            page = page == .digits ? .symbols : .digits
            return nil
        default: break
        }
        defer { mods = [] }
        switch key {
        case .delete: return .key("delete", mods)
        case .enter: return .key("return", mods)
        case .space:
            page = .letters
            return .key("space", mods)
        case .character(let value):
            if value.first?.isLetter == true {
                return .key(value, locked && mods.isEmpty ? [.shift] : mods)
            }
            if mods.isEmpty { return .insert(value) }
            if MacSymbol.base.contains(value) { return .key(value, mods) }
            if let base = MacSymbol.shifted[value] { return .key(base, mods.union([.shift])) }
            return nil
        default: return nil
        }
    }
}

private enum MacSymbol {
    static let base = "1234567890-=[]\\;',./`"
    static let shifted = Dictionary(
        uniqueKeysWithValues: zip("!@#$%^&*()_+{}|:\"<>?~".map(String.init), base.map(String.init)))
}

// The next finger commits the preceding tap. A later lift of that first finger
// cannot duplicate it or change the order of two-thumb typing.
struct KeyTouches<ID: Hashable> {
    private(set) var finger: ID?
    private(set) var key: TypingKey?
    private var original: TypingKey?
    private var anchor: CGFloat = 0
    private(set) var held = false

    mutating func begin(_ id: ID, key next: TypingKey, x: CGFloat) -> TypingKey? {
        // Return and Delete require a deliberate lift or hold, even under overlap.
        let prior = held || key == .enter || key == .delete ? nil : key
        finger = id
        key = next
        original = next
        anchor = x
        held = false
        return prior
    }
    mutating func move(_ id: ID, to candidate: TypingKey?, x: CGFloat) -> Int {
        guard id == finger else { return 0 }
        if held && original == .space {
            let steps = min(8, max(-8, Int((x - anchor) / 12)))
            anchor += CGFloat(steps) * 12
            return steps
        }
        // Never promote a slip from a letter to Return, a modifier or Delete.
        if candidate == original || (original?.isCharacter == true && candidate?.isCharacter == true) {
            key = candidate
        } else {
            key = nil
        }
        return 0
    }
    mutating func hold(_ id: ID) -> Bool {
        guard finger == id, key == .delete || key == .space else { return false }
        held = true
        return true
    }
    mutating func finish(_ id: ID) -> TypingKey? {
        guard finger == id else { return nil }
        defer { self = Self() }
        return held ? nil : key
    }
}

struct TypingKeyboard: View {
    @ObservedObject var c: Client
    @Local private var state = TypingState()
    @Local private var pressed: TypingKey?
    @Local private var steering = false

    private var capital: Bool { state.locked || c.mods.contains(.shift) }
    private func press(_ key: TypingKey) {
        var mods = c.mods
        let input = state.press(key, mods: &mods, at: ProcessInfo.processInfo.systemUptime)
        if mods != c.mods { c.mods = mods }
        if let input { c.send(input) }
    }

    private func label(_ key: TypingKey) -> String {
        switch key {
        case .character(let s): return capital ? s.uppercased() : s
        case .shift: return state.locked ? L10n.text("Caps Lock") : L10n.text("Shift")
        case .option: return L10n.text("Option")
        case .delete: return L10n.text("Delete")
        case .page: return state.page == .letters ? "123" : "ABC"
        case .symbols: return state.page == .digits ? "#+=" : "123"
        case .space: return steering ? L10n.text("←   cursor   →") : L10n.text("space")
        case .enter: return L10n.text("return")
        }
    }

    @ViewBuilder private func legend(_ key: TypingKey) -> some View {
        switch key {
        case .shift: Image(systemName: state.locked ? "capslock.fill" : capital ? "shift.fill" : "shift")
        case .option: Image(systemName: "option")
        case .delete: Image(systemName: "delete.left")
        default: Text(verbatim: label(key))
        }
    }

    var body: some View {
        GeometryReader { g in
            let layout = TypingLayout(size: g.size, page: state.page)
            ZStack(alignment: .topLeading) {
                ForEach(layout.cells) { cell in
                    let key = cell.id
                    let selected = (key == .shift && capital) || (key == .option && c.mods.contains(.option))
                    let highlighted = pressed == key || selected
                    let standard = key.isCharacter || key == .space
                    Button {
                        press(key)
                    } label: {
                        legend(key)
                            .font(key.isCharacter ? .system(size: min(25, cell.cap.height * 0.61)) : .body)
                            .lineLimit(1).minimumScaleFactor(0.62)
                            .foregroundStyle(highlighted ? TiltInk.night : TiltInk.paper)
                            .frame(width: cell.cap.width, height: cell.cap.height)
                            .background(
                                highlighted ? TiltInk.coral : standard ? TiltInk.raised : TiltInk.panel,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8).strokeBorder(TiltInk.paper.opacity(0.09)))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(label(key)).accessibilityAddTraits(selected ? .isSelected : [])
                        .position(x: cell.cap.midX, y: cell.cap.midY)
                }
                #if os(iOS)
                    KeyboardSurface(layout: layout, client: c, stamp: c.gestures, press: press) { key, cursor in
                        pressed = key
                        steering = cursor
                    }.frame(width: g.size.width, height: g.size.height).accessibilityHidden(true)
                #endif
            }.frame(width: g.size.width, height: g.size.height)
        }
    }
}

#if os(iOS)
    import UIKit

    private struct KeyboardSurface: UIViewRepresentable {
        let layout: TypingLayout
        let client: Client
        let stamp: UUID
        let press: (TypingKey) -> Void
        let highlight: (TypingKey?, Bool) -> Void

        func makeUIView(context: Context) -> Surface {
            let view = Surface()
            view.isMultipleTouchEnabled = true
            return view
        }
        func updateUIView(_ view: Surface, context: Context) { view.keyboard = self }
        static func dismantleUIView(_ view: Surface, coordinator: ()) { view.cancel() }

        final class Surface: UIView {
            var keyboard: KeyboardSurface?
            private var touches = KeyTouches<ObjectIdentifier>()
            private var timer: Timer?
            private var active: KeyboardSurface? {
                guard let keyboard, keyboard.client.gestures == keyboard.stamp, keyboard.client.canInput,
                    window != nil
                else { return nil }
                return keyboard
            }
            func cancel() {
                timer?.invalidate()
                timer = nil
                touches = KeyTouches()
            }
            override func touchesBegan(_ events: Set<UITouch>, with event: UIEvent?) {
                guard let keyboard = active else { return }
                for touch in events.sorted(by: { $0.timestamp < $1.timestamp }) {
                    let point = touch.location(in: self)
                    guard let key = keyboard.layout.key(at: point) else { continue }
                    let id = ObjectIdentifier(touch)
                    timer?.invalidate()
                    if let prior = touches.begin(id, key: key, x: point.x) { keyboard.press(prior) }
                    keyboard.highlight(key, false)
                    if (key == .delete || key == .space) && keyboard.client.mods.isEmpty {
                        schedule(id, after: key == .delete ? 0.48 : 0.32)
                    }
                }
            }
            private func schedule(_ id: ObjectIdentifier, after interval: TimeInterval) {
                let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
                    guard let self, let keyboard = self.active, keyboard.client.mods.isEmpty,
                        self.touches.hold(id)
                    else { return }
                    if self.touches.key == .delete {
                        keyboard.press(.delete)
                        self.schedule(id, after: 0.1)
                    } else {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        keyboard.highlight(.space, true)
                    }
                }
                timer = next
                RunLoop.main.add(next, forMode: .common)
            }
            private func move(_ touch: UITouch, on keyboard: KeyboardSurface) {
                let p = touch.location(in: self)
                let steps = touches.move(ObjectIdentifier(touch), to: keyboard.layout.key(at: p), x: p.x)
                if touches.key == nil { timer?.invalidate() }
                if steps != 0 {
                    for _ in 0..<abs(steps) { keyboard.client.send(.key(steps < 0 ? "left" : "right", [])) }
                }
                keyboard.highlight(touches.key, touches.held && touches.key == .space)
            }
            override func touchesMoved(_ events: Set<UITouch>, with event: UIEvent?) {
                guard let keyboard = active,
                    let touch = events.first(where: { ObjectIdentifier($0) == touches.finger })
                else { return }
                move(touch, on: keyboard)
            }
            override func touchesEnded(_ events: Set<UITouch>, with event: UIEvent?) {
                guard let touch = events.first(where: { ObjectIdentifier($0) == touches.finger }) else {
                    return
                }
                defer {
                    cancel()
                    keyboard?.highlight(nil, false)
                }
                guard let keyboard = active else { return }
                move(touch, on: keyboard)
                if let key = touches.finish(ObjectIdentifier(touch)) { keyboard.press(key) }
            }
            override func touchesCancelled(_ events: Set<UITouch>, with event: UIEvent?) {
                if events.contains(where: { ObjectIdentifier($0) == touches.finger }) {
                    cancel()
                    keyboard?.highlight(nil, false)
                }
            }
        }
    }
#endif
