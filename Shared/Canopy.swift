import SwiftUI

/// Display names are user-editable. Unknown machines keep the Tilt mark.
enum CanopyForm: CaseIterable {
    case tilt, mini, studio, air, pro, neo, iMac, tower

    static func named(_ name: String) -> Self {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let model = words.joined()
        if model.contains("macbook") {
            if model.contains("macbookpro") { return .pro }
            if model.contains("macbookneo") { return .neo }
            return .air
        }
        if model.contains("macmini") || words == ["mini"] { return .mini }
        if model.contains("macstudio") { return .studio }
        if model.contains("imac") { return .iMac }
        if model.contains("macpro") { return .tower }
        return .tilt
    }

    /// Two glances followed by a short rest. Distances are in artboard units.
    func peekLift(after elapsed: TimeInterval) -> CGFloat {
        let phase = (max(0, elapsed) / 2.65).truncatingRemainder(dividingBy: 1)
        func lift(_ start: Double, _ end: Double) -> Double {
            guard phase > start && phase < end else { return 0 }
            let rise = sin(.pi * (phase - start) / (end - start))
            return rise * rise
        }
        let height = lift(0.015, 0.52) + 0.55 * lift(0.46, 0.8)
        return height * (self == .tower ? 7.5 : 10)
    }

    // Three continuous surfaces in the 100-unit Canopy artboard.
    fileprivate typealias Corner = (CGFloat, CGFloat, CGFloat)
    fileprivate typealias Panels = (deck: [Corner], fold: [Corner], face: [Corner])
    fileprivate var panels: Panels {
        switch self {
        case .tilt:
            return (
                [(33, 59, 4), (85, 59, 0), (63, 81, 6), (11, 81, 5)],
                [(59, 19, 0), (69, 19, 6), (88, 59, 6), (36, 59, 0)],
                [(48, 19, 6), (71, 19, 7), (51, 54, 6), (11, 54, 5)]
            )
        case .mini: return enclosure(x: 14, y: 27, width: 53, depth: 19, height: 23)
        case .studio: return enclosure(x: 16, y: 18, width: 50, depth: 18, height: 42)
        case .tower: return enclosure(x: 22, y: 18, width: 41, depth: 15, height: 53)
        case .air, .pro, .neo:
            let x: CGFloat = self == .pro ? 21 : self == .neo ? 28 : 24
            let y: CGFloat = self == .pro ? 14 : self == .neo ? 22 : 18
            let r: CGFloat = self == .neo ? 8 : 5
            return (
                [(x, 60, 1), (100 - x, 60, 1), (84 - x, 76, 4), (x - 16, 76, 4)],
                [(89 - x, y, 1), (108 - x, y, 6), (100 - x, 57, 2), (85 - x, 57, 0)],
                [(x + 8, y, r), (99 - x, y, r), (91 - x, 57, 2), (x, 57, 2)]
            )
        case .iMac:
            return (
                [(43, 61, 0), (57, 61, 0), (68, 81, 3), (32, 81, 3)],
                [(14, 49, 0), (86, 49, 0), (86, 61, 5), (14, 61, 5)],
                [(14, 16, 5), (86, 16, 5), (86, 50, 0), (14, 50, 0)]
            )
        }
    }

    private func enclosure(x: CGFloat, y: CGFloat, width: CGFloat, depth: CGFloat, height: CGFloat) -> Panels {
        let right = x + width
        let edge = y + depth
        let bottom = edge + height
        return (
            [(x, edge + 2.8, 0), (right, edge + 2.8, 0), (right, bottom, 0), (x, bottom, 6)],
            [(right, edge - 2, 0), (right + depth, y, 3), (right + depth, y + height, 5), (right, bottom, 0)],
            [(x + depth, y, 4), (right + depth, y, 3), (right, edge, 3), (x, edge, 4)]
        )
    }
}

struct CanopyMark: View {
    var form: CanopyForm = .tilt
    var searching = false
    @Local private var start = Date()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if searching && !reduce && phase == .active {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                    artwork(lift: form.peekLift(after: tick.date.timeIntervalSince(start)))
                }
            } else {
                artwork(lift: 0)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func artwork(lift: CGFloat) -> some View {
        let dark = scheme == .dark
        let panels = form.panels
        return Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            func fill(_ path: Path, _ stops: [(Double, UInt32)], from: CGPoint, to: CGPoint) {
                let gradient = Gradient(stops: stops.map { .init(color: Color(rgb: $0.1), location: $0.0) })
                context.fill(path, with: .linearGradient(gradient, startPoint: from, endPoint: to))
            }
            let deck = Self.panel(panels.deck)
            let rect = deck.boundingRect
            let sloped = form == .tilt || form == .air || form == .pro || form == .neo
            let span = sloped ? (panels.deck[1].0 - panels.deck[0].0) / 2 : rect.width
            let start = CGPoint(x: sloped ? panels.deck[0].0 : rect.minX, y: rect.minY)
            fill(
                deck,
                [
                    (0, dark ? 0x00baff : 0x00a7e1), (0.2, 0x23cbff),
                    (0.72, dark ? 0xf4f8ff : 0x1465af), (1, dark ? 0xffffff : 0x205aa6),
                ],
                from: start, to: CGPoint(x: start.x + span, y: start.y + (sloped ? span : 0)))
            // Move both upper panels and their gradients together, leaving the deck anchored.
            context.translateBy(x: 0, y: -lift)
            let fold = Self.panel(panels.fold)
            let wall = fold.boundingRect
            fill(
                fold, [(0, 0xae1432), (0.75, 0xff4754)],
                from: wall.origin, to: CGPoint(x: wall.minX + wall.width * 0.3, y: wall.maxY))
            let face = Self.panel(panels.face)
            let lid = face.boundingRect
            let warm: [(Double, UInt32)] = [
                (0, dark ? 0xffe35a : 0xffce30), (0.29, dark ? 0xffcf30 : 0xffbd13),
                (0.63, 0xff9e14), (1, 0xff7021),
            ]
            fill(
                face, warm, from: CGPoint(x: lid.midX - lid.width * 0.05, y: lid.minY),
                to: CGPoint(x: lid.midX + lid.width * 0.05, y: lid.maxY))
            if form == .tower {
                for x: CGFloat in [37, 60] {
                    let handle = Self.panel([
                        (x, 21, 0), (x, 11, 0), (x + 11, 11, 0), (x + 11, 15, 0), (x + 4, 15, 0),
                        (x + 4, 21, 0),
                    ])
                    fill(handle, warm, from: CGPoint(x: x, y: 11), to: CGPoint(x: x, y: 21))
                }
            }
        }
    }

    private static func panel(_ corners: [CanopyForm.Corner]) -> Path {
        var path = Path()
        for (index, corner) in corners.enumerated() {
            let (x, y, radius) = corner
            func inset(_ offset: Int) -> CGPoint {
                let (u, v, _) = corners[(index + offset + corners.count) % corners.count]
                let t = min(0.48, radius / max(0.001, hypot(u - x, v - y)))
                return CGPoint(x: x + t * (u - x), y: y + t * (v - y))
            }
            if index == 0 { path.move(to: inset(-1)) } else { path.addLine(to: inset(-1)) }
            path.addQuadCurve(to: inset(1), control: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        return path
    }
}
