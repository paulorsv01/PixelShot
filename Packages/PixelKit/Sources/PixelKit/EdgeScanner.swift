/// Follows a line of pixels to where another thing begins.
///
/// A fixed difference from the first pixel stops halfway in a gradient or a shadow, and walks over a card that is barely lighter
/// than its page. This compares each pixel with the ones right before it, because an edge is a jump and a gradient is a slope. A
/// jump that is too small to be sure of has to go on to both sides of the line, or it is noise.
struct EdgeScanner {
    private struct Color {
        var (r, g, b): (Int, Int, Int)

        /// Squared, and with the weights of the eye. A step of one in all three channels is 10.
        @inline(__always) func distance(to other: Color) -> Int {
            let (dr, dg, db) = (r - other.r, g - other.g, b - other.b)
            return 3 * dr * dr + 6 * dg * dg + db * db
        }

        /// Quarters of a step, so that an average doesn't lose what is less than one.
        @inline(__always) var inQuarters: Color { Color(r: r << 2, g: g << 2, b: b << 2) }

        @inline(__always) func averaged(with other: Color) -> Color {
            Color(r: (r + other.r + 1) >> 1, g: (g + other.g + 1) >> 1, b: (b + other.b + 1) >> 1)
        }
    }

    /// Differences between grays, which `Color.distance` gives squared.
    private struct Limits {
        /// From one pixel to the next, this much is only a slope.
        let slope: Int
        /// This much is an edge if it goes on to the sides, from what came before and between neighbours.
        let faintFromGround, faint: Int
        /// This much always is one.
        let clearFromGround, clear: Int
        /// Even a slope ends once it is this far from what came before.
        let drift: Int
        /// Fainter edges need more pixels to be told from noise.
        let looksWider: Bool

        init(_ sensitivity: EdgeDetector.Sensitivity) {
            func step(_ gray: Double) -> Int { Int((10 * gray * gray).rounded()) }
            func quarters(_ gray: Double) -> Int { Int((160 * gray * gray).rounded()) }
            switch sensitivity {
            case .low:
                (slope, faintFromGround, faint) = (step(6), quarters(21), step(21))
                (clearFromGround, clear, drift, looksWider) = (quarters(21), step(21), quarters(26), false)
            case .medium:
                (slope, faintFromGround, faint) = (step(4.5), quarters(5.5), step(5.2))
                (clearFromGround, clear, drift, looksWider) = (quarters(11), step(11), quarters(12), false)
            case .high:
                (slope, faintFromGround, faint) = (step(2.5), quarters(3.5), step(3.5))
                (clearFromGround, clear, drift, looksWider) = (quarters(8.5), step(8.5), quarters(7), true)
            }
        }
    }

    private let pixels: UnsafeRawPointer
    private let width: Int
    private let height: Int
    private let limits: Limits

    /// The scanner reads the bytes without checking every index, so it only exists while they are held.
    static func scan<Result>(_ buffer: PixelBuffer, _ sensitivity: EdgeDetector.Sensitivity, _ work: (EdgeScanner) -> Result) -> Result {
        buffer.bytes.withUnsafeBytes { bytes in
            work(EdgeScanner(pixels: bytes.baseAddress!, width: buffer.width, height: buffer.height, limits: Limits(sensitivity)))
        }
    }

    /// How many pixels after a point belong with it.
    func reach(from point: PixelPoint, dx: Int, dy: Int) -> Int {
        let room = dx < 0 ? point.x : dx > 0 ? width - 1 - point.x : dy < 0 ? point.y : height - 1 - point.y
        return steps(fromX: point.x, y: point.y, dx: dx, dy: dy, atMost: room)
    }

    /// Whether one pixel begins something that the one before it isn't part of.
    func isStep(x: Int, y: Int, dx: Int, dy: Int) -> Bool {
        let (before, after) = (color(x - dx, y - dy), color(x, y))
        let distance = after.distance(to: before)
        if distance <= limits.slope { return false }
        if distance > limits.clear { return true }
        guard distance * 16 > limits.faintFromGround else { return false }
        return faintEdge(x: x, y: y, dx: dx, dy: dy, ground: before.inQuarters) == nil
    }

    /// Shrinks an area to what is in it, wherever its corner is.
    func object(in area: PixelRect) -> PixelRect? {
        var (minX, minY, maxX, maxY) = (area.x, area.y, area.maxX, area.maxY)
        func rowIsEmpty(_ y: Int, after dy: Int) -> Bool {
            !hasEdge(fromX: area.x, y: y, dx: 1, dy: 0, length: area.width, after: (0, dy))
        }
        while minY < maxY, rowIsEmpty(minY, after: minY > area.y ? 1 : 0) { minY += 1 }
        while maxY > minY, rowIsEmpty(maxY - 1, after: maxY < area.maxY ? -1 : 0) { maxY -= 1 }
        guard minY < maxY else { return nil }

        // With an empty row on each side, a column also shows where something begins that fills all of it.
        let (top, bottom) = (max(area.y, minY - 1), min(area.maxY, maxY + 1))
        func columnIsEmpty(_ x: Int, after dx: Int) -> Bool {
            !hasEdge(fromX: x, y: top, dx: 0, dy: 1, length: bottom - top, after: (dx, 0))
        }
        while minX < maxX, columnIsEmpty(minX, after: minX > area.x ? 1 : 0) { minX += 1 }
        while maxX > minX, columnIsEmpty(maxX - 1, after: maxX < area.maxX ? -1 : 0) { maxX -= 1 }
        guard minX < maxX else { return nil }
        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// Whether there is an edge along a line, or between it and the empty one it comes after.
    private func hasEdge(fromX x: Int, y: Int, dx: Int, dy: Int, length: Int, after previous: (dx: Int, dy: Int)) -> Bool {
        let last = length - 1
        if previous != (0, 0) {
            // Something that fills the whole line has no edge along it.
            for place in [0, last / 2, last] where isStep(x: x + dx * place, y: y + dy * place, dx: previous.dx, dy: previous.dy) { return true }
        }
        return steps(fromX: x, y: y, dx: dx, dy: dy, atMost: last) < last
    }

    private func steps(fromX startX: Int, y startY: Int, dx: Int, dy: Int, atMost count: Int) -> Int {
        guard count > 0 else { return 0 }
        var word = word(startX, startY)
        var previous = Self.color(word)
        // What the line has been like until here, which follows a slope and forgets where that began.
        var ground = previous.inQuarters
        var isSettled = true
        var offset = (startY * width + startX) * 4
        let stride = (dy * width + dx) * 4
        for step in 0 ..< count {
            offset += stride
            let next = pixels.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            // Most of a screen is one plain colour.
            if next == word, isSettled { continue }
            let color = Self.color(next), quarters = color.inQuarters
            let jump = color.distance(to: previous), away = quarters.distance(to: ground)
            if jump <= limits.slope {
                guard away <= limits.drift else { return step }
                ground = ground.averaged(with: quarters)
                isSettled = away == 0
            } else if away > limits.clearFromGround || jump > limits.clear {
                return step
            } else if away > limits.faintFromGround {
                guard let noise = faintEdge(x: startX + dx * (step + 1), y: startY + dy * (step + 1), dx: dx, dy: dy, ground: ground)
                else { return step }
                ground = noise
                isSettled = false
            } else {
                isSettled = false
            }
            (word, previous) = (next, color)
        }
        return count
    }

    /// Nil when a small jump is an edge. Otherwise it is noise, and this is what the line is like there without it.
    @inline(never)
    private func faintEdge(x: Int, y: Int, dx: Int, dy: Int, ground: Color) -> Color? {
        func isNear(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }
        let faintQuarters = limits.faint * 16
        let here = middle(x, y, across: dy, dx)
        if here.inQuarters.distance(to: ground) > faintQuarters {
            if here.distance(to: middle(x - dx, y - dy, across: dy, dx)) > limits.faint { return nil }
            // Smoothed over two pixels, an edge is half as high in each of them.
            if isNear(x - dx * 2, y - dy * 2), here.distance(to: middle(x - dx * 2, y - dy * 2, across: dy, dx)) > limits.faint { return nil }
        }
        // A line of one pixel that is followed along its length has nothing at its sides, but it goes on.
        let own = color(x, y)
        if own.inQuarters.distance(to: ground) > faintQuarters, (1 ... (limits.looksWider ? 3 : 2)).allSatisfy({ step in
            guard isNear(x + dx * step, y + dy * step) else { return false }
            let next = color(x + dx * step, y + dy * step)
            return next.distance(to: own) <= limits.slope && next.inQuarters.distance(to: ground) > faintQuarters
        }) { return nil }
        return here.inQuarters
    }

    // MARK: - Pixels

    @inline(__always) private func word(_ x: Int, _ y: Int) -> UInt32 {
        pixels.loadUnaligned(fromByteOffset: (y * width + x) * 4, as: UInt32.self)
    }

    @inline(__always) private static func color(_ word: UInt32) -> Color {
        Color(r: Int(word & 0xFF), g: Int((word >> 8) & 0xFF), b: Int((word >> 16) & 0xFF))
    }

    @inline(__always) private func color(_ x: Int, _ y: Int) -> Color { Self.color(word(x, y)) }

    /// The median of a pixel and the ones at its sides. Unlike an average, it leaves out noise without moving an edge.
    private func middle(_ x: Int, _ y: Int, across dx: Int, _ dy: Int) -> Color {
        func near(_ step: Int) -> Color { color(min(max(x + dx * step, 0), width - 1), min(max(y + dy * step, 0), height - 1)) }
        func median(_ a: Int, _ b: Int, _ c: Int) -> Int { max(min(a, b), min(max(a, b), c)) }
        let (a, b, c) = (near(-1), near(0), near(1))
        guard limits.looksWider else { return Color(r: median(a.r, b.r, c.r), g: median(a.g, b.g, c.g), b: median(a.b, b.b, c.b)) }
        let (d, e) = (near(-2), near(2))
        func median(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int) -> Int {
            median(e, max(min(a, b), min(c, d)), min(max(a, b), max(c, d)))
        }
        return Color(r: median(a.r, b.r, c.r, d.r, e.r), g: median(a.g, b.g, c.g, d.g, e.g), b: median(a.b, b.b, c.b, d.b, e.b))
    }
}
