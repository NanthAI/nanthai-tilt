import SwiftUI

struct DeckPanel: View {
    @ObservedObject var c: Client
    @Local var numbers = false
    @Local var composing = false
    var body: some View {
        VStack(spacing: 5) {
            ModeBar(deck: c.deck, select: c.change)
            if c.deck != .write {
                strip.id(c.gestures)
                switch c.deck {
                case .type where !c.expanded:
                    letters.id(c.gestures)
                    pad(true).frame(height: 44)
                case .keys: special.id(c.gestures)
                default: pad(false)
                }
            } else {
                write
            }
        }.padding(.horizontal, 10).padding(.vertical, 5).background(TiltInk.deck)
            .buttonStyle(.plain)
    }
    func key(_ title: String, _ active: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }.buttonStyle(CapStyle(active: active))
            .accessibilityLabel(Self.spoken[title] ?? title)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
    private static let spoken = [
        "⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control", "⌫": "Delete", "←": "Left", "→": "Right",
        "↑": "Up", "↓": "Down", "esc": "Escape",
    ]
    func mod(_ m: Modifier) -> some View {
        key(m.rawValue, c.mods.contains(m)) {
            if c.mods.contains(m) { c.mods.remove(m) } else { c.mods.insert(m) }
        }
    }
    func chord(_ text: String, _ name: String, _ mods: Set<Modifier> = [.command]) -> some View {
        key(text) {
            c.send(.key(name, mods))
            c.mods = []
        }
    }
    var strip: some View {
        HStack(spacing: 5) {
            if c.shortcuts {
                chord("Select all", "a")
                chord("Cut", "x")
                chord("Find", "f")
                chord("Redo", "z", [.command, .shift])
                chord("⌘ ←", "left")
                chord("⌘ →", "right")
            } else {
                key("esc") { c.press("esc") }
                key("tab") { c.press("tab") }
                mod(.shift)
                mod(.command)
                chord("Copy", "c")
                chord("Paste", "v")
                chord("Undo", "z")
            }
            key(c.shortcuts ? "Back" : "More", c.shortcuts) { c.shortcuts.toggle() }
        }.frame(height: 40).font(.system(.subheadline, design: .monospaced, weight: .medium))
    }
    var letters: some View {
        let rows = numbers ? ["1234567890", "-/:;()$&@", ".,?!'"] : ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        return VStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 5) {
                    if row == 2 { mod(.shift) }
                    ForEach(rows[row].map(String.init), id: \.self) { s in
                        key(c.mods.contains(.shift) ? s.uppercased() : s) {
                            if numbers && (c.mods.isEmpty || !s.allSatisfy({ $0.isNumber })) {
                                c.send(.insert(s))
                                c.mods = []
                            } else {
                                c.press(s)
                            }
                        }
                    }
                    if row == 2 { key("⌫") { c.press("delete") } }
                }.padding(.horizontal, row == 1 ? 18 : 0)
            }
            HStack(spacing: 5) {
                key(numbers ? "ABC" : "123") { numbers.toggle() }.frame(maxWidth: 85)
                mod(.option).frame(maxWidth: 54)
                key("space") { c.press("space") }
                key("return") { c.press("return") }.frame(maxWidth: 110)
            }
        }.font(.title3)
    }
    var special: some View {
        VStack(spacing: 6) {
            HStack {
                mod(.control)
                mod(.option)
                mod(.command)
                mod(.shift)
            }
            HStack {
                key("Home") { c.press("home") }
                key("↑") { c.press("up") }
                key("End") { c.press("end") }
                key("⌫") { c.press("delete") }
            }
            HStack {
                key("←") { c.press("left") }
                key("↓") { c.press("down") }
                key("→") { c.press("right") }
                key("Return") { c.press("return") }
            }
        }.font(.title3)
    }
    func pad(_ small: Bool) -> some View {
        ZStack {
            PadSurface(compact: small, drag: c.drag)
            TouchPad(client: c, compact: small).id(c.gestures)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(small ? "Expand trackpad" : "Click at pointer")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    if small {
                        c.expanded = true
                        c.cancelGesture()
                    } else {
                        c.send(.click(false))
                    }
                }
                .accessibilityAction(named: "Move left") { c.send(.move(-24, 0)) }
                .accessibilityAction(named: "Move right") { c.send(.move(24, 0)) }
                .accessibilityAction(named: "Move up") { c.send(.move(0, -24)) }
                .accessibilityAction(named: "Move down") { c.send(.move(0, 24)) }
            if !small {
                VStack {
                    Spacer()
                    HStack {
                        if c.expanded { Button("Keyboard", systemImage: "keyboard") { c.change(.type) } }
                        Spacer()
                        Button(c.drag ? "Release" : "Drag", systemImage: "hand.draw") {
                            if c.drag {
                                c.cancelGesture()
                            } else {
                                c.send(.drag(true))
                                c.drag = true
                                let stamp = c.gestures
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                                    if c.gestures == stamp && c.drag { c.cancelGesture() }
                                }
                            }
                        }
                        Button("Right-click") { c.send(.click(true)) }
                    }.font(.subheadline).buttonStyle(.bordered).tint(TiltInk.coral).padding(8)
                }
            }
        }
    }
    var write: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Kicker("Draft on Duo")
                Spacer()
                Text("Focus a field on your Mac first").font(.caption).foregroundStyle(TiltInk.note)
            }.padding(.top, 6)
            Button {
                composing = true
            } label: {
                Text(c.draft.isEmpty ? "Tap to type or dictate a prompt…" : c.draft)
                    .font(.body).foregroundStyle(c.draft.isEmpty ? TiltInk.note : TiltInk.paper)
                    .multilineTextAlignment(.leading).padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(TiltInk.raised, in: RoundedRectangle(cornerRadius: 12))
            }.sheet(isPresented: $composing) {
                Composer(draft: $c.draft, name: c.current?.name ?? "Mac")
            }
            HStack {
                if !Input.insert(c.draft).valid && Input.singleLine(c.draft) != c.draft {
                    Button("Replace line breaks and tabs") { c.draft = Input.singleLine(c.draft) }
                } else {
                    Text(c.draft.utf8.count > 8192 ? "Shorten your draft" : "Return stays separate")
                        .foregroundStyle(c.draft.utf8.count > 8192 ? TiltInk.caution : TiltInk.note)
                }
                Spacer()
                Button("Insert on " + (c.current?.name ?? "Mac")) { c.insert() }
                    .buttonStyle(TiltAction(compact: true)).disabled(
                        !c.canInput || !Input.insert(c.draft).valid)
            }.font(.subheadline)
        }
    }
}
