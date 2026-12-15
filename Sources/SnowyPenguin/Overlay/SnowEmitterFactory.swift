import CoreGraphics
import Foundation
import QuartzCore
import SnowyPenguinCore

/// Creates and controls the Core Animation snowfall layer.
///
/// There are three depth layers (far / mid / near) and a separate emitter cell for every
/// `SnowflakePattern` in each depth. Unselected patterns simply get `birthRate = 0`; the birth
/// rate of a depth layer is shared between the selected patterns, so density stays stable whether
/// one pattern, a subset, or all patterns are enabled. The snow-size multiplier scales every cell.
/// Pausing sets both `birthRate` and `speed` to zero; resuming restores the configured rates.
final class SnowEmitterController {
    let layer = CAEmitterLayer()

    private struct CellEntry {
        let cell: CAEmitterCell
        let depthBirthRate: Float
        let baseScale: CGFloat
        let baseScaleRange: CGFloat
        let isFar: Bool
        let pattern: SnowflakePattern
    }

    private struct DepthSpec {
        let birthRate: Float
        let lifetime: Float
        let velocity: CGFloat
        let velocityRange: CGFloat
        let scale: CGFloat
        let scaleRange: CGFloat
        let spin: CGFloat
        let yAcceleration: CGFloat
        let isFar: Bool
    }

    private var cells: [CellEntry] = []
    private var builtCells: [CAEmitterCell] = []
    private var settings = SnowSettings()
    private var profile: EnergyProfile = .normal
    private var paused = false
    private var layerSize: CGSize = .zero

    init(size: CGSize, settings: SnowSettings, profile: EnergyProfile) {
        self.layerSize = size
        self.settings = settings.clamped()
        self.profile = profile

        layer.name = "SnowEmitterLayer"
        layer.emitterShape = .line
        layer.emitterMode = .surface
        layer.renderMode = .unordered
        layer.birthRate = 1
        layer.speed = 1
        layer.seed = 37

        var images: [SnowflakePattern: CGImage] = [:]
        for pattern in SnowflakePattern.allCases {
            if let image = SnowflakeArt.image(for: pattern) {
                images[pattern] = image
            }
        }

        let depths: [DepthSpec] = [
            DepthSpec(birthRate: 8.5, lifetime: 15, velocity: 52, velocityRange: 24, scale: 0.19, scaleRange: 0.055, spin: 0.5, yAcceleration: -2, isFar: true),
            DepthSpec(birthRate: 6.2, lifetime: 11.5, velocity: 84, velocityRange: 30, scale: 0.30, scaleRange: 0.07, spin: 0.8, yAcceleration: -3, isFar: false),
            DepthSpec(birthRate: 3.8, lifetime: 8.8, velocity: 126, velocityRange: 42, scale: 0.44, scaleRange: 0.09, spin: 1.3, yAcceleration: -4, isFar: false)
        ]

        for depth in depths {
            for pattern in SnowflakePattern.allCases {
                addCell(image: images[pattern], pattern: pattern, depth: depth)
            }
        }
        layer.emitterCells = builtCells

        updateSize(size)
        applyRates()
    }

    func updateSize(_ size: CGSize) {
        let safeWidth = max(1, size.width)
        let safeHeight = max(1, size.height)
        layerSize = CGSize(width: safeWidth, height: safeHeight)
        layer.frame = CGRect(origin: .zero, size: layerSize)
        layer.emitterPosition = CGPoint(x: safeWidth / 2, y: safeHeight + 12)
        layer.emitterSize = CGSize(width: safeWidth * 1.3, height: 2)
    }

    func apply(settings: SnowSettings, profile: EnergyProfile) {
        self.settings = settings.clamped()
        self.profile = profile
        applyRates()
    }

    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        applyRates()
    }

    private func addCell(image: CGImage?, pattern: SnowflakePattern, depth: DepthSpec) {
        let cell = CAEmitterCell()
        cell.contents = image
        cell.birthRate = depth.birthRate
        cell.lifetime = depth.lifetime
        cell.lifetimeRange = depth.lifetime * 0.25
        cell.velocity = depth.velocity
        cell.velocityRange = depth.velocityRange
        cell.emissionLongitude = -.pi / 2
        cell.emissionRange = .pi / 5
        cell.xAcceleration = 0
        cell.yAcceleration = depth.yAcceleration
        cell.scale = depth.scale
        cell.scaleRange = depth.scaleRange
        cell.scaleSpeed = 0
        cell.alphaSpeed = -0.035
        cell.alphaRange = 0.25
        cell.spin = depth.spin
        cell.spinRange = depth.spin * 2.4
        cell.contentsScale = 1

        builtCells.append(cell)
        cells.append(CellEntry(
            cell: cell,
            depthBirthRate: depth.birthRate,
            baseScale: depth.scale,
            baseScaleRange: depth.scaleRange,
            isFar: depth.isFar,
            pattern: pattern
        ))
    }

    private func applyRates() {
        layer.speed = paused ? 0 : 1
        layer.birthRate = paused ? 0 : 1

        let selected = settings.snowflakePatterns.isEmpty ? SnowflakePattern.all : settings.snowflakePatterns
        let share = Float(1.0 / Double(max(1, selected.count)))
        let profileScale = Float(profile.snowBirthRateScale * settings.snowIntensity)
        let sizeScale = CGFloat(settings.snowSize)

        for entry in cells {
            entry.cell.scale = entry.baseScale * sizeScale
            entry.cell.scaleRange = entry.baseScaleRange * sizeScale

            if paused {
                entry.cell.birthRate = 0
            } else if !selected.contains(entry.pattern) {
                entry.cell.birthRate = 0
            } else if entry.isFar && !profile.includesFarSnowLayer {
                entry.cell.birthRate = 0
            } else {
                entry.cell.birthRate = entry.depthBirthRate * share * profileScale
            }
        }
    }
}
