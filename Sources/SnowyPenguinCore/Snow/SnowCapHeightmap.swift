import CoreGraphics
import Foundation

/// A lightweight 1D height field describing a snow cap on a horizontal surface.
/// `heights[i]` is the snow height in points at the cell centred at `(i + 0.5) * cellWidth`.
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

    public mutating func accumulate(deltaTime: TimeInterval, rate: Float, ceiling: Float? = nil) {
        guard deltaTime > 0, rate != 0, !heights.isEmpty else { return }
        let limit = max(0, min(ceiling ?? maxHeight, maxHeight))
        let delta = Float(deltaTime) * rate
        for index in heights.indices {
            heights[index] = min(limit, max(0, heights[index] + delta))
        }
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
            let bump = amount * expf(-0.5 * distance * distance)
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
        var newHeights = [Float](repeating: 0, count: newCount)
        for index in newHeights.indices {
            let newX = min(clampedWidth, (CGFloat(index) + 0.5) * cellWidth)
            let oldX = oldWidth * (newX / clampedWidth)
            newHeights[index] = oldHeight(atX: oldX)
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
    public func makePath(baseY: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let widthPoints = width
        guard widthPoints > 0 else { return path }

        let points: [CGPoint] = heights.enumerated().map { index, height in
            let centerX = min(widthPoints, (CGFloat(index) + 0.5) * cellWidth)
            return CGPoint(x: centerX, y: baseY + CGFloat(height))
        }

        path.move(to: CGPoint(x: 0, y: baseY))
        path.addLine(to: CGPoint(x: 0, y: baseY + CGFloat(heights.first ?? 0)))
        for point in points {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: widthPoints, y: baseY + CGFloat(heights.last ?? 0)))
        path.addLine(to: CGPoint(x: widthPoints, y: baseY))
        path.closeSubpath()
        return path
    }
}
