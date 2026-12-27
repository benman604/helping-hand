import CoreGraphics
import HelpingHandBridge

/// Works out what in the window a shape is meant to mark. This is the baseline to compare
/// against: nothing is parsed, so Claude's position is used as is.
enum Aim {
    struct Failure: Error {
        /// For Claude.
        let message: String
    }

    struct Target {
        let mark: Element.Mark
        /// How it was found, for Claude.
        let explanation: String
    }

    /// `look` is the image Claude took its positions from, and `now` what the window looks like now.
    static func resolve(_ shapes: [DrawRequest.Shape], from look: Look, now: Screenshot) throws -> [Target] {
        try shapes.map { Target(mark: try mark($0, in: look), explanation: "drawn at your position") }
    }

    private static func mark(_ shape: DrawRequest.Shape, in look: Look) throws -> Element.Mark {
        switch shape.kind {
        case .box, .arrow:
            guard let corners = shape.at, let frame = look.frame(corners) else {
                throw Failure(message: "A \(shape.kind.rawValue) needs `at`: [left, top, right, bottom] in pixels, inside the image.")
            }
            return shape.kind == .box ? .box(frame) : .arrow(frame)
        case .line, .curve:
            let points = (shape.points ?? []).map(look.point)
            guard points.count >= 2, !points.contains(nil) else {
                throw Failure(message: "A \(shape.kind.rawValue) needs `points`: two or more [x, y] in pixels, inside the image.")
            }
            return shape.kind == .line ? .line(points.compactMap { $0 }) : .curve(points.compactMap { $0 })
        }
    }
}
