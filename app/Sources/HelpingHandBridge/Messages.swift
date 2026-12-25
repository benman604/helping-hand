import Foundation

/// What the MCP server can ask the app. There is deliberately no request that
/// starts sharing: only the user can do that, in the system share picker.
public enum BridgeRequest: String, Codable, Sendable {
    case lookAtScreen
}

public enum BridgeResponse: Codable, Sendable {
    case screenshot(ScreenshotReply)
    /// A message Claude can act on.
    case failure(String)
}

public struct ScreenshotReply: Codable, Sendable {
    public let title: String
    public let image: Data
    public let mimeType: String
    public let width: Int
    public let height: Int
    /// The text and icons found in the image, one per line.
    public let elements: String

    public init(title: String, image: Data, mimeType: String, width: Int, height: Int, elements: String) {
        self.title = title
        self.image = image
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.elements = elements
    }
}
