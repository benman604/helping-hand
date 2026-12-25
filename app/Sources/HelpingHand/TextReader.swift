import AppKit
import Vision

/// Reads the text in a screenshot with macOS's text recognition.
enum TextReader {
    /// Text on one line, in pixels from the image's top left.
    struct Line {
        struct Word {
            let text: String
            let frame: CGRect
        }

        var words: [Word]
        var text: String { words.map(\.text).joined(separator: " ") }
        var frame: CGRect { words.dropFirst().reduce(words[0].frame) { $0.union($1.frame) } }
    }

    /// macOS misreads small text in large images, so read them in tiles of about this size, in points.
    private static let tileSize: CGFloat = 1000
    private static let mostTiles = 4 // Per side.
    /// How far neighboring tiles overlap, in points. Words up to this long are whole in one of them.
    private static let overlap: CGFloat = 200

    /// macOS takes up to half a minute to prepare its text model the first time a
    /// new build uses it, so get that over with before anyone is waiting.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let image = NSImage(size: NSSize(width: 200, height: 50), flipped: false) { frame in
                NSColor.white.setFill()
                frame.fill()
                NSAttributedString(string: "Helping Hand", attributes: [.font: NSFont.systemFont(ofSize: 20)])
                    .draw(at: NSPoint(x: 20, y: 12))
                return true
            }
            if let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { _ = try? read(image, scale: 1) }
        }
    }

    /// `scale` is how many pixels a point is.
    static func read(_ image: CGImage, scale: CGFloat) throws -> [Line] {
        let columns = spans(CGFloat(image.width), scale), rows = spans(CGFloat(image.height), scale)
        let tiles = rows.flatMap { row in columns.map { CGRect(x: $0.lowerBound, y: row.lowerBound, width: $0.upperBound - $0.lowerBound, height: row.upperBound - row.lowerBound) } }

        var results = [Result<[Line], Error>](repeating: .success([]), count: tiles.count)
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: tiles.count) { index in
                slots[index] = Result { try recognize(image, tile: tiles[index], scale: scale) }
            }
        }
        let found = try results.map { try $0.get() }

        // First join lines across the tiles of a row, then drop what two rows both read.
        var lines: [Line] = []
        for row in rows.indices {
            var joined: [Line] = []
            for column in columns.indices {
                let next = found[row * columns.count + column]
                guard column > 0 else { joined = next; continue }
                joined = join(joined, next, seam: (columns[column].lowerBound + columns[column - 1].upperBound) / 2)
            }
            for line in joined {
                guard let index = lines.firstIndex(where: { isSameRow($0.frame, line.frame) && overlapsWidely($0.frame, line.frame) }) else {
                    lines.append(line)
                    continue
                }
                // A line cut by a tile's edge is lower than the whole one.
                if line.frame.height > lines[index].frame.height { lines[index] = line }
            }
        }
        return lines
    }

    private static func spans(_ length: CGFloat, _ scale: CGFloat) -> [ClosedRange<CGFloat>] {
        let count = min(max(Int((length / (tileSize * scale)).rounded(.up)), 1), mostTiles)
        let step = length / CGFloat(count), margin = overlap / 2 * scale
        return (0..<count).map { index in
            let start = (CGFloat(index) * step - margin).rounded(), end = (CGFloat(index + 1) * step + margin).rounded()
            return max(start, 0)...min(end, length)
        }
    }

    /// Takes words before the seam from the left tile, and the rest from the right one.
    private static func join(_ left: [Line], _ right: [Line], seam: CGFloat) -> [Line] {
        var rest = right
        var lines: [Line] = []
        for var line in left {
            let index = rest.firstIndex { other in
                isSameRow(line.frame, other.frame) && line.frame.maxX > other.frame.minX && line.frame.minX < other.frame.maxX
            }
            if let index {
                line.words = line.words.filter { $0.frame.midX < seam }
                let end = line.words.last?.frame.maxX ?? -.infinity
                line.words += rest.remove(at: index).words.filter { $0.frame.midX > end }
            }
            if !line.words.isEmpty { lines.append(line) }
        }
        return lines + rest
    }

    private static func isSameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2
    }

    private static func overlapsWidely(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxX, b.maxX) - max(a.minX, b.minX) > min(a.width, b.width) / 2
    }

    // MARK: One tile

    private static func recognize(_ image: CGImage, tile: CGRect, scale: CGFloat) throws -> [Line] {
        guard let cropped = image.cropping(to: tile) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // It breaks up names such as Cylinder.007.
        // Small text from a display that isn't Retina is read better enlarged.
        try VNImageRequestHandler(cgImage: scale < 2 ? enlarge(cropped) : cropped).perform([request])

        return (request.results ?? []).compactMap { result in
            guard let candidate = result.topCandidates(1).first else { return nil }
            let text = candidate.string
            let words = text.split(whereSeparator: \.isWhitespace).map { word in
                let box = (try? candidate.boundingBox(for: word.startIndex..<word.endIndex))??.boundingBox ?? result.boundingBox
                // Vision measures from the bottom left, as a fraction of the tile.
                return Line.Word(text: String(word), frame: CGRect(
                    x: tile.minX + box.minX * tile.width, y: tile.minY + (1 - box.maxY) * tile.height,
                    width: box.width * tile.width, height: box.height * tile.height))
            }
            return words.isEmpty ? nil : Line(words: words)
        }
    }

    private static func enlarge(_ image: CGImage) -> CGImage {
        image.resized(to: CGSize(width: image.width * 2, height: image.height * 2)) ?? image
    }
}

extension CGImage {
    func resized(to size: CGSize) -> CGImage? {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(self, in: CGRect(origin: .zero, size: size))
        return context?.makeImage()
    }
}
