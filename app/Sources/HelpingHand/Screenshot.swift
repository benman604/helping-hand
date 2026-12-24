import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Screenshot {
    enum Failure: LocalizedError {
        case noDumpDirectory, writeFailed

        var errorDescription: String? {
            switch self {
            case .noDumpDirectory: "Run the app built by build.sh"
            case .writeFailed: "Could not write PNG"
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

    private static func capture(_ item: SharedItem) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let scale = CGFloat(item.filter.pointPixelScale)
        config.width = Int(item.filter.contentRect.width * scale)
        config.height = Int(item.filter.contentRect.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await FrameGrabber.grab(item.filter, configuration: config)
    }
}
