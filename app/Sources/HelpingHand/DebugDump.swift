import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Shows sample drawings and a sample step, and saves what Claude would get to dump/screenshots
/// with the drawings in it, to check all of them.
enum DebugDump {
    enum Failure: LocalizedError {
        case noDumpDirectory

        var errorDescription: String? { "Run the app built by build.sh" }
    }

    @MainActor
    static func save(_ item: SharedItem) async throws {
        // Open it first, so the labels stay out from under it.
        Guide.shared.showSample(SampleDrawings.instruction)
        let screenshot = try await Screenshot.take(of: item)
        // The user may have stopped or switched in the meantime.
        guard AppState.shared.current?.id == item.id else { return }
        AppState.shared.show(SampleDrawings.make(in: screenshot.size), on: screenshot)

        // build.sh writes the repo's dump folder into Info.plist.
        guard let dump = Bundle.main.object(forInfoDictionaryKey: "HHDumpDirectory") as? String else {
            throw Failure.noDumpDirectory
        }

        let folder = URL(fileURLWithPath: dump).appendingPathComponent("screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let name = formatter.string(from: Date())

        let drawings = AppState.shared.drawings, strokes = AppState.shared.strokes
        let picture = try Look(whole: screenshot).picture { _ in
            for drawing in drawings { drawing.draw(in: screenshot.bounds) }
            for stroke in strokes { stroke.draw() }
        }
        try write(picture, to: folder.appendingPathComponent(name + "-claude.png"))
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Screenshot.Failure.couldNotEncode
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw Screenshot.Failure.couldNotEncode }
    }
}
