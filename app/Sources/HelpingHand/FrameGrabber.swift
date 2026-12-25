import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// Grabs a single frame from a short-lived stream. SCScreenshotManager requires
/// Screen Recording permission even for picker filters, so it can't be used here.
final class FrameGrabber: NSObject, SCStreamOutput, SCStreamDelegate {
    enum Failure: LocalizedError {
        case timedOut, badFrame

        var errorDescription: String? {
            switch self {
            case .timedOut: "No frame received. The window may be minimized or hidden"
            case .badFrame: "Could not read frame"
            }
        }
    }

    /// Guards `continuation`; all callbacks and the timeout run here.
    private let queue = DispatchQueue(label: "dev.helpinghand.frame-grabber")
    private var continuation: CheckedContinuation<CGImage, Error>?

    static func grab(_ filter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
        let grabber = FrameGrabber()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: grabber)
        try stream.addStreamOutput(grabber, type: .screen, sampleHandlerQueue: grabber.queue)
        defer { stream.stopCapture { _ in } }
        return try await grabber.firstFrame(of: stream)
    }

    private func firstFrame(of stream: SCStream) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.continuation = continuation
                stream.startCapture { error in
                    if let error { self.queue.async { self.finish(.failure(error)) } }
                }
                self.queue.asyncAfter(deadline: .now() + 5) { self.finish(.failure(Failure.timedOut)) }
            }
        }
    }

    private func finish(_ result: Result<CGImage, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Skip idle and blank frames, which carry no image.
        guard continuation != nil,
              let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixels = buffer.imageBuffer else { return }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
        finish(image.map(Result.success) ?? .failure(Failure.badFrame))
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        queue.async { self.finish(.failure(error)) }
    }
}
