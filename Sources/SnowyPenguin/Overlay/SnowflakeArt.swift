import CoreGraphics
import Foundation
import SnowyPenguinCore

/// Procedural snowflake sprites for every `SnowflakePattern`.
/// All patterns are white-on-transparent alpha images (no external assets), drawn at the same
/// canvas size so the emitter can scale them uniformly.
enum SnowflakeArt {
    static let canvasSize = 48

    static func image(for pattern: SnowflakePattern) -> CGImage? {
        let size = canvasSize
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.clear(CGRect(x: 0, y: 0, width: size, height: size))
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let radius = CGFloat(size) * 0.5

        switch pattern {
        case .round:
            drawSoftBall(in: context, center: center, radius: radius)
        case .star:
            drawHalo(in: context, center: center, radius: radius * 0.95, alpha: 0.20)
            drawStar(in: context, center: center, radius: radius)
        case .crystal:
            drawHalo(in: context, center: center, radius: radius * 0.92, alpha: 0.14)
            drawCrystal(in: context, center: center, radius: radius)
        case .hex:
            drawHalo(in: context, center: center, radius: radius * 0.86, alpha: 0.15)
            drawHexPlate(in: context, center: center, radius: radius)
        case .sparkle:
            drawHalo(in: context, center: center, radius: radius * 0.95, alpha: 0.20)
            drawSparkle(in: context, center: center, radius: radius)
        }

        return context.makeImage()
    }

    // MARK: - Helpers

    private static func white(_ alpha: CGFloat) -> CGColor {
        CGColor(red: 1, green: 1, blue: 1, alpha: alpha)
    }

    private static func drawHalo(in context: CGContext, center: CGPoint, radius: CGFloat, alpha: CGFloat) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [white(alpha), white(alpha * 0.45), white(0)] as CFArray
        let locations: [CGFloat] = [0, 0.55, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else { return }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: []
        )
    }

    private static func drawSoftBall(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [white(0.97), white(0.60), white(0.18), white(0)] as CFArray
        let locations: [CGFloat] = [0, 0.32, 0.62, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else { return }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius * 0.92,
            options: []
        )
    }

    private static func stroke(_ path: CGPath, in context: CGContext, width: CGFloat, alpha: CGFloat) {
        context.addPath(path)
        context.setStrokeColor(white(alpha))
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    /// Draws one arm along +X, rotated by `angle`, with optional paired side branches.
    private static func armPath(
        center: CGPoint,
        angle: CGFloat,
        length: CGFloat,
        branches: [(fraction: CGFloat, length: CGFloat, spread: CGFloat)]
    ) -> CGPath {
        let path = CGMutablePath()
        let ca = cos(angle)
        let sa = sin(angle)
        func point(_ distance: CGFloat, _ lateral: CGFloat = 0) -> CGPoint {
            CGPoint(
                x: center.x + ca * distance - sa * lateral,
                y: center.y + sa * distance + ca * lateral
            )
        }

        path.move(to: center)
        path.addLine(to: point(length))

        for branch in branches {
            let baseDistance = length * branch.fraction
            let branchLength = length * branch.length
            for side in [-1.0, 1.0] as [CGFloat] {
                let lateral = side * branchLength * sin(branch.spread)
                let forward = branchLength * cos(branch.spread)
                path.move(to: point(baseDistance))
                path.addLine(to: point(baseDistance + forward, lateral))
            }
        }
        return path
    }

    private static func drawStar(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let arm = radius * 0.86
        var crisp = CGMutablePath()
        var glow = CGMutablePath()
        for index in 0..<6 {
            let angle = CGFloat(index) * .pi / 3 + .pi / 6
            let branches: [(fraction: CGFloat, length: CGFloat, spread: CGFloat)] = [(0.62, 0.22, 0.95)]
            let path = armPath(center: center, angle: angle, length: arm, branches: branches)
            crisp.addPath(path)
            glow.addPath(path)
        }
        stroke(glow, in: context, width: radius * 0.33, alpha: 0.20)
        stroke(crisp, in: context, width: radius * 0.125, alpha: 0.96)

        // Soft centre highlight.
        context.setFillColor(white(0.97))
        let core = CGRect(x: center.x - radius * 0.14, y: center.y - radius * 0.14, width: radius * 0.28, height: radius * 0.28)
        context.fillEllipse(in: core)
    }

    private static func drawCrystal(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let arm = radius * 0.90
        var crisp = CGMutablePath()
        var glow = CGMutablePath()
        let branches: [(fraction: CGFloat, length: CGFloat, spread: CGFloat)] = [
            (0.34, 0.22, 1.05),
            (0.58, 0.28, 1.05),
            (0.80, 0.18, 1.05)
        ]
        for index in 0..<6 {
            let angle = CGFloat(index) * .pi / 3
            let path = armPath(center: center, angle: angle, length: arm, branches: branches)
            crisp.addPath(path)
            glow.addPath(path)
        }
        stroke(glow, in: context, width: radius * 0.20, alpha: 0.16)
        stroke(crisp, in: context, width: radius * 0.060, alpha: 0.97)

        // Tiny diamond at the end of each arm and a small central hexagon.
        let core = CGMutablePath()
        let r = radius * 0.10
        for index in 0..<6 {
            let a = CGFloat(index) * .pi / 3
            core.move(to: CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r))
            core.addLine(to: CGPoint(x: center.x + cos(a + .pi / 3) * r, y: center.y + sin(a + .pi / 3) * r))
        }
        core.closeSubpath()
        context.addPath(core)
        context.setFillColor(white(0.95))
        context.fillPath()
    }

    private static func polygonPath(center: CGPoint, radius: CGFloat, sides: Int, rotation: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        for index in 0..<sides {
            let angle = rotation + CGFloat(index) * 2 * .pi / CGFloat(sides)
            let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    private static func drawHexPlate(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let outerR = radius * 0.80
        let innerR = radius * 0.40
        let outer = polygonPath(center: center, radius: outerR, sides: 6, rotation: .pi / 6)
        let inner = polygonPath(center: center, radius: innerR, sides: 6, rotation: .pi / 6)

        stroke(outer, in: context, width: radius * 0.24, alpha: 0.17)
        stroke(outer, in: context, width: radius * 0.075, alpha: 0.96)
        stroke(inner, in: context, width: radius * 0.050, alpha: 0.90)

        let spokes = CGMutablePath()
        for index in 0..<6 {
            let angle = .pi / 6 + CGFloat(index) * .pi / 3
            spokes.move(to: inner.point(atAngle: angle, center: center, radius: innerR))
            spokes.addLine(to: outer.point(atAngle: angle, center: center, radius: outerR))
        }
        stroke(spokes, in: context, width: radius * 0.045, alpha: 0.85)

        context.setFillColor(white(0.97))
        let r = radius * 0.095
        context.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }

    private static func drawSparkle(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let path = CGMutablePath()
        let points: [(CGFloat, CGFloat)] = [
            (0, -1.0), (0.16, -0.18), (0.72, 0), (0.16, 0.18),
            (0, 1.0), (-0.16, 0.18), (-0.72, 0), (-0.16, -0.18)
        ]
        for (index, p) in points.enumerated() {
            let pt = CGPoint(x: center.x + p.0 * radius * 0.92, y: center.y + p.1 * radius * 0.92)
            if index == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        context.addPath(path)
        context.setFillColor(white(0.56))
        context.fillPath()
        stroke(path, in: context, width: radius * 0.055, alpha: 0.95)

        let inner = CGMutablePath()
        let s = radius * 0.42
        inner.move(to: CGPoint(x: center.x, y: center.y - s))
        inner.addLine(to: CGPoint(x: center.x + s, y: center.y))
        inner.addLine(to: CGPoint(x: center.x, y: center.y + s))
        inner.addLine(to: CGPoint(x: center.x - s, y: center.y))
        inner.closeSubpath()
        context.addPath(inner)
        context.setFillColor(white(0.95))
        context.fillPath()
    }
}

private extension CGPath {
    /// Cached geometry helper: returns the point on a regular polygon at `angle`.
    func point(atAngle angle: CGFloat, center: CGPoint, radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }
}
