import AppKit
import Combine

@MainActor
func testClipboard() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let notifications = NotificationCenter()
    let id = UUID()
    let active = CurrentValueSubject<UUID?, Never>(id)
    let clipboard = InvitationClipboard(
        board: board, invitations: active.eraseToAnyPublisher(), notifications: notifications)
    func copy() {
        expect(clipboard.copy("sample", id: id, seconds: 120), "copy active invitation")
        expect(board.string(forType: .string) == "sample", "pasteboard contains the invitation")
        expect(board.types?.contains(InvitationClipboard.concealed) == true, "invitation marked concealed")
    }

    copy()
    active.send(nil)
    expect(board.string(forType: .string) == nil, "approval, cancellation or expiry clears the invitation")
    expect(!clipboard.copy("stale", id: id, seconds: 120), "cannot copy a stale invitation")
    active.send(id)
    expect(!clipboard.copy("stale", id: id, seconds: 0), "cannot copy an expired invitation")
    copy()
    active.send(UUID())
    expect(board.string(forType: .string) == nil, "starting a new invitation clears the old one")
    active.send(id)
    copy()
    board.clearContents()
    board.setString("unrelated", forType: .string)
    active.send(nil)
    expect(board.string(forType: .string) == "unrelated", "preserve later clipboard writes")
    active.send(id)
    copy()
    notifications.post(name: NSApplication.willTerminateNotification, object: nil)
    expect(board.string(forType: .string) == nil, "quit clears the invitation without an open window")
}
