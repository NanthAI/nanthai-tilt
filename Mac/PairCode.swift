import AppKit
import Combine
import CoreImage.CIFilterBuiltins
import Foundation

enum PairCode {
    static func qr(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 5, y: 5)) else {
            return nil
        }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Tied to the invitation and application lifetime, even when the setup window is closed.
/// Keep only the change count. Clipboard managers can recognise the concealed marker.
@MainActor
final class InvitationClipboard {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private let board: NSPasteboard
    private var ownedChange: Int?
    private var currentID: UUID?
    private var observers = Set<AnyCancellable>()

    init(
        board: NSPasteboard, invitations: AnyPublisher<UUID?, Never>,
        notifications: NotificationCenter = .default
    ) {
        self.board = board
        invitations.removeDuplicates().sink { [weak self] id in
            self?.clear()
            self?.currentID = id
        }.store(in: &observers)
        notifications.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            self?.clear()
        }.store(in: &observers)
    }

    func copy(_ text: String, id: UUID, seconds: Int) -> Bool {
        guard id == currentID, seconds > 0, !text.isEmpty else { return false }
        let change = board.prepareForNewContents(with: .currentHostOnly)
        ownedChange = change
        guard board.setData(Data(), forType: Self.concealed), board.changeCount == change,
            board.setString(text, forType: .string), board.changeCount == change
        else {
            clear()
            return false
        }
        // A second copy must not inherit the first copy's expiry callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)) { [weak self] in
            if self?.ownedChange == change { self?.clear() }
        }
        return true
    }

    func clear() {
        if let ownedChange, board.changeCount == ownedChange { board.clearContents() }
        ownedChange = nil
    }
}
