import SwiftUI
import UIKit

/// The remote Mac owns the document. Keep only uncommitted input on the phone.
/// Use a real text view so system keyboards can compose marked text.
struct SystemKeyboard: UIViewRepresentable {
    let c: Client
    let session: UUID
    @Binding var inset: CGFloat

    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.deliver = { [weak c] input in c?.type(input, session: session) }
        view.dismiss = { [weak c] in
            if c?.typingID == session { c?.dismissKeyboard() }
        }
        view.resize = { [weak c] height in
            guard c?.typingID == session, inset != height else { return }
            inset = height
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
            let keyboard = keyboardLayoutGuide.layoutFrame
            guard keyboard.width > 0, bounds.height > 0 else { return }
            let height = max(0, bounds.maxY - keyboard.minY)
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
        override func insertText(_ text: String) {
            if text == "\n" && markedTextRange == nil {
                deliver?(.key("return", []))
            } else {
                super.insertText(text)
            }
        }
        override func unmarkText() {
            super.unmarkText()
            flush()
        }
        func textViewDidChange(_ textView: UITextView) { flush() }
        private func flush() {
            guard markedTextRange == nil, let committed = text, !committed.isEmpty else { return }
            text = ""
            let action = Input.insert(committed)
            if action.valid { deliver?(action) }
        }
    }
}
