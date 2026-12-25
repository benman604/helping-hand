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
        /// In points of the window.
        let frame: CGRect
        /// How it was found, for Claude.
        let explanation: String
    }

    /// `look` is the image Claude took its positions from, and `now` what the window looks like now.
    static func resolve(_ shapes: [DrawRequest.Shape], from look: Look, now: Screenshot) throws -> [Target] {
        try shapes.map { shape in
            guard let frame = look.frame(shape.at) else {
                throw Failure(message: "`at` has to be [left, top, right, bottom] in pixels, inside the image.")
            }
            return Target(frame: frame, explanation: "drawn at your position")
        }
    }
}
