import AppKit

/// Finds a spot for the note of each shape. It scores a fixed set of spots around the shape and takes
/// the best: one that covers no other drawing, hides little of the window, and is close.
struct Labels {
    /// How far from the shape to look.
    private static let gaps: [CGFloat] = [5, 24, 50, 90, 150]
    /// Notes further away than this get a line to their shape.
    private static let farthestWithoutLeader: CGFloat = 12
    /// Kept free around notes.
    private static let margin: CGFloat = 3
    /// Notes affect each other, so go over them again until nothing changes.
    private static let mostRounds = 4

    /// Costs, compared to 1 for hiding a spot full of text.
    private enum Cost {
        static let conflict: CGFloat = 10
        static let perPoint: CGFloat = 0.004
        static let leader: CGFloat = 0.1
        /// Being closer to another shape than to its own.
        static let ambiguous: CGFloat = 0.4
        static let insideShape: CGFloat = 0.3
        static let leaderCrossing: CGFloat = 0.5
        /// Settles ties: prefer below, and centered.
        static let sideways: CGFloat = 0.02
    }

    private struct Shape {
        let element: Element
        let outline: [CGPoint]
        let frame: CGRect
        /// What the user needs to see, unless it is so large that a note inside hides little of it.
        let target: CGRect?
        let interior: CGRect?
    }

    private let bounds: CGRect
    private let detail: DetailMap
    private let shapes: [Shape]
    private let strokes: [[CGPoint]]
    private let covered: [CGRect]
    private var labels: [Element.Label?]

    /// `covered` is what lies on top of the window, such as the step guide.
    static func place(_ elements: [Element], around strokes: [Stroke], covered: [CGRect], on screenshot: Screenshot) -> [Element] {
        guard elements.contains(where: \.hasNote) else { return elements }
        var labels = Labels(elements, strokes: strokes, covered: covered, screenshot: screenshot)
        labels.findSpots()
        return zip(elements, labels.labels).map { element, label in
            var element = element
            element.label = label
            return element
        }
    }

    private init(_ elements: [Element], strokes: [Stroke], covered: [CGRect], screenshot: Screenshot) {
        let bounds = screenshot.bounds
        self.bounds = bounds
        detail = DetailMap(screenshot)
        shapes = elements.map { element in
            let outline = element.outline(in: bounds)
            let target = element.mark.frame
            let isPath = switch element.mark { case .line, .curve: true; case .box, .arrow: false }
            let isLarge = target.height > 40 && target.width * target.height > bounds.width * bounds.height * 0.05
            return Shape(
                element: element, outline: outline, frame: element.anchorFrame(in: bounds),
                target: isPath || isLarge ? nil : target,
                interior: element.mark.isClosed && (isPath || isLarge) ? target : nil)
        }
        self.strokes = strokes.map { $0.path.sampled() }
        self.covered = covered
        labels = elements.map { _ in nil }
    }

    private mutating func findSpots() {
        for _ in 0..<Self.mostRounds {
            var hasChanged = false
            for index in shapes.indices {
                guard let size = shapes[index].element.noteSize(in: bounds) else { continue }
                let best = spots(for: size, around: shapes[index])
                    .map { score($0.bubble, for: index, extra: $0.extra) }
                    .min { $0.cost < $1.cost }
                if best?.label.bubble != labels[index]?.bubble { hasChanged = true }
                labels[index] = best?.label
            }
            if !hasChanged { break }
        }
    }

    /// On all sides of the shape, close and further away, moved inside the window where needed.
    private func spots(for size: CGSize, around shape: Shape) -> [(bubble: CGRect, extra: CGFloat)] {
        let frame = shape.frame
        var spots: [(origin: CGPoint, extra: CGFloat)] = []
        for gap in Self.gaps {
            for (y, side) in [(frame.maxY + gap, 0), (frame.minY - gap - size.height, 1)] {
                for x in [frame.minX, frame.midX - size.width / 2, frame.maxX - size.width] {
                    spots.append((CGPoint(x: x, y: y), CGFloat(side) * Cost.sideways))
                }
            }
            for x in [frame.maxX + gap, frame.minX - gap - size.width] {
                for step in -3...3 {
                    let y = frame.midY - size.height / 2 + CGFloat(step) * (size.height + 6)
                    spots.append((CGPoint(x: x, y: y), CGFloat(1 + abs(step)) * Cost.sideways))
                }
            }
        }
        if let inside = shape.interior?.insetBy(dx: 10, dy: 10), inside.width > size.width, inside.height > size.height {
            for x in [inside.minX, inside.maxX - size.width] {
                for y in [inside.minY, inside.maxY - size.height] { spots.append((CGPoint(x: x, y: y), 0)) }
            }
        }
        let room = bounds.insetBy(dx: 4, dy: 4)
        return spots.map { spot in
            let x = max(min(spot.origin.x, room.maxX - size.width), room.minX)
            let y = max(min(spot.origin.y, room.maxY - size.height), room.minY)
            return (CGRect(origin: CGPoint(x: x, y: y), size: size), spot.extra)
        }
    }

    /// Lower is better.
    private func score(_ bubble: CGRect, for index: Int, extra: CGFloat) -> (label: Element.Label, cost: CGFloat) {
        let area = bubble.insetBy(dx: -Self.margin, dy: -Self.margin)
        var cost = extra + detail.amount(in: area)

        // Never cover another drawing, unless there is no other way.
        var conflicts = covered.filter(area.intersects).count
        conflicts += strokes.filter { $0.contains(where: area.contains) }.count
        for (other, shape) in shapes.enumerated() {
            if shape.target.map(area.intersects) == true || shape.outline.contains(where: area.contains) { conflicts += 1 }
            if shape.interior.map(area.intersects) == true { cost += Cost.insideShape }
            if other != index, let label = labels[other] {
                if area.intersects(label.bubble) || label.leader?.contains(where: area.contains) == true { conflicts += 1 }
            }
        }
        cost += CGFloat(conflicts) * Cost.conflict

        let anchors = shapes[index].element.anchors(from: shapes[index].outline)
        let (anchor, distance) = Self.nearest(anchors, to: bubble)
        cost += distance * Cost.perPoint
        let isAmbiguous = shapes.enumerated().contains { other, shape in
            other != index && Self.nearest(shape.outline, to: bubble).distance < distance + 6
        }
        guard distance > Self.farthestWithoutLeader else {
            return (Element.Label(bubble: bubble, leader: nil), cost + (isAmbiguous ? Cost.ambiguous : 0))
        }

        let leader = CGPoint.line(from: anchor, to: anchor.moved(into: bubble))
        cost += Cost.leader
        for (other, shape) in shapes.enumerated() where other != index {
            let isCrossing = shape.target.map { leader.contains(where: $0.contains) } == true
                || labels[other].map { leader.contains(where: $0.bubble.contains) } == true
            if isCrossing { cost += Cost.leaderCrossing }
        }
        return (Element.Label(bubble: bubble, leader: leader), cost)
    }

    /// Of those equally close, the one that is closest to the middle of the note.
    private static func nearest(_ points: [CGPoint], to bubble: CGRect) -> (point: CGPoint, distance: CGFloat) {
        var best = (point: CGPoint(x: bubble.midX, y: bubble.midY), distance: CGFloat.infinity), lowest = CGFloat.infinity
        for point in points {
            let edge = point.moved(into: bubble)
            let distance = hypot(point.x - edge.x, point.y - edge.y)
            let rank = distance + 0.01 * hypot(point.x - bubble.midX, point.y - bubble.midY)
            if rank < lowest { (best, lowest) = ((point, distance), rank) }
        }
        return best
    }
}

/// How much there is to see in each part of a screenshot. Text, icons and outlines change sharply from
/// one pixel to the next, while empty panels and soft gradients don't.
struct DetailMap {
    /// Out of 255. Low enough for gray text on gray.
    private static let sharpChange = 10
    /// The part of an area that changes sharply when it is full of text.
    private static let full: CGFloat = 0.25

    private let width: Int, height: Int
    /// For each pixel, the number of sharp changes above and left of it, to count any area quickly.
    private let sums: [Int32]

    /// At one pixel per point.
    init(_ screenshot: Screenshot) {
        let width = Int(screenshot.size.width), height = Int(screenshot.size.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(screenshot.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var sums = [Int32](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var row: Int32 = 0
            for x in 0..<width {
                let i = y * width + x, pixel = Int(pixels[i])
                let isSharp = (x + 1 < width && abs(pixel - Int(pixels[i + 1])) > Self.sharpChange)
                    || (y + 1 < height && abs(pixel - Int(pixels[i + width])) > Self.sharpChange)
                if isSharp { row += 1 }
                sums[(y + 1) * (width + 1) + x + 1] = sums[y * (width + 1) + x + 1] + row
            }
        }
        (self.width, self.height, self.sums) = (width, height, sums)
    }

    /// From 0 for an empty area to 1 for one full of text.
    func amount(in area: CGRect) -> CGFloat {
        let left = min(max(Int(area.minX), 0), width), right = min(max(Int(area.maxX.rounded(.up)), 0), width)
        let top = min(max(Int(area.minY), 0), height), bottom = min(max(Int(area.maxY.rounded(.up)), 0), height)
        guard right > left, bottom > top else { return 0 }
        func sum(_ x: Int, _ y: Int) -> Int32 { sums[y * (width + 1) + x] }
        let changes = sum(right, bottom) - sum(left, bottom) - sum(right, top) + sum(left, top)
        return min(CGFloat(changes) / CGFloat((right - left) * (bottom - top)) / Self.full, 1)
    }
}

extension CGPoint {
    /// The closest point of an area.
    func moved(into area: CGRect) -> CGPoint {
        CGPoint(x: min(max(x, area.minX), area.maxX), y: min(max(y, area.minY), area.maxY))
    }

    /// Points on the way, close enough together to notice anything they run into.
    static func line(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let steps = max(1, Int((hypot(end.x - start.x, end.y - start.y) / 4).rounded(.up)))
        return (0...steps).map { step in
            let part = CGFloat(step) / CGFloat(steps)
            return CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
        }
    }
}

extension NSBezierPath {
    /// Points all along the path.
    func sampled() -> [CGPoint] {
        let path = flattened
        var points: [CGPoint] = [], start = CGPoint.zero, last = CGPoint.zero
        for index in 0..<path.elementCount {
            var to = [CGPoint](repeating: .zero, count: 3)
            switch path.element(at: index, associatedPoints: &to) {
            case .moveTo:
                (start, last) = (to[0], to[0])
                points.append(to[0])
            case .closePath:
                points += CGPoint.line(from: last, to: start)
                last = start
            default:
                points += CGPoint.line(from: last, to: to[0])
                last = to[0]
            }
        }
        return points
    }
}
