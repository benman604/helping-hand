import CoreGraphics

extension Look {
    /// The image to send, and anything Claude should know about it.
    mutating func pictureForClaude() async throws -> (image: CGImage, hint: String?) {
        (try picture(), nil)
    }
}
