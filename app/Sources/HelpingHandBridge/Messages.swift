import Foundation

/// What the MCP server can ask the app. There is deliberately no request that
/// starts sharing: only the user can do that, in the system share picker.
public enum BridgeRequest: Codable, Sendable {
    case lookAtScreen(LookRequest)
    case drawOnScreen(DrawRequest)
}

public enum BridgeResponse: Codable, Sendable {
    case picture(PictureReply)
    /// A message Claude can act on.
    case failure(String)
}

/// The arguments of `look_at_screen`.
public struct LookRequest: Codable, Sendable {
    /// Which earlier image `area` is measured in.
    public let image: Int?
    /// `[left, top, right, bottom]` in pixels of that image.
    public let area: [Double]?
}

/// The arguments of `draw_on_screen`.
public struct DrawRequest: Codable, Sendable {
    public struct Shape: Codable, Sendable {
        public enum Kind: String, Codable, Sendable { case box, arrow }

        public let kind: Kind
        /// `[left, top, right, bottom]` in pixels of the image.
        public let at: [Double]
        /// Shown next to the shape.
        public let note: String?
    }

    /// Which earlier image the shapes are measured in.
    public let image: Int
    public let shapes: [Shape]
    /// Whether to add to the earlier drawings instead of replacing them.
    public let keep: Bool?
}

public struct PictureReply: Codable, Sendable {
    /// What the image is, for Claude.
    public let text: String
    public let image: Data
    public let mimeType: String

    public init(text: String, image: Data, mimeType: String) {
        self.text = text
        self.image = image
        self.mimeType = mimeType
    }
}
