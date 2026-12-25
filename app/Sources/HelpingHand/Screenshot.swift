import AppKit
import HelpingHandBridge
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Screenshot {
    enum Failure: LocalizedError {
        case noDumpDirectory, writeFailed

        var errorDescription: String? {
            switch self {
            case .noDumpDirectory: "Run the app built by build.sh"
            case .writeFailed: "Could not encode the image"
            }
        }
    }

    static func save(_ item: SharedItem) async throws -> URL {
        // build.sh writes the repo's dump folder into Info.plist.
        guard let dump = Bundle.main.object(forInfoDictionaryKey: "HHDumpDirectory") as? String else {
            throw Failure.noDumpDirectory
        }
        let image = try await capture(item)

        let folder = URL(fileURLWithPath: dump).appendingPathComponent("screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let url = folder.appendingPathComponent(formatter.string(from: Date()) + ".png")

        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.writeFailed
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw Failure.writeFailed }
        return url
    }

    /// Longest side of images sent to Claude, in pixels. Larger ones cost more
    /// tokens and may be rejected.
    private static let maxReplySide: CGFloat = 2000
    /// PNG keeps text crisp, but photos and videos get too big for one message.
    private static let maxPNGSize = 3_000_000

    static func reply(for item: SharedItem) async throws -> ScreenshotReply {
        let image = try await capture(item, maxSide: maxReplySide)
        let bitmap = NSBitmapImageRep(cgImage: image)
        var data = bitmap.representation(using: .png, properties: [:])
        var mimeType = "image/png"
        if data.map({ $0.count > maxPNGSize }) ?? true {
            data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            mimeType = "image/jpeg"
        }
        guard let data else { throw Failure.writeFailed }
        return ScreenshotReply(title: item.title, image: data, mimeType: mimeType, width: image.width, height: image.height)
    }

    private static func capture(_ item: SharedItem, maxSide: CGFloat = .infinity) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let size = item.filter.contentRect.size
        let scale = min(CGFloat(item.filter.pointPixelScale), maxSide / max(size.width, size.height, 1))
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await FrameGrabber.grab(item.filter, configuration: config)
    }
}
