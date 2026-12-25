import AppKit

/// Something on a screenshot that Claude can point at.
struct ScreenElement {
    let id: Int
    /// What it says. Icons have none, since only their place is known.
    let label: String?
    /// In pixels from the image's top left.
    let frame: CGRect

    var kind: String { label == nil ? "icon" : "text" }
}

/// The text and icons found on a screenshot.
struct ElementList {
    let elements: [ScreenElement]
    let isPartial: Bool

    private static let mostElements = 700 // Keeps the list within Claude's limit for tool results.
    private static let longestLabel = 100

    /// Takes a while, so call it off the main thread. `scale` is how many pixels a point is.
    init(readFrom image: CGImage, scale: CGFloat) throws {
        // What is dropped here is usually an icon that was misread, so leave it to the icon finder.
        let texts = try TextReader.read(image, scale: scale).compactMap { line in
            Self.clean(line.text).map { (label: $0, frame: line.frame) }
        }
        let icons = IconFinder.find(in: image, outside: texts.map(\.frame), scale: scale)
        var found: [(label: String?, frame: CGRect)] = texts.map { ($0.label, $0.frame) } + icons.map { (nil, $0) }

        isPartial = found.count > Self.mostElements
        if isPartial {
            // Long text such as paragraphs matters least.
            found = Array(found.sorted { ($0.label?.count ?? 0) < ($1.label?.count ?? 0) }.prefix(Self.mostElements))
        }
        elements = Self.inReadingOrder(found, rowHeight: 5 * scale).enumerated().map { index, item in
            ScreenElement(id: index + 1, label: item.label, frame: item.frame)
        }
    }

    private init(elements: [ScreenElement], isPartial: Bool) {
        self.elements = elements
        self.isPartial = isPartial
    }

    /// For the same screenshot at another size.
    func scaled(by factor: CGFloat) -> ElementList {
        let transform = CGAffineTransform(scaleX: factor, y: factor)
        return ElementList(
            elements: elements.map { ScreenElement(id: $0.id, label: $0.label, frame: $0.frame.applying(transform)) },
            isPartial: isPartial)
    }

    /// Removes icons that were read as characters around a label, such as the arrow of a dropdown.
    private static func clean(_ text: String) -> String? {
        let label = text
            .replacingOccurrences(of: #"^(?![-+.]\w)[^\w("'{\[]+(?=.)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^[vV] | [vV]$|[\s•·>›|]+$"#, with: "", options: .regularExpression)
        // A lone letter can be an axis or a color channel, but the others are nearly always misread icons.
        guard label.range(of: #"\w\w|\d|^[XYZWRGBAHS]$"#, options: .regularExpression) != nil else { return nil }
        return label.count > longestLabel ? label.prefix(longestLabel) + "…" : label
    }

    /// Row by row, from the left.
    private static func inReadingOrder(
        _ items: [(label: String?, frame: CGRect)], rowHeight: CGFloat
    ) -> [(label: String?, frame: CGRect)] {
        var rows: [[(label: String?, frame: CGRect)]] = []
        for item in items.sorted(by: { $0.frame.midY < $1.frame.midY }) {
            if let first = rows.last?.first, item.frame.midY - first.frame.midY < rowHeight {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.flatMap { $0.sorted { $0.frame.minX < $1.frame.minX } }
    }

    /// What Claude reads. One element per line, such as `[12] text "Share" @ 40,8 64x28`.
    var text: String {
        var lines = ["Text and icons found in the image, as [id] kind \"label\" @ left,top widthxheight in pixels:"]
        lines += elements.map { element in
            let label = element.label.map { " \"\($0)\"" } ?? ""
            let frame = element.frame
            return "[\(element.id)] \(element.kind)\(label) @ \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        }
        if isPartial { lines.append("There was too much to list. Use the image for the rest.") }
        return lines.joined(separator: "\n")
    }

    /// Boxes every element: green for text, orange for icons.
    func annotate(_ image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        // Measure from the top left, like the frames do.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

        for element in elements {
            color(of: element).setStroke()
            let outline = NSBezierPath(rect: element.frame.insetBy(dx: 0.75, dy: 0.75))
            outline.lineWidth = 1.5
            outline.stroke()
        }
        // On top of all boxes, so they stay readable.
        for element in elements { drawTag(for: element, in: size) }
        return context.makeImage()
    }

    private func color(of element: ScreenElement) -> NSColor { element.label == nil ? .systemOrange : .systemGreen }

    private func drawTag(for element: ScreenElement, in size: CGSize) {
        let label = element.label.map { $0.count > 24 ? $0.prefix(24) + "…" : $0 }
        let tag = NSAttributedString(
            string: [String(element.id), label].compactMap { $0 }.joined(separator: " "),
            attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.black])
        let tagSize = tag.size()
        // Just above the box, or inside it at the top of the image.
        let frame = element.frame
        let origin = CGPoint(
            x: max(min(frame.minX, size.width - tagSize.width - 4), 0),
            y: frame.minY >= tagSize.height ? frame.minY - tagSize.height : frame.minY)
        color(of: element).withAlphaComponent(0.85).setFill()
        CGRect(origin: origin, size: CGSize(width: tagSize.width + 4, height: tagSize.height)).fill()
        tag.draw(at: CGPoint(x: origin.x + 2, y: origin.y))
    }
}
