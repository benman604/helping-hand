import AppKit
import HelpingHandBridge

/// What Claude drew in one go. The user erases it as a whole.
struct Drawing {
    let elements: [Element]

    func draw(in bounds: CGRect) {
        for element in elements { element.draw(in: bounds) }
    }

    func isTouched(by eraser: Eraser, in bounds: CGRect) -> Bool {
        elements.contains { $0.isTouched(by: eraser, in: bounds) }
    }
}

/// One shape with an optional note. Positions are in points from the shared window's top left.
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

    /// Around everything, so it stands out from similar colors behind it.
    private static let outline = (color: NSColor(white: 0, alpha: 0.5), thickness: CGFloat(1))
    private static let thickness: CGFloat = 3
    private static let padding: CGFloat = 4
    private static let arrowLength: CGFloat = 55

    /// Draws into the current context, which has to measure in points from the top left.
    func draw(in bounds: CGRect) {
        let (lines, note) = layout(in: bounds)
        Self.outline.color.set()
        for line in lines {
            line.lineWidth = Self.thickness + Self.outline.thickness * 2
            line.stroke()
            line.lineWidth = Self.thickness
        }
        color.color.set()
        for line in lines { line.stroke() }
        if let note {
            let edge = Self.outline.thickness
            Self.outline.color.set()
            NSBezierPath(roundedRect: note.bubble.insetBy(dx: -edge, dy: -edge), xRadius: 6 + edge, yRadius: 6 + edge).fill()
            color.color.set()
            NSBezierPath(roundedRect: note.bubble, xRadius: 6, yRadius: 6).fill()
            note.text.draw(with: note.bubble.insetBy(dx: 7, dy: 4), options: .usesLineFragmentOrigin)
        }
    }

    /// Only what is visible counts, so what is inside a large box can be erased without it.
    func isTouched(by eraser: Eraser, in bounds: CGRect) -> Bool {
        let (lines, note) = layout(in: bounds)
        return lines.contains { eraser.touches($0) } || note.map { eraser.touches($0.bubble) } == true
    }

    /// Unlike erasing, this counts the inside of boxes and other closed shapes too.
    func isNear(_ point: CGPoint, within distance: CGFloat, in bounds: CGRect) -> Bool {
        let (lines, note) = layout(in: bounds)
        if mark.isClosed, lines[0].contains(point) { return true }
        if let note, note.bubble.insetBy(dx: -distance, dy: -distance).contains(point) { return true }
        return lines.contains {
            $0.cgPath.copy(strokingWithWidth: $0.lineWidth + distance * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
                .contains(point)
        }
    }

    private typealias Note = (text: NSAttributedString, bubble: CGRect)

    private func layout(in bounds: CGRect) -> (lines: [NSBezierPath], note: Note?) {
        let line: NSBezierPath, marked: CGRect
        var head: NSBezierPath?
        switch mark {
        case .box(let target):
            marked = target.insetBy(dx: -Self.padding, dy: -Self.padding)
                .intersection(bounds.insetBy(dx: Self.thickness / 2, dy: Self.thickness / 2))
            line = NSBezierPath(roundedRect: marked, xRadius: 6, yRadius: 6)
        case .arrow(let target):
            (line, head, marked) = arrow(to: target, in: bounds)
        case .line(let points):
            line = NSBezierPath()
            line.move(to: points[0])
            for point in points.dropFirst() { line.line(to: point) }
            marked = mark.frame
        case .curve(let points):
            line = NSBezierPath(smoothlyThrough: points)
            marked = mark.frame
        }
        // An arrow's head is too short for dashes.
        if isDashed { line.setLineDash([9, 8], count: 2, phase: 0) }
        let lines = [line, head].compactMap { $0 }
        for line in lines {
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            line.lineWidth = Self.thickness
        }
        guard let note, !note.isEmpty else { return (lines, nil) }
        return (lines, place(note, beside: marked, in: bounds))
    }

    /// Points at the target from the side with the most room, and returns the area it covers too.
    private func arrow(to target: CGRect, in bounds: CGRect) -> (line: NSBezierPath, head: NSBezierPath, covered: CGRect) {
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
        let covered = CGRect(x: min(tip.x, tail.x), y: min(tip.y, tail.y), width: abs(tip.x - tail.x), height: abs(tip.y - tail.y))
        return (line, head, covered.union(target))
    }

    private func place(_ note: String, beside marked: CGRect, in bounds: CGRect) -> Note {
        let text = NSAttributedString(string: note, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let widest = max(min(260, bounds.width - 24), 40)
        let size = text.boundingRect(with: CGSize(width: widest, height: 400), options: .usesLineFragmentOrigin).integral.size
        var bubble = CGRect(x: marked.minX, y: marked.maxY + 5, width: size.width + 14, height: size.height + 8)
        if bubble.maxY > bounds.maxY { bubble.origin.y = marked.minY - 5 - bubble.height }
        bubble.origin.x = max(min(bubble.minX, bounds.maxX - bubble.width - 4), bounds.minX + 4)
        bubble.origin.y = max(bubble.minY, bounds.minY + 4)
        return (text, bubble)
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
