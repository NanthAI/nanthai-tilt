import SwiftUI
import UIKit

/// Normal typing has a visible, stable document. iOS owns interim dictation,
/// marked text and corrections. Only an explicit Insert can change the Mac.
struct InlineComposer: View {
    @ObservedObject var c: Client
    let session: UUID
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Type or dictate", text: Binding(
                get: { c.typingID == session ? c.draft : "" },
                set: { c.editInline($0, session: session) }
            ), axis: .vertical)
            .lineLimit(1...3).autocorrectionDisabled(false)
            .textInputAutocapitalization(.sentences)
            .focused($focused).padding(.horizontal, 12).padding(.vertical, 9)
            .background(TiltInk.raised, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel("Draft on Duo")
            if !c.draft.isEmpty && !Input.insert(c.draft).valid {
                Button("Review") { c.beginDraft() }
                    .accessibilityHint("Open Write to edit long text or line breaks")
            } else {
                Button("Insert") { c.insertInline(session: session) }
                    .disabled(!c.canInput || c.draft.isEmpty)
                    .accessibilityHint("Insert on the Mac without pressing Return")
            }
            Button { c.usePrivateKeyboard() } label: {
                Image(systemName: "lock.fill").frame(width: 44, height: 44)
            }.accessibilityLabel("Type directly with the secure keyboard")
        }
        .font(.body).tint(TiltInk.coral).padding(.leading, 10).padding(.vertical, 4)
        .background(TiltInk.deck)
        .onAppear { focused = true }
    }
}

/// Measures the docked keyboard. Only direct, secure typing uses the hidden receiver.
struct SystemKeyboard: UIViewRepresentable {
    let c: Client
    let session: UUID
    let measure: (CGFloat) -> Void
    let requestReturn: (Bool) -> Void

    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.resize = { [weak c] height in
            guard c?.typingID == session else { return }
            measure(height)
        }
        guard c.secureKeyboard else {
            view.isEditable = false
            view.isSelectable = false
            return view
        }
        view.isSecureTextEntry = true
        view.deliver = { [weak c] input in
            guard let c, c.typingID == session else { return }
            // A keyboard extension or dictation can commit a lone newline
            // through the same API as a tap on the system Return key.
            let newline = input == .insert("\n")
            requestReturn(newline)
            if !newline { c.type(input, session: session) }
        }
        view.dismiss = { [weak c] in
            if c?.typingID == session { c?.dismissKeyboard() }
        }
        return view
    }

    func updateUIView(_ uiView: Receiver, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Receiver, context: Context) -> CGSize? {
        // Measure keyboard overlap against the whole desktop, even with an empty buffer.
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleUIView(_ view: Receiver, coordinator: ()) {
        view.deliver = nil
        view.dismiss = nil
        view.resize = nil
        view.resignFirstResponder()
    }

    final class Receiver: UITextView, UITextViewDelegate {
        var deliver: ((Input) -> Void)?
        var dismiss: (() -> Void)?
        var resize: ((CGFloat) -> Void)?

        init() {
            super.init(frame: .zero, textContainer: nil)
            delegate = self
            backgroundColor = .clear
            tintColor = .clear
            textColor = .clear
            isScrollEnabled = false
            isAccessibilityElement = false
            autocapitalizationType = .none
            autocorrectionType = .no
            spellCheckingType = .no
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            inlinePredictionType = .no
            keyboardAppearance = .dark

            // The outer view measures the entire fold even while typing. Only
            // shrink the picture for the docked keyboard, never change pose.
            keyboardLayoutGuide.followsUndockedKeyboard = false
            keyboardLayoutGuide.usesBottomSafeArea = false
            let spacer = UIView()
            addSubview(spacer)
            spacer.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                spacer.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
                spacer.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor),
                spacer.widthAnchor.constraint(equalToConstant: 0),
                spacer.heightAnchor.constraint(equalToConstant: 0),
            ])
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.deliver != nil else { return }
                if !self.becomeFirstResponder() { self.dismiss?() }
            }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            let height = KeyboardGeometry.inset(
                for: keyboardLayoutGuide.layoutFrame, in: bounds, safeBottom: safeAreaInsets.bottom)
            DispatchQueue.main.async { [weak self] in self?.resize?(height) }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in self?.dismiss?() }
        }
        override var undoManager: UndoManager? { nil }
        override func deleteBackward() {
            if markedTextRange == nil && !hasText {
                deliver?(.key("delete", []))
            } else {
                super.deleteBackward()
            }
        }
        override func unmarkText() {
            super.unmarkText()
            flush()
        }
        func textViewDidChange(_ textView: UITextView) { flush() }
        private func flush() {
            guard markedTextRange == nil, let committed = text, !committed.isEmpty, let deliver else { return }
            // Client validates the complete commit and keeps rejected text
            // in this Mac’s draft before this temporary buffer is cleared.
            deliver(.insert(committed))
            text = ""
        }
    }
}
