import AppKit
import HelpingHandBridge

/// Something Claude drew. Frames are in points from the shared window's top left.
struct Drawing {
    let kind: DrawRequest.Shape.Kind
    /// What it marks.
    let target: CGRect
    let note: String?

    private static let color = NSColor(srgbRed: 1, green: 0.18, blue: 0.55, alpha: 1)
    private static let thickness: CGFloat = 3
    private static let padding: CGFloat = 4
    private static let arrowLength: CGFloat = 55

    /// Draws into the current context, which has to measure in points from the top left.
    func draw(in bounds: CGRect) {
        Self.color.set()
        let marked: CGRect
        switch kind {
        case .box:
            marked = target.insetBy(dx: -Self.padding, dy: -Self.padding)
                .intersection(bounds.insetBy(dx: Self.thickness / 2, dy: Self.thickness / 2))
            let outline = NSBezierPath(roundedRect: marked, xRadius: 6, yRadius: 6)
            outline.lineWidth = Self.thickness
            outline.stroke()
        case .arrow:
            marked = drawArrow(in: bounds)
        }
        if let note, !note.isEmpty { draw(note, beside: marked, in: bounds) }
    }

    /// Points at the target from the side with the most room, and returns the area it covers.
    private func drawArrow(in bounds: CGRect) -> CGRect {
        let isRoomRight = bounds.maxX - target.maxX > target.minX - bounds.minX
        let isRoomBelow = bounds.maxY - target.maxY > target.minY - bounds.minY
        let x: CGFloat = isRoomRight ? 1 : -1, y: CGFloat = isRoomBelow ? 1 : -1
        // Aim at the side of wide targets, but near the middle of small ones.
        let tip = CGPoint(
            x: target.midX + x * min(target.width / 2, 12), y: (isRoomBelow ? target.maxY : target.minY) + y * 2)
        let tail = CGPoint(x: tip.x + x * Self.arrowLength * 0.6, y: tip.y + y * Self.arrowLength * 0.8)

        let line = NSBezierPath()
        line.lineWidth = Self.thickness
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.move(to: tail)
        line.line(to: tip)
        let angle = atan2(tail.y - tip.y, tail.x - tip.x)
        for side in [-0.5, 0.5] {
            line.move(to: tip)
            line.line(to: CGPoint(x: tip.x + 15 * cos(angle + side), y: tip.y + 15 * sin(angle + side)))
        }
        line.stroke()
        return CGRect(x: min(tip.x, tail.x), y: min(tip.y, tail.y), width: abs(tip.x - tail.x), height: abs(tip.y - tail.y))
            .union(target)
    }

    private func draw(_ note: String, beside marked: CGRect, in bounds: CGRect) {
        let text = NSAttributedString(string: note, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let widest = max(min(260, bounds.width - 24), 40)
        let size = text.boundingRect(with: CGSize(width: widest, height: 400), options: .usesLineFragmentOrigin).integral.size
        var bubble = CGRect(x: marked.minX, y: marked.maxY + 5, width: size.width + 14, height: size.height + 8)
        if bubble.maxY > bounds.maxY { bubble.origin.y = marked.minY - 5 - bubble.height }
        bubble.origin.x = max(min(bubble.minX, bounds.maxX - bubble.width - 4), bounds.minX + 4)
        bubble.origin.y = max(bubble.minY, bounds.minY + 4)
        NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).fill()
        text.draw(with: bubble.insetBy(dx: 7, dy: 4), options: .usesLineFragmentOrigin)
    }
}

/// Shows the drawings on top of the shared window.
final class CanvasView: NSView {
    var drawings: [Drawing] = [] { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        for drawing in drawings { drawing.draw(in: bounds) }
    }
}
