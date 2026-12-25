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

    /// Saves what Claude would get: the image with every element boxed, and next to it the text.
    static func save(_ item: SharedItem) async throws {
        // build.sh writes the repo's dump folder into Info.plist.
        guard let dump = Bundle.main.object(forInfoDictionaryKey: "HHDumpDirectory") as? String else {
            throw Failure.noDumpDirectory
        }
        let view = try await look(at: item)
        let image = view.elements.annotate(view.image) ?? view.image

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
        try view.elements.text.write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
    }

    /// Longest side of images sent to Claude, in pixels. Larger ones cost more
    /// tokens and may be rejected.
    private static let maxReplySide: CGFloat = 2000
    /// PNG keeps text crisp, but photos and videos get too big for one message.
    private static let maxPNGSize = 3_000_000

    static func reply(for item: SharedItem) async throws -> ScreenshotReply {
        let view = try await look(at: item)
        let image = view.image
        let bitmap = NSBitmapImageRep(cgImage: image)
        var data = bitmap.representation(using: .png, properties: [:])
        var mimeType = "image/png"
        if data.map({ $0.count > maxPNGSize }) ?? true {
            data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            mimeType = "image/jpeg"
        }
        guard let data else { throw Failure.writeFailed }
        return ScreenshotReply(
            title: item.title, image: data, mimeType: mimeType, width: image.width, height: image.height, elements: view.elements.text)
    }

    // MARK: Looking

    private struct View {
        let image: CGImage
        let elements: ElementList
    }

    private static func look(at item: SharedItem) async throws -> View {
        let scale = CGFloat(item.filter.pointPixelScale)
        let full = try await capture(item, scale: scale)
        // Takes a while, so keep it off Swift's cooperative threads.
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try parse(full, scale: scale) })
            }
        }
    }

    /// Reads the image at full size, then shrinks it for Claude.
    private static func parse(_ full: CGImage, scale: CGFloat) throws -> View {
        let elements = try ElementList(readFrom: full, scale: scale)
        let factor = maxReplySide / CGFloat(max(full.width, full.height))
        guard factor < 1 else { return View(image: full, elements: elements) }
        let size = CGSize(width: (CGFloat(full.width) * factor).rounded(), height: (CGFloat(full.height) * factor).rounded())
        guard let image = full.resized(to: size) else { throw Failure.writeFailed }
        return View(image: image, elements: elements.scaled(by: factor))
    }

    private static func capture(_ item: SharedItem, scale: CGFloat) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let size = item.currentSize
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await FrameGrabber.grab(item.filter, configuration: config)
    }
}
