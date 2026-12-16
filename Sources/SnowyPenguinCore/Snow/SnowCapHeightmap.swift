import CoreGraphics
import Foundation

/// A lightweight 1D height field describing a snow cap on a horizontal surface.
/// `heights[i]` is the snow height in points at the cell centred at `(i + 0.5) * cellWidth`.
///
/// Snow settles with a smooth edge falloff: cells near the left/right ends of a window or Dock
/// grow more slowly, so newly fallen snow forms gentle rounded shoulders instead of abrupt
/// vertical cliffs at the surface edges. `makePath(baseY:)` additionally renders the profile
/// as a smooth quadratic curve with tapered ends.
public struct SnowCapHeightmap: Equatable {
    public private(set) var width: CGFloat
    public let cellWidth: CGFloat
    public private(set) var heights: [Float]
    public var maxHeight: Float

    public init(width: CGFloat, cellWidth: CGFloat = 8, maxHeight: Float = 48) {
        self.width = max(1, width)
        self.cellWidth = max(2, cellWidth)
        self.maxHeight = maxHeight
        let count = max(1, Int(ceil(self.width / self.cellWidth)))
        self.heights = [Float](repeating: 0, count: count)
    }

    public init(width: CGFloat, heights: [Float], cellWidth: CGFloat = 8, maxHeight: Float = 48) {
        self.width = max(1, width)
        self.cellWidth = max(2, cellWidth)
        self.maxHeight = maxHeight
        self.heights = heights.isEmpty ? [0] : heights
    }

    public var sampleCount: Int { heights.count }

    /// Width of the soft shoulder zone at each end of the surface.
    public var edgeFeather: CGFloat {
        min(34, width * 0.28)
    }

    /// 0 at the exact left/right edge, smoothly rising to 1 inside the surface.
    public func edgeWeight(atX x: CGFloat) -> Float {
        Self.smoothEdgeWeight(x: x, width: width, feather: edgeFeather)
    }

    private static func smoothEdgeWeight(x: CGFloat, width: CGFloat, feather: CGFloat) -> Float {
        guard feather > 0.001 else { return 1 }
        let left = smoothstep(Float(x / feather))
        let right = smoothstep(Float((width - x) / feather))
        return min(left, right)
    }

    private static func smoothstep(_ value: Float) -> Float {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Integral of the height field, in square points (height × horizontal width).
    public var snowArea: Float {
        heights.reduce(0, +) * Float(cellWidth)
    }

    public var peakHeight: Float {
        heights.max() ?? 0
    }

    public var isEmpty: Bool {
        heights.allSatisfy { $0 < 0.01 }
    }

    public func height(atX x: CGFloat) -> Float {
        guard x >= 0, x <= width, !heights.isEmpty else { return 0 }
        let position = x / cellWidth - 0.5
        if position <= 0 { return heights[0] }
        let lastIndex = heights.count - 1
        if position >= CGFloat(lastIndex) { return heights[lastIndex] }
        let lower = Int(floor(position))
        let upper = min(lastIndex, lower + 1)
        let t = Float(position - CGFloat(lower))
        return heights[lower] * (1 - t) + heights[upper] * t
    }

    /// Accumulates snow. Cells in the soft-shoulder zones grow more slowly via `edgeWeight(atX:)`,
    /// producing a smooth, rounded profile at both ends instead of sharp cut-offs.
    /// When `segments` is supplied (local x ranges of an uncovered top edge), only cells whose
    /// centres lie in those segments receive new snow; covered or hidden parts stay untouched.
    public mutating func accumulate(
        deltaTime: TimeInterval,
        rate: Float,
        ceiling: Float? = nil,
        segments: [ClosedRange<CGFloat>]? = nil
    ) {
        guard deltaTime > 0, rate != 0, !heights.isEmpty else { return }
        let limit = max(0, min(ceiling ?? maxHeight, maxHeight))
        let baseDelta = Float(deltaTime) * rate
        for index in heights.indices {
            let centerX = min(width, (CGFloat(index) + 0.5) * cellWidth)
            if let segments, !segments.contains(where: { $0.contains(centerX) }) { continue }
            let weight = edgeWeight(atX: centerX)
            let delta = baseDelta * weight
            heights[index] = min(limit, max(0, heights[index] + delta))
        }
    }

    /// Truncates snow outside the given local x segments (e.g. when a background window is covered
    /// by another window). Returns the removed snow area in square points.
    @discardableResult
    public mutating func truncate(outside segments: [ClosedRange<CGFloat>]) -> Float {
        guard !heights.isEmpty else { return 0 }
        var removed: Float = 0
        for index in heights.indices {
            let value = heights[index]
            guard value > 0 else { continue }
            let centerX = (CGFloat(index) + 0.5) * cellWidth
            if !segments.contains(where: { $0.contains(centerX) }) {
                removed += value * Float(cellWidth)
                heights[index] = 0
            }
        }
        return removed
    }

    /// Reduces every height by a fixed fraction (0...1). Used for smooth snow shedding while a
    /// window is dragged. Returns the removed snow area in square points.
    @discardableResult
    public mutating func shed(fraction: Float) -> Float {
        let clamped = min(max(fraction, 0), 1)
        guard clamped > 0, !heights.isEmpty else { return 0 }
        var removed: Float = 0
        for index in heights.indices {
            let value = heights[index]
            guard value > 0 else { continue }
            let delta = value * clamped
            heights[index] = value - delta
            if heights[index] < 0.0001 { heights[index] = 0 }
            removed += delta * Float(cellWidth)
        }
        return removed
    }

    /// Sheds snow proportionally to how far and how fast the hosting window has moved during the
    /// latest geometry update. Returns the removed snow area in square points.
    @discardableResult
    public mutating func shed(windowDistance: CGFloat, speed: CGFloat) -> Float {
        let distance = max(0, windowDistance)
        let clampedSpeed = max(0, speed)
        guard distance > 0.01 || clampedSpeed > 0.01 else { return 0 }
        let speedFactor = Float(min(1, clampedSpeed / 1500))
        let fraction = min(0.25, Float(distance) * (0.0012 + 0.0009 * speedFactor))
        return shed(fraction: fraction)
    }

    /// Deep-snow footprint: compresses the centre around `x` and pushes displaced snow into soft
    /// ridges to both sides, mimicking a penguin plunging into a drift.
    public mutating func compress(atX x: CGFloat, radius: CGFloat, compression: Float, ridge: Float) {
        guard radius > 0, !heights.isEmpty, compression > 0 else { return }
        let sigma = max(radius, cellWidth)
        var updated = heights
        for index in heights.indices {
            let centerX = (CGFloat(index) + 0.5) * cellWidth
            let dx = (centerX - x) / sigma
            let dip = expf(-0.5 * Float(dx * dx))
            let ridgeOffset = (abs(dx) - 1.2) / 0.5
            let side = expf(-0.5 * Float(ridgeOffset * ridgeOffset))
            let weight = edgeWeight(atX: centerX)
            var height = heights[index] - compression * dip * weight + ridge * side * weight
            height = min(maxHeight, max(0, height))
            updated[index] = height
        }
        heights = updated
    }

    public mutating func melt(deltaTime: TimeInterval, rate: Float, floor: Float = 0) {
        guard deltaTime > 0, rate > 0 else { return }
        let delta = Float(deltaTime) * rate
        let lower = max(0, floor)
        for index in heights.indices {
            heights[index] = max(lower, heights[index] - delta)
        }
    }

    public mutating func clearAll() {
        for index in heights.indices {
            heights[index] = 0
        }
    }

    public mutating func addBump(atX x: CGFloat, radius: CGFloat, amount: Float) {
        guard radius > 0, amount > 0 else { return }
        let sigma = max(radius * 0.55, cellWidth * 0.5)
        for index in heights.indices {
            let centerX = (CGFloat(index) + 0.5) * cellWidth
            let distance = Float((centerX - x) / sigma)
            let bump = amount * expf(-0.5 * distance * distance) * edgeWeight(atX: centerX)
            heights[index] = min(maxHeight, max(0, heights[index] + bump))
        }
    }

    /// Removes snow around `x`. Returns the removed snow area (height × width) in square points.
    /// If `maxArea` is given, the removal is scaled down so exactly at most that area is removed.
    @discardableResult
    public mutating func removeSnow(atX x: CGFloat, radius: CGFloat, maxArea: Float? = nil) -> Float {
        guard radius > 0, !heights.isEmpty else { return 0 }
        if x + radius < 0 || x - radius > width { return 0 }

        let sigma = max(radius * 0.55, cellWidth * 0.5)
        var weights = [Float](repeating: 0, count: heights.count)
        var capacity: Float = 0

        for index in heights.indices where heights[index] > 0 {
            let centerX = (CGFloat(index) + 0.5) * cellWidth
            let distance = Float((centerX - x) / sigma)
            let weight = expf(-0.5 * distance * distance)
            guard weight > 0.01 else { continue }
            // Normalise so the sum of weights over the footprint is roughly 1,
            // making the removed area proportional to `radius * height`.
            weights[index] = weight
            capacity += heights[index] * weight * Float(cellWidth) * Float(cellWidth / sigma * 0.8)
        }
        guard capacity > 0 else { return 0 }

        let allowed = maxArea.map { max(0, $0) } ?? capacity
        let scale = capacity > allowed ? allowed / capacity : 1
        let factor = Float(cellWidth / sigma * 0.8) * scale
        var removed: Float = 0

        for index in heights.indices where weights[index] > 0 {
            let amount = min(heights[index], heights[index] * weights[index] * factor)
            guard amount > 0 else { continue }
            heights[index] -= amount
            removed += amount * Float(cellWidth)
            if heights[index] < 0.0001 { heights[index] = 0 }
        }
        return removed
    }

    public mutating func resample(toWidth newWidth: CGFloat) {
        let clampedWidth = max(1, newWidth)
        let newCount = max(1, Int(ceil(clampedWidth / cellWidth)))
        guard newCount != heights.count || clampedWidth != width else { return }

        let oldWidth = width
        let newFeather = min(34, clampedWidth * 0.28)
        var newHeights = [Float](repeating: 0, count: newCount)
        for index in newHeights.indices {
            let newX = min(clampedWidth, (CGFloat(index) + 0.5) * cellWidth)
            let oldX = oldWidth * (newX / clampedWidth)
            // Resampling a widened window must not create high snow right at the new ends.
            newHeights[index] = oldHeight(atX: oldX) * Self.smoothEdgeWeight(x: newX, width: clampedWidth, feather: newFeather)
        }
        width = clampedWidth
        heights = newHeights
    }

    private func oldHeight(atX x: CGFloat) -> Float {
        guard x >= 0, x <= width, !heights.isEmpty else { return 0 }
        let position = x / cellWidth - 0.5
        if position <= 0 { return heights[0] }
        let lastIndex = heights.count - 1
        if position >= CGFloat(lastIndex) { return heights[lastIndex] }
        let lower = Int(floor(position))
        let upper = min(lastIndex, lower + 1)
        let t = Float(position - CGFloat(lower))
        return heights[lower] * (1 - t) + heights[upper] * t
    }

    /// Builds the filled cap silhouette with the hard surface along `y = baseY`.
    ///
    /// The top profile is a smooth quadratic curve through the sampled heights. Instead of ending
    /// in a vertical cut at the window ends, the snow behaves like sand at a table edge: a thin,
    /// rounded lobe slips a few points over each top corner and droops softly downward (`outset`
    /// and `drop` adapt to the snow amount near that edge). `edgeWeight` already thins the height
    /// field toward the ends, so these corner lobes stay small and blend into the snow cap.
    /// Pass `includeDrape: false` for the Dock so the cap stays strictly above the Dock's top
    /// edge and never paints over the Dock bar itself.
    public func makePath(baseY: CGFloat = 0, includeDrape: Bool = true) -> CGPath {
        let path = CGMutablePath()
        let widthPoints = width
        guard widthPoints > 0, !heights.isEmpty else { return path }

        let hasSnow = includeDrape && peakHeight > 0.05
        let firstHeight = heights.first ?? 0
        let lastHeight = heights.last ?? 0
        let innerEdge: Float = heights.count > 1 ? min(heights[1], heights[heights.count - 2]) * 0.72 : 0
        let nearEdge = CGFloat(max(firstHeight, max(lastHeight, innerEdge)))

        // Sand-like drape at the top corners: a small rounded overflow instead of a hard cut.
        let outset: CGFloat = hasSnow ? min(12, 3.5 + nearEdge * 0.38) : 0
        let drop: CGFloat = hasSnow ? min(12, 2.0 + nearEdge * 0.48) : 0

        let leftJoin = CGPoint(x: 0, y: baseY + CGFloat(firstHeight))
        let rightJoin = CGPoint(x: widthPoints, y: baseY + CGFloat(lastHeight))

        var top: [CGPoint] = []

        if outset > 0 {
            let steps = 6
            for step in 0..<steps {
                let t = CGFloat(step) / CGFloat(steps)
                let eased = CGFloat(Self.smoothstep(Float(t)))
                top.append(CGPoint(
                    x: -outset * (1 - t),
                    y: (baseY - drop) + (drop + CGFloat(firstHeight)) * eased
                ))
            }
        }

        top.append(leftJoin)

        let lastIndex = heights.count - 1
        for index in heights.indices {
            let centerX = (CGFloat(index) + 0.5) * cellWidth
            guard centerX > 0.01, centerX < widthPoints - 0.01 else { continue }
            var height = heights[index]
            if index == lastIndex {
                let cellStart = CGFloat(index) * cellWidth
                let fraction = max(0, min(1, (widthPoints - cellStart) / cellWidth))
                height *= Float(fraction) * edgeWeight(atX: centerX)
            }
            top.append(CGPoint(x: centerX, y: baseY + CGFloat(height)))
        }

        top.append(rightJoin)

        if outset > 0 {
            let steps = 6
            for step in stride(from: steps - 1, through: 0, by: -1) {
                let t = CGFloat(step) / CGFloat(steps)
                let eased = CGFloat(Self.smoothstep(Float(t)))
                top.append(CGPoint(
                    x: widthPoints + outset * (1 - t),
                    y: (baseY - drop) + (drop + CGFloat(lastHeight)) * eased
                ))
            }
        }

        guard let start = top.first, let end = top.last else { return path }
        path.move(to: start)

        if top.count >= 3 {
            for index in 1..<(top.count - 1) {
                let control = top[index]
                let next = top[index + 1]
                let mid = CGPoint(x: (control.x + next.x) / 2, y: (control.y + next.y) / 2)
                path.addQuadCurve(to: mid, control: control)
            }
            path.addQuadCurve(to: end, control: top[top.count - 2])
        } else {
            for point in top.dropFirst() {
                path.addLine(to: point)
            }
        }

        // Underside of the right corner lobe back to the hard surface.
        if outset > 0 {
            path.addQuadCurve(
                to: CGPoint(x: widthPoints, y: baseY),
                control: CGPoint(x: widthPoints + outset * 0.55, y: baseY - drop * 0.16)
            )
        } else {
            path.addLine(to: CGPoint(x: widthPoints, y: baseY))
        }

        path.addLine(to: CGPoint(x: 0, y: baseY))

        // Underside of the left corner lobe.
        if outset > 0 {
            path.addQuadCurve(
                to: start,
                control: CGPoint(x: -outset * 0.55, y: baseY - drop * 0.16)
            )
        }
        path.closeSubpath()
        return path
    }
}
