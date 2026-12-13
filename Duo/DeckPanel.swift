import SwiftUI

extension DesktopAction {
    var symbol: String {
        switch self {
        case .previousSpace: "arrow.left"
        case .missionControl: "rectangle.3.group"
        case .appWindows: "macwindow.on.rectangle"
        case .nextSpace: "arrow.right"
        }
    }
}

struct DeckPanel: View {
    @ObservedObject var c: Client
    var body: some View {
        VStack(spacing: 5) {
            ModeBar(deck: c.deck, select: c.change)
            if c.deck != .write {
                strip.id(c.gestures)
                switch c.deck {
                case .type where !c.expanded:
                    TypingKeyboard(c: c).id(c.gestures)
                    HStack(spacing: 6) {
                        Button(action: c.useDraftKeyboard) {
                            Image(systemName: "globe").frame(width: 48, height: 44)
                        }
                        .buttonStyle(CapStyle(active: false))
                        .accessibilityLabel("Compose a draft with the iOS keyboard")
                        pad(true)
                        Button(action: c.beginDraft) {
                            Image(systemName: "mic.fill").frame(width: 48, height: 44)
                        }
                        .buttonStyle(CapStyle(active: false))
                        .accessibilityLabel("Dictate a draft")
                    }.frame(height: 44)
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
            Text(L10n.text(title)).lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }.buttonStyle(CapStyle(active: active))
            .accessibilityLabel(L10n.text(Self.spoken[title] ?? title))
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
                mod(c.deck == .type && !c.expanded ? .control : .shift)
                mod(.command)
                chord("Copy", "c")
                chord("Paste", "v")
                chord("Undo", "z")
            }
            key(c.shortcuts ? "Back" : "More", c.shortcuts) { c.shortcuts.toggle() }
        }.frame(height: 40).font(.subheadline.weight(.medium))
    }
    var special: some View {
        VStack(spacing: 6) {
            HStack {
                ForEach(DesktopAction.allCases, id: \.self) { action in
                    Button {
                        c.perform(action)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: action.symbol).foregroundStyle(TiltInk.link)
                            Text(L10n.text(action.rawValue)).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }.buttonStyle(CapStyle(active: false)).accessibilityLabel(L10n.text(action.rawValue))
                        .disabled(!c.canInput)
                }
            }.font(.body)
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
                .accessibilityLabel(small ? L10n.text("Expand trackpad") : L10n.text("Click at pointer"))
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
                        Button(c.drag ? L10n.text("Release") : L10n.text("Drag"), systemImage: "hand.draw") {
                            if c.drag {
                                c.cancelGesture()
                            } else {
                                c.send(.drag(true))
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
                Kicker("Draft on iPhone")
                Spacer()
                Text("Focus a field on your Mac first").font(.caption).foregroundStyle(TiltInk.note)
            }.padding(.top, 6)
            Button {
                c.beginDraft()
            } label: {
                Text(c.draft.isEmpty ? L10n.text("Tap to type or dictate a prompt…") : c.draft)
                    .font(.body).foregroundStyle(c.draft.isEmpty ? TiltInk.note : TiltInk.paper)
                    .multilineTextAlignment(.leading).padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(TiltInk.raised, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                if !Input.insert(c.draft).valid && Input.singleLine(c.draft) != c.draft {
                    Button("Replace line breaks and tabs") { c.draft = Input.singleLine(c.draft) }
                } else {
                    Text(c.draft.utf8.count > 8192 ? L10n.text("Shorten your draft") : L10n.text("Return stays separate"))
                        .foregroundStyle(c.draft.utf8.count > 8192 ? TiltInk.caution : TiltInk.note)
                }
                Spacer()
                Button(L10n.format("Insert on %@", c.current?.name ?? "Mac")) { c.insert() }
                    .buttonStyle(TiltAction(compact: true)).disabled(
                        !c.canInput || !Input.insert(c.draft).valid)
            }.font(.subheadline)
        }
    }
}
