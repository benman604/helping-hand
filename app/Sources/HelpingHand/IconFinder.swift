import CoreGraphics

/// Finds where icons are by their edges, without knowing what they show.
/// An icon is something small that stands out from a flat background.
enum IconFinder {
    // Differences in brightness, out of 255.
    private static let clearEdge = 28
    private static let sameColor = 8

    // In points.
    private static let longSide: ClosedRange<CGFloat> = 7...56
    private static let thinnest: CGFloat = 3
    private static let gap: CGFloat = 3 // Parts of one icon can be this far apart.

    private static let mostStretched: CGFloat = 4 // Its longer side divided by its shorter one.
    private static let flatBackground = 0.8 // How much of its surroundings has to be one color.

    /// Frames are in pixels from the image's top left. `scale` is how many pixels a point is.
    static func find(in image: CGImage, outside text: [CGRect], scale: CGFloat) -> [CGRect] {
        guard let pixels = Pixels(image) else { return [] }
        let width = pixels.width, height = pixels.height

        var mask = edges(of: pixels)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        for frame in text {
            let area = frame.insetBy(dx: -scale, dy: 0).integral.intersection(bounds)
            guard !area.isEmpty else { continue }
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) { mask[y * width + x] = false }
            }
        }
        // Joining keeps the parts of an icon together, but it also chains buttons that are packed
        // tightly into one big shape. So look again without it, and add what is new.
        let joined = closeGaps(in: mask, width: width, height: height, gap: max(Int((gap * scale).rounded()), 1))
        let whole = icons(in: joined, pixels, scale: scale, margin: 2)
        let packed = icons(in: mask, pixels, scale: scale, margin: 1)
        return withoutNested(whole + packed)
    }

    private static func icons(in mask: [Bool], _ pixels: Pixels, scale: CGFloat, margin: CGFloat) -> [CGRect] {
        shapes(in: mask, width: pixels.width, height: pixels.height).filter { frame in
            let long = max(frame.width, frame.height), short = min(frame.width, frame.height)
            return longSide.contains(long / scale) && short >= thinnest * scale && long <= mostStretched * short
                && isOnFlatColor(frame, pixels, margin: Int((margin * scale).rounded()))
        }
    }

    /// Keeps a button, but not the symbol inside it.
    private static func withoutNested(_ frames: [CGRect]) -> [CGRect] {
        var kept: [CGRect] = []
        for frame in frames.sorted(by: { $0.width * $0.height > $1.width * $1.height })
        where !kept.contains(where: { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }) {
            kept.append(frame)
        }
        return kept
    }

    /// Where the color changes clearly within 2 × 2 pixels.
    private static func edges(of pixels: Pixels) -> [Bool] {
        let width = pixels.width, height = pixels.height, row = width * 4
        var mask = [Bool](repeating: false, count: width * height)
        pixels.data.withUnsafeBufferPointer { data in
            for y in 1..<max(height, 1) {
                for x in 1..<max(width, 1) {
                    let i = y * row + x * 4
                    for channel in 0..<3 {
                        let a = data[i + channel], b = data[i + channel - 4], c = data[i + channel - row], d = data[i + channel - row - 4]
                        if Int(max(a, b, c, d)) - Int(min(a, b, c, d)) > clearEdge {
                            mask[y * width + x] = true
                            break
                        }
                    }
                }
            }
        }
        return mask
    }

    /// Fills gaps shorter than `gap`, first along rows and then along columns.
    private static func closeGaps(in mask: [Bool], width: Int, height: Int, gap: Int) -> [Bool] {
        var closed = mask
        func close(start: Int, step: Int, count: Int) {
            var last: Int?
            for position in 0..<count where closed[start + position * step] {
                if let last, position - last > 1, position - last <= gap {
                    for between in last + 1..<position { closed[start + between * step] = true }
                }
                last = position
            }
        }
        for y in 0..<height { close(start: y * width, step: 1, count: width) }
        for x in 0..<width { close(start: x, step: width, count: height) }
        return closed
    }

    /// The bounds of each group of touching pixels.
    private static func shapes(in mask: [Bool], width: Int, height: Int) -> [CGRect] {
        var left = mask
        var stack: [Int] = []
        var frames: [CGRect] = []
        for first in left.indices where left[first] {
            left[first] = false
            stack.append(first)
            var minX = width, maxX = 0, minY = height, maxY = 0
            while let index = stack.popLast() {
                let x = index % width, y = index / width
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for ny in max(y - 1, 0)...min(y + 1, height - 1) {
                    for nx in max(x - 1, 0)...min(x + 1, width - 1) where left[ny * width + nx] {
                        left[ny * width + nx] = false
                        stack.append(ny * width + nx)
                    }
                }
            }
            frames.append(CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        }
        return frames
    }

    private static func isOnFlatColor(_ frame: CGRect, _ pixels: Pixels, margin: Int) -> Bool {
        let left = max(Int(frame.minX) - margin, 0), right = min(Int(frame.maxX) + margin, pixels.width) - 1
        let top = max(Int(frame.minY) - margin, 0), bottom = min(Int(frame.maxY) + margin, pixels.height) - 1
        let border = (left...right).flatMap { [(x: $0, y: top), (x: $0, y: bottom)] }
            + (top...bottom).flatMap { [(x: left, y: $0), (x: right, y: $0)] }
        var isSame = [Bool](repeating: true, count: border.count)
        for channel in 0..<3 {
            let values = border.map { Int(pixels.data[($0.y * pixels.width + $0.x) * 4 + channel]) }
            let median = values.sorted()[values.count / 2]
            for index in values.indices where abs(values[index] - median) > sameColor { isSame[index] = false }
        }
        return Double(isSame.count { $0 }) >= flatBackground * Double(border.count)
    }
}

/// An image as red, green, blue and an unused byte per pixel, from the top left.
private struct Pixels {
    let width: Int
    let height: Int
    let data: [UInt8]

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = data.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isDrawn else { return nil }
        self.data = data
    }
}
