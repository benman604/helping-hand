import AppKit

/// One image Claude was shown: the whole window, or an enlarged area of it.
/// Claude gives positions in pixels of a numbered image, so remember what each one showed.
struct Look {
    let screenshot: Screenshot
    /// What it shows, in points of the window.
    let area: CGRect
    let pixelsPerPoint: CGFloat

    /// Larger images may be shrunk before Claude sees them, which would throw its positions off.
    private static let longestSide: CGFloat = 1568
    private static let mostEnlarged: CGFloat = 5
    private static let smallestArea: CGFloat = 40

    init(whole screenshot: Screenshot) {
        self.screenshot = screenshot
        area = screenshot.bounds
        pixelsPerPoint = min(screenshot.scale, Self.longestSide / max(area.width, area.height))
    }

    init(_ screenshot: Screenshot, closeUpOf wanted: CGRect, longestSide: CGFloat = Look.longestSide) {
        self.screenshot = screenshot
        let bounds = screenshot.bounds
        var area = wanted.insetBy(
            dx: min((wanted.width - Self.smallestArea) / 2, 0), dy: min((wanted.height - Self.smallestArea) / 2, 0))
        area.size.width = min(area.width, bounds.width)
        area.size.height = min(area.height, bounds.height)
        area.origin.x = min(max(area.minX, 0), bounds.maxX - area.width)
        area.origin.y = min(max(area.minY, 0), bounds.maxY - area.height)
        self.area = area.integral.intersection(bounds)
        pixelsPerPoint = min(Self.mostEnlarged, longestSide / max(self.area.width, self.area.height))
    }

    /// Converts `[left, top, right, bottom]` in the image to points in the window.
    func frame(_ corners: [Double]) -> CGRect? {
        guard corners.count == 4, corners.allSatisfy(\.isFinite), corners[2] > corners[0], corners[3] > corners[1] else { return nil }
        let frame = CGRect(x: corners[0], y: corners[1], width: corners[2] - corners[0], height: corners[3] - corners[1])
            .applying(CGAffineTransform(scaleX: 1 / pixelsPerPoint, y: 1 / pixelsPerPoint))
            .offsetBy(dx: area.minX, dy: area.minY)
            .intersection(screenshot.bounds)
        return frame.isEmpty ? nil : frame
    }

    /// Converts `[x, y]` in the image to a point in the window.
    func point(_ position: [Double]) -> CGPoint? {
        guard position.count == 2, position.allSatisfy(\.isFinite) else { return nil }
        let point = CGPoint(x: area.minX + position[0] / pixelsPerPoint, y: area.minY + position[1] / pixelsPerPoint)
        // Up to the very edge, and a little rounding.
        return area.insetBy(dx: -1, dy: -1).contains(point) ? point : nil
    }

    func picture(draw: (CGFloat) -> Void = { _ in }) throws -> CGImage {
        try screenshot.picture(of: area, pixelsPerPoint: pixelsPerPoint, draw: draw)
    }
}

/// The latest images Claude was shown, by number.
@MainActor
enum Looks {
    private static let mostKept = 6 // Each holds a full screenshot.
    private static var looks: [Int: Look] = [:]
    private static var last = 0

    static func add(_ look: Look) -> Int {
        last += 1
        looks[last] = look
        looks[last - mostKept] = nil
        return last
    }

    static subscript(id: Int) -> Look? { looks[id] }

    static func removeAll() { looks = [:] }
}
