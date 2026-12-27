import AppKit

/// What the user can draw in. Pink and purple are Claude's, so nothing close to them.
enum PenColor: String, CaseIterable {
    case blue, green, yellow, orange, white, black

    var color: NSColor {
        switch self {
        case .blue: NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1)
        case .green: NSColor(srgbRed: 0.15, green: 0.78, blue: 0.35, alpha: 1)
        case .yellow: NSColor(srgbRed: 1, green: 0.84, blue: 0.1, alpha: 1)
        case .orange: NSColor(srgbRed: 1, green: 0.55, blue: 0.1, alpha: 1)
        case .white: NSColor(white: 1, alpha: 1)
        case .black: NSColor(white: 0.05, alpha: 1)
        }
    }
}

/// One line the user drew, from pressing the mouse to letting go.
/// In points from the shared window's top left.
struct Stroke {
    private static let thickness: CGFloat = 4

    let color: PenColor
    private(set) var points: [CGPoint]

    init(from start: CGPoint, color: PenColor) {
        self.color = color
        points = [start]
    }

    mutating func add(_ point: CGPoint) {
        if point != points.last { points.append(point) }
    }

    /// Draws into the current context, which has to measure in points from the top left.
    func draw() {
        color.color.setStroke()
        path.stroke()
    }

    func isTouched(by eraser: Eraser) -> Bool { eraser.touches(path) }

    /// Curves through the middle between points, to smooth out the corners.
    private var path: NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = Self.thickness
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: points[0])
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            path.curve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), controlPoint: point)
        }
        path.line(to: points[points.count - 1]) // For a click, this makes a dot.
        return path
    }
}

/// A part of the eraser's way over the canvas.
struct Eraser {
    private static let reach: CGFloat = 8

    private let positions: [CGPoint]

    init(from start: CGPoint, to end: CGPoint) {
        // Fast movements come in large jumps, so check what is in between too.
        let steps = max(1, Int((hypot(end.x - start.x, end.y - start.y) / (Self.reach / 2)).rounded(.up)))
        positions = (0...steps).map { step in
            let part = CGFloat(step) / CGFloat(steps)
            return CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
        }
    }

    func touches(_ line: NSBezierPath) -> Bool {
        let area = line.cgPath.copy(
            strokingWithWidth: line.lineWidth + Self.reach * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return positions.contains { area.contains($0) }
    }

    func touches(_ area: CGRect) -> Bool { positions.contains { area.contains($0) } }
}
