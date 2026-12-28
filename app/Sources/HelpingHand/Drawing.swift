import AppKit
import HelpingHandBridge

/// One shape Claude drew, with an optional note. The user erases the two together.
/// Positions are in points from the shared window's top left.
struct Element {
    enum Mark {
        /// Around or pointing at this.
        case box(CGRect), arrow(CGRect)
        /// Through these points, straight or smoothly.
        case line([CGPoint]), curve([CGPoint])

        /// Whether it goes all the way around something.
        var isClosed: Bool {
            switch self {
            case .box: true
            case .arrow: false
            case .line(let points), .curve(let points): points.count > 3 && points.first == points.last
            }
        }

        /// What it is about, not counting the arrow itself.
        var frame: CGRect {
            switch self {
            case .box(let target), .arrow(let target): target
            case .line(let points), .curve(let points):
                points.dropFirst().reduce(CGRect(origin: points[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            }
        }
    }

    let mark: Mark
    let note: String?
    let color: DrawRequest.Shape.Color
    let isDashed: Bool
    /// Which part of the step guide's instruction it is about. Shown in front of the note.
    var step: Int?
    /// Where the note goes. `Labels` decides that, and the note only shows once it did.
    var label: Label?

    struct Label {
        let bubble: CGRect
        /// The way from the shape to the note, if it is not right next to it.
        let leader: [CGPoint]?
    }

    /// Around everything, so it stands out from similar colors behind it.
    private static let outline = (color: NSColor(white: 0, alpha: 0.5), thickness: CGFloat(1))
    private static let thickness: CGFloat = 3
    private static let leaderThickness: CGFloat = 1.5
    private static let padding: CGFloat = 4
    private static let arrowLength: CGFloat = 55
    private static let badgeSize: CGFloat = 16
    private static let badgeGap: CGFloat = 5

    /// Draws into the current context, which has to measure in points from the top left.
    /// `highlight` goes from 0 to 1.
    func draw(in bounds: CGRect, highlight: CGFloat = 0) {
        let color = color.color.blended(withFraction: highlight, of: .systemOrange) ?? color.color
        let lines = lines(in: bounds) + [leader].compactMap { $0 }
        for line in lines { line.lineWidth += 2 * highlight }
        Self.outline.color.set()
        for line in lines {
            line.lineWidth += Self.outline.thickness * 2
            line.stroke()
            line.lineWidth -= Self.outline.thickness * 2
        }
        color.set()
        for line in lines { line.stroke() }
        if let bubble = label?.bubble {
            let edge = Self.outline.thickness
            Self.outline.color.set()
            NSBezierPath(roundedRect: bubble.insetBy(dx: -edge, dy: -edge), xRadius: 6 + edge, yRadius: 6 + edge).fill()
            color.set()
            NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).fill()
            var inside = bubble.insetBy(dx: 7, dy: 4)
            if let step {
                drawBadge(step, in: CGRect(x: inside.minX, y: inside.minY, width: Self.badgeSize, height: Self.badgeSize), color: color)
                inside.origin.x += Self.badgeSize + Self.badgeGap
                inside.size.width -= Self.badgeSize + Self.badgeGap
            }
            text?.draw(with: inside, options: .usesLineFragmentOrigin)
        }
    }

    private func drawBadge(_ step: Int, in circle: CGRect, color: NSColor) {
        NSColor.white.set()
        NSBezierPath(ovalIn: circle).fill()
        let number = NSAttributedString(string: "\(step)", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: color,
        ])
        let size = number.size()
        number.draw(at: CGPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2))
    }

    /// What the user should look at, with a little room around it.
    func spotlight(in bounds: CGRect) -> CGPath {
        switch mark {
        case .box(let target), .arrow(let target):
            return CGPath(roundedRect: target.insetBy(dx: -8, dy: -8), cornerWidth: 8, cornerHeight: 8, transform: nil)
        case .line, .curve:
            let line = lines(in: bounds)[0].cgPath
            return mark.isClosed ? line : line.copy(strokingWithWidth: 24, lineCap: .round, lineJoin: .round, miterLimit: 10)
        }
    }

    /// Only what is visible counts, so what is inside a large box can be erased without it.
    func isTouched(by eraser: Eraser, in bounds: CGRect) -> Bool {
        lines(in: bounds).contains { eraser.touches($0) }
            || leader.map { eraser.touches($0) } == true
            || label.map { eraser.touches($0.bubble) } == true
    }

    /// Unlike erasing, this counts the inside of boxes and other closed shapes too.
    func isNear(_ point: CGPoint, within distance: CGFloat, in bounds: CGRect) -> Bool {
        let lines = lines(in: bounds)
        if mark.isClosed, lines[0].contains(point) { return true }
        if let label, label.bubble.insetBy(dx: -distance, dy: -distance).contains(point) { return true }
        return (lines + [leader].compactMap { $0 }).contains {
            $0.cgPath.copy(strokingWithWidth: $0.lineWidth + distance * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
                .contains(point)
        }
    }

    // MARK: For placing the note

    var hasNote: Bool { note?.isEmpty == false || step != nil }

    /// How large the note's bubble is, including the number.
    func noteSize(in bounds: CGRect) -> CGSize? {
        guard hasNote else { return nil }
        let widest = max(min(260, bounds.width - 24), 40)
        var size = text?.boundingRect(with: CGSize(width: widest, height: 400), options: .usesLineFragmentOrigin).integral.size ?? .zero
        if step != nil {
            size.width += Self.badgeSize + (size.width > 0 ? Self.badgeGap : 0)
            size.height = max(size.height, Self.badgeSize)
        }
        return CGSize(width: size.width + 14, height: size.height + 8)
    }

    /// Points all along the shape.
    func outline(in bounds: CGRect) -> [CGPoint] { lines(in: bounds).flatMap { $0.sampled() } }

    /// What the note goes next to: an arrow's tail, or the whole shape.
    func anchors(from outline: [CGPoint]) -> [CGPoint] {
        if case .arrow = mark { Array(outline.prefix(1)) } else { outline }
    }

    func anchorFrame(in bounds: CGRect) -> CGRect {
        let points = anchors(from: outline(in: bounds))
        return points.dropFirst().reduce(CGRect(origin: points[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    // MARK: Lines

    private var text: NSAttributedString? {
        guard let note, !note.isEmpty else { return nil }
        return NSAttributedString(string: note, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
    }

    private var leader: NSBezierPath? {
        guard let points = label?.leader, let start = points.first, let end = points.last else { return nil }
        let line = NSBezierPath()
        line.move(to: start)
        line.line(to: end)
        line.lineCapStyle = .round
        line.lineWidth = Self.leaderThickness
        return line
    }

    /// The shape itself, without the note.
    private func lines(in bounds: CGRect) -> [NSBezierPath] {
        let line: NSBezierPath
        var head: NSBezierPath?
        switch mark {
        case .box(let target):
            let marked = target.insetBy(dx: -Self.padding, dy: -Self.padding)
                .intersection(bounds.insetBy(dx: Self.thickness / 2, dy: Self.thickness / 2))
            line = NSBezierPath(roundedRect: marked, xRadius: 6, yRadius: 6)
        case .arrow(let target):
            (line, head) = arrow(to: target, in: bounds)
        case .line(let points):
            line = NSBezierPath()
            line.move(to: points[0])
            for point in points.dropFirst() { line.line(to: point) }
        case .curve(let points):
            line = NSBezierPath(smoothlyThrough: points)
        }
        // An arrow's head is too short for dashes.
        if isDashed { line.setLineDash([9, 8], count: 2, phase: 0) }
        let lines = [line, head].compactMap { $0 }
        for line in lines {
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            line.lineWidth = Self.thickness
        }
        return lines
    }

    /// Points at the target from the side with the most room.
    private func arrow(to target: CGRect, in bounds: CGRect) -> (line: NSBezierPath, head: NSBezierPath) {
        let isRoomRight = bounds.maxX - target.maxX > target.minX - bounds.minX
        let isRoomBelow = bounds.maxY - target.maxY > target.minY - bounds.minY
        let x: CGFloat = isRoomRight ? 1 : -1, y: CGFloat = isRoomBelow ? 1 : -1
        // Aim at the side of wide targets, but near the middle of small ones.
        let tip = CGPoint(
            x: target.midX + x * min(target.width / 2, 12), y: (isRoomBelow ? target.maxY : target.minY) + y * 2)
        let tail = CGPoint(x: tip.x + x * Self.arrowLength * 0.6, y: tip.y + y * Self.arrowLength * 0.8)

        let line = NSBezierPath()
        line.move(to: tail)
        line.line(to: tip)
        let head = NSBezierPath()
        let angle = atan2(tail.y - tip.y, tail.x - tip.x)
        for side in [-0.5, 0.5] {
            head.move(to: tip)
            head.line(to: CGPoint(x: tip.x + 15 * cos(angle + side), y: tip.y + 15 * sin(angle + side)))
        }
        return (line, head)
    }
}

private extension DrawRequest.Shape.Color {
    var color: NSColor {
        switch self {
        case .pink: NSColor(srgbRed: 1, green: 0.18, blue: 0.55, alpha: 1)
        case .purple: NSColor(srgbRed: 0.6, green: 0.33, blue: 1, alpha: 1)
        }
    }
}

private extension NSBezierPath {
    /// A centripetal Catmull-Rom spline, which hardly swings past its points even if they are unevenly
    /// spaced. Goes round smoothly if it ends where it started.
    convenience init(smoothlyThrough points: [CGPoint]) {
        self.init()
        move(to: points[0])
        let last = points.count - 1
        let isClosed = last > 2 && points[0] == points[last]
        for i in 0..<last {
            let start = points[i], end = points[i + 1]
            let before = i > 0 ? points[i - 1] : isClosed ? points[last - 1] : start
            let after = i + 1 < last ? points[i + 2] : isClosed ? points[1] : end
            curve(
                to: end,
                controlPoint1: Self.control(at: start, from: before, toward: end),
                controlPoint2: Self.control(at: end, from: after, toward: start))
        }
    }

    private static func control(at point: CGPoint, from before: CGPoint, toward next: CGPoint) -> CGPoint {
        let a = hypot(point.x - before.x, point.y - before.y), b = hypot(next.x - point.x, next.y - point.y)
        guard a > 0, b > 0 else { return point }
        let middle = 2 * a + 3 * (a * b).squareRoot() + b, total = 3 * (a + (a * b).squareRoot())
        return CGPoint(
            x: (a * next.x - b * before.x + middle * point.x) / total,
            y: (a * next.y - b * before.y + middle * point.y) / total)
    }
}
