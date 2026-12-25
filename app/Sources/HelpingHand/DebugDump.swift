import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Saves how the shared window was read to dump/screenshots, to check it.
enum DebugDump {
    enum Failure: LocalizedError {
        case noDumpDirectory

        var errorDescription: String? { "Run the app built by build.sh" }
    }

    /// Writes three files: every element boxed and labeled, the same as text, and the image Claude would get.
    static func save(_ item: SharedItem) async throws {
        // build.sh writes the repo's dump folder into Info.plist.
        guard let dump = Bundle.main.object(forInfoDictionaryKey: "HHDumpDirectory") as? String else {
            throw Failure.noDumpDirectory
        }
        let screenshot = try await Screenshot.take(of: item)
        let elements = try await screenshot.findElements()
        var look = Look(whole: screenshot)

        let folder = URL(fileURLWithPath: dump).appendingPathComponent("screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let name = formatter.string(from: Date())

        let inPixels = elements.scaled(by: look.pixelsPerPoint)
        let plain = try look.picture()
        try write(inPixels.annotate(plain) ?? plain, to: folder.appendingPathComponent(name + ".png"))
        try inPixels.text.write(to: folder.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        try await write(look.pictureForClaude().image, to: folder.appendingPathComponent(name + "-claude.png"))
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Screenshot.Failure.couldNotEncode
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw Screenshot.Failure.couldNotEncode }
    }
}
