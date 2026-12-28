import CoreGraphics
import HelpingHandBridge

/// What Claude typically draws, to try out drawings without it. Mostly taken from a real session in Unity,
/// including what is hard to get right: tightly packed rows, and targets close to an edge.
enum SampleDrawings {
    static func make(in size: CGSize) -> [Element] {
        let width = size.width, height = size.height
        let rows = CGPoint(x: width - 225, y: height * 0.35)
        let scene = CGPoint(x: width * 0.3, y: height * 0.35)

        let samples = [
            // Rows of settings, right below each other.
            Element(mark: .box(CGRect(x: rows.x, y: rows.y, width: 210, height: 15)), note: "2800"),
            Element(mark: .box(CGRect(x: rows.x, y: rows.y + 17, width: 210, height: 15)), note: "1.5"),
            Element(mark: .box(CGRect(x: rows.x, y: rows.y + 34, width: 210, height: 15)), note: "58, 53, 64", color: .purple),
            Element(mark: .arrow(CGRect(x: width - 42, y: rows.y + 110, width: 36, height: 16)), note: "Then Apply"),

            // Small targets near the edges.
            Element(mark: .arrow(CGRect(x: 62, y: 124, width: 92, height: 14)), note: "Click, then set Rotation Y = 306"),
            Element(mark: .box(CGRect(x: width * 0.48, y: 34, width: 24, height: 16)), note: "Play, after saving"),

            // Two things to drag, and where to drop the second.
            Element(mark: .box(CGRect(x: width * 0.11, y: height - 195, width: 56, height: 60)), note: "1. Drag this"),
            Element(mark: .box(CGRect(x: width * 0.51, y: height - 195, width: 56, height: 60)), note: "2. Then drag this", color: .purple),
            Element(mark: .box(CGRect(x: width * 0.6, y: height * 0.4, width: 90, height: 38)), note: "Drop on the sky", color: .purple, dashed: true),

            // A large area at the bottom.
            Element(mark: .box(CGRect(x: width * 0.2, y: height - 85, width: width * 0.28, height: 70)), note: "Right-click here"),

            // Paths: open, and closed.
            Element(mark: .curve([(0, 60), (50, 10), (110, 45), (170, 0)].map { CGPoint(x: scene.x + $0, y: scene.y + $1) }), note: "Follow this curve", dashed: true),
            Element(mark: .line([(0, 0), (60, -70), (120, 0), (0, 0)].map { CGPoint(x: scene.x + $0, y: scene.y - 40 + $1) }), note: nil),
        ]
        // Small windows don't have room for all.
        let bounds = CGRect(origin: .zero, size: size)
        return samples.filter { bounds.contains($0.mark.frame) }
    }
}

private extension Element {
    init(mark: Mark, note: String?, color: DrawRequest.Shape.Color? = nil, dashed: Bool = false) {
        self.init(mark: mark, note: note, color: color ?? .pink, isDashed: dashed)
    }
}
