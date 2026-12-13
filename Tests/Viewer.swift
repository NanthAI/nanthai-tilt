import AppKit

func viewerChecks() throws {
    let old = Data(#"{"id":"d:abc","title":"Mac","width":1600,"height":900}"#.utf8)
    let legacy = try JSONDecoder().decode(Source.self, from: old)
    expect(legacy.desktopPointer == nil, "old host uses point-and-click fallback")
    struct OldSource: Decodable {
        let id: String
        let width, height: Int
        let title: String
    }
    var source = legacy
    source.desktopPointer = true
    let updated = try JSONEncoder().encode(source)
    expect(try JSONDecoder().decode(OldSource.self, from: updated).id == legacy.id,
           "Duo still reads new sources")
    let size = CGSize(width: 1000, height: 900)
    let image = CGSize(width: 1600, height: 900)
    func at(_ x: CGFloat, _ y: CGFloat, clamp: Bool = false) -> CGPoint? {
        ViewerMapping.location(CGPoint(x: x, y: y), in: size, image: image, clamp: clamp)
    }
    expect(at(500, 450) == CGPoint(x: 0.5, y: 0.5), "center of a letterboxed Mac")
    expect(at(250, 40) == nil && at(250, 780) == nil, "letterbox blocks clicks")
    expect(at(-20, 40, clamp: true) == .zero && at(1040, 850, clamp: true) == CGPoint(x: 1, y: 1),
           "drag release clamps to screen edges")
    expect(ViewerMapping.location(.zero, in: size, image: .zero, clamp: false) == nil, "ignore missing frame")
    expect(ViewerMapping.location(.zero, in: image, image: size, clamp: false) == nil, "pillarbox blocks clicks")
    expect(ViewerMapping.key(9, [.command, .shift], characters: "V") == .key("v", [.command, .shift]),
           "preserve modified Mac shortcut")
    expect(ViewerMapping.key(117, [.function], characters: nil) == .key("forwardDelete", []), "delete forward")
    expect(ViewerMapping.key(123, [.option, .function], characters: nil) == .key("left", [.option]),
           "Option-arrow moves by word")
    expect(ViewerMapping.key(12, [.command], characters: "q") == nil
           && ViewerMapping.key(13, [.command], characters: "w") == nil, "window management stays local")
    expect(!Input.pointer(.nan, 0.2, .hover, [], 1).valid && !Input.pointer(0, 1, .down, [], 4).valid,
           "desktop pointer rejects malformed input")

    var events = [CGEvent]()
    let mouse = MacInput { events.append($0) }
    let display = CGRect(x: -1800, y: 50, width: 1800, height: 900)
    func send(_ event: Input) {
        expect(mouse.deliver(event, bounds: display, actual: CGPoint(x: -10, y: 100)) == nil, "pointer delivery")
    }
    let down = Input.pointer(0.5, 0.5, .down, [.command], 2)
    expect(try JSONDecoder().decode(Input.self, from: JSONEncoder().encode(down)) == down, "pointer wire")
    send(down)
    send(.pointer(0.6, 0.75, .drag, [.command], 2))
    send(.pointer(1, 1, .up, [.command], 2))
    expect(!mouse.dragging && events.map(\.type) == [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp],
           "desktop drag begins at its own click, independent of host cursor")
    expect(events[0].location == CGPoint(x: -900, y: 500)
           && events[3].location == CGPoint(x: -0.5, y: 949.5), "negative display origin and edge clamping")
    expect(events.dropFirst().allSatisfy { $0.flags == .maskCommand
            && $0.getIntegerValueField(.mouseEventClickState) == 2 }, "modified double click on drag")
    events.removeAll()
    send(.pointer(0.6, 0.6, .secondary, [], 1))
    expect(events.map(\.type) == [.mouseMoved, .rightMouseDown, .rightMouseUp]
           && events.allSatisfy { $0.flags.isEmpty }, "secondary click never retains Command")
    send(down)
    send(.release)
    events.removeAll()
    send(.pointer(0.2, 0.3, .drag, [], 1))
    send(.pointer(0.2, 0.3, .up, [], 1))
    expect(events.isEmpty && !mouse.dragging, "cancelled drag ignores stale edges")

    let viewerCommand = Message.input(UUID(), 100, down, viewer: true)
    expect(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(viewerCommand)) == viewerCommand,
           "viewer origin survives the wire")
    mouse.fromViewer = true
    send(down)
    send(.release)
    send(.scroll(0, 42))
    send(.key("x", [.command]))
    expect(events.count == 7 && events.allSatisfy { MacInput.isViewerEvent($0) },
           "Mac viewer events cannot feed a second viewer")
    expect(MacInput.isViewerEvent(NSEvent(cgEvent: events[1])?.cgEvent),
           "AppKit preserves the viewer origin marker")
    events.removeAll()
    mouse.fromViewer = false
    send(.point(0.4, 0.4, false))
    send(.key("x", [.command]))
    expect(events.allSatisfy { !MacInput.isViewerEvent($0) }, "Duo can still operate a Mac viewer")
}
