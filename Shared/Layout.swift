import Foundation

enum Deck: String, CaseIterable {
    case pad = "Trackpad"
    case type = "Keyboard"
    case keys = "Keys"
    case write = "Write"
    var icon: String {
        switch self {
        case .pad: "hand.draw"
        case .type: "keyboard"
        case .keys: "command"
        case .write: "square.and.pencil"
        }
    }
}
enum Pose: Equatable {
    case cover, laptop, desktop, book
    static func resolve(size: CGSize, screen: CGSize, division: CGRect?, closed: Bool? = nil) -> Pose {
        if closed == true { return .cover }
        // During initial attachment, use physical bounds as a fallback only.
        if closed == nil && screen.width > 0 && screen.height > 0 && min(screen.width, screen.height) < 500
            && max(screen.width, screen.height) > 1.65 * min(screen.width, screen.height)
        {
            return .cover
        }
        if let r = division { return r.width >= r.height ? .laptop : .book }
        return size.width > size.height ? .desktop : .laptop
    }
    static func panels(_ size: CGSize, _ division: CGRect?) -> (CGFloat, CGFloat) {
        let mid = size.height / 2
        guard let r = division, r.width > r.height else { return (mid, mid) }
        return (max(0, min(r.minY, size.height)), max(0, min(size.height, size.height - r.maxY)))
    }
}
struct Viewport: Codable, Equatable {
    var zoom: CGFloat = 1
    var x: CGFloat = 0
    var y: CGFloat = 0
    func rect(_ size: CGSize, _ content: CGSize) -> CGRect {
        let scale = min(size.width / max(1, content.width), size.height / max(1, content.height)) * zoom
        let w = content.width * scale
        let h = content.height * scale
        return CGRect(
            x: (size.width - w) / 2 + x * max(0, w - size.width) / 2,
            y: (size.height - h) / 2 + y * max(0, h - size.height) / 2, width: w, height: h)
    }
    mutating func pan(_ delta: CGSize, in size: CGSize, content: CGSize) {
        let r = rect(size, content)
        if r.width > size.width { x = max(-1, min(1, x + 2 * delta.width / (r.width - size.width))) }
        if r.height > size.height { y = max(-1, min(1, y + 2 * delta.height / (r.height - size.height))) }
    }
    mutating func scale(_ factor: CGFloat) {
        zoom = min(5, max(1, zoom * factor))
        if zoom == 1 {
            x = 0
            y = 0
        }
    }
    mutating func pinch(_ factor: CGFloat, from: CGPoint, to: CGPoint, in size: CGSize, content: CGSize) {
        let old = rect(size, content)
        guard old.width > 0, old.height > 0 else { return }
        let u = (from.x - old.minX) / old.width
        let v = (from.y - old.minY) / old.height
        scale(factor)
        let new = rect(size, content)
        pan(CGSize(width: to.x - (new.minX + u * new.width),
                   height: to.y - (new.minY + v * new.height)), in: size, content: content)
    }
    func hit(_ point: CGPoint, in size: CGSize, content: CGSize) -> Input? {
        let r = rect(size, content)
        guard r.contains(point), r.width > 0, r.height > 0 else { return nil }
        return .point((point.x - r.minX) / r.width, (point.y - r.minY) / r.height, false)
    }
}
