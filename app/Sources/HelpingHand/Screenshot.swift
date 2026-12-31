import AppKit
import HelpingHandBridge
import ScreenCaptureKit

/// What the shared window or display looked like at one moment.
struct Screenshot: @unchecked Sendable {
    enum Failure: LocalizedError {
        case couldNotEncode
        /// macOS forgot what the user picked. It only keeps that in the memory of its capture service,
        /// which it quits when nothing was captured for a while and memory runs low.
        case shareExpired

        var errorDescription: String? {
            switch self {
            case .couldNotEncode: "Could not encode the image"
            case .shareExpired: "macOS ended the sharing after a while without use. Share it again"
            }
        }
    }

    let source: SharedItem.Source
    let title: String
    let image: CGImage
    /// How many pixels a point is.
    let scale: CGFloat
    /// In points, like everything that is placed on the window.
    let size: CGSize

    static func take(of item: SharedItem) async throws -> Screenshot {
        // Only captures of a whole display include our own windows.
        var isDisplay = false
        if case .display = item.id { isDisplay = true }
        if isDisplay { await BorderController.shared.hideDrawings(true) }
        do {
            let screenshot = try await capture(item)
            if isDisplay { await BorderController.shared.hideDrawings(false) }
            return screenshot
        } catch {
            if isDisplay { await BorderController.shared.hideDrawings(false) }
            guard (error as? SCStreamError)?.code == .userDeclined else { throw error }
            await AppState.shared.expire(item)
            throw Failure.shareExpired
        }
    }

    private static func capture(_ item: SharedItem) async throws -> Screenshot {
        let config = SCStreamConfiguration()
        let size = item.currentSize
        let scale = CGFloat(item.filter.pointPixelScale)
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await FrameGrabber.grab(item.filter, configuration: config)
        return Screenshot(source: item.id, title: item.title, image: image, scale: scale, size: size)
    }

    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    /// Cuts out an area and resizes it, optionally with something drawn on top. `draw` works in
    /// points from the window's top left, and gets how many pixels a point is.
    func picture(of area: CGRect, pixelsPerPoint: CGFloat, draw: (CGFloat) -> Void = { _ in }) throws -> CGImage {
        let width = Int((area.width * pixelsPerPoint).rounded()), height = Int((area.height * pixelsPerPoint).rounded())
        let pixels = area.applying(CGAffineTransform(scaleX: scale, y: scale))
        guard let cropped = image.cropping(to: pixels), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure.couldNotEncode }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))

        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: pixelsPerPoint, y: -pixelsPerPoint)
        context.translateBy(x: -area.minX, y: -area.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(pixelsPerPoint)
        NSGraphicsContext.restoreGraphicsState()

        guard let picture = context.makeImage() else { throw Failure.couldNotEncode }
        return picture
    }
}

extension PictureReply {
    /// PNG keeps text crisp, but photos and videos get too big for one message.
    private static let maxPNGSize = 3_000_000

    init(_ image: CGImage, text: String) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        if let png = bitmap.representation(using: .png, properties: [:]), png.count <= Self.maxPNGSize {
            self.init(text: text, image: png, mimeType: "image/png")
        } else if let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            self.init(text: text, image: jpeg, mimeType: "image/jpeg")
        } else {
            throw Screenshot.Failure.couldNotEncode
        }
    }
}
