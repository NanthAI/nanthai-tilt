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
    // Use the physical display, never the app window. Standard iPhones are
    // taller than the Duo cover, including in Display Zoom. A reported
    // hinge status takes priority during a fold or screen transition.
    static func isPhoneDisplay(_ screen: CGSize) -> Bool {
        let short = min(screen.width, screen.height)
        return short > 0 && max(screen.width, screen.height) >= short * 1.7
    }

    static func resolve(size: CGSize, screen: CGSize, division: CGRect?, closed: Bool? = nil) -> Pose {
        if closed == true { return .cover }
        if closed == nil && min(screen.width, screen.height) < 500 && !isPhoneDisplay(screen) {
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
enum SessionBar {
    // Only a physical cutout intersecting the toolbar needs clearance.
    // At the sides, inset the controls instead of losing a row of video.
    static func clearance(width: CGFloat, occlusion: CGRect?) -> (top: CGFloat, leading: CGFloat, trailing: CGFloat) {
        guard let r = occlusion, !r.isEmpty,
              r.intersects(CGRect(x: 0, y: 0, width: width, height: 44)) else { return (0, 0, 0) }
        if r.maxX <= width * 0.2 { return (0, r.maxX, 0) }
        if r.minX >= width * 0.8 { return (0, 0, width - r.minX) }
        return (r.maxY + 4, 0, 0)
    }
}

enum KeyboardGeometry {
    static func inset(for guide: CGRect, in bounds: CGRect, safeBottom: CGFloat) -> CGFloat {
        // UIKit tracks docked keyboards only. Their visible width can be
        // smaller than the view’s in landscape or with a split layout.
        guard !bounds.isEmpty, !guide.isEmpty, guide.maxY >= bounds.maxY - 1 else { return 0 }
        let overlap = bounds.intersection(guide).height
        return overlap > safeBottom ? overlap : 0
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
