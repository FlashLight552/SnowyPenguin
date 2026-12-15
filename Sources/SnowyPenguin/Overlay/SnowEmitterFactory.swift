import CoreGraphics
import Foundation
import QuartzCore
import SnowyPenguinCore

/// Creates and controls the Core Animation snowfall layer: a CAEmitterLayer with three soft flake cells.
/// Pausing sets both `birthRate` and `speed` to zero; resuming restores the configured rates.
final class SnowEmitterController {
    let layer = CAEmitterLayer()

    private struct CellEntry {
        let cell: CAEmitterCell
        let baseBirthRate: Float
        let isFar: Bool
    }

    private var cells: [CellEntry] = []
    private var builtCells: [CAEmitterCell] = []
    private var intensity: Double = SnowSettings.defaultSnowIntensity
    private var profile: EnergyProfile = .normal
    private var paused = false
    private var layerSize: CGSize = .zero

    init(size: CGSize, intensity: Double, profile: EnergyProfile) {
        self.layerSize = size
        self.intensity = intensity
        self.profile = profile

        layer.name = "SnowEmitterLayer"
        layer.emitterShape = .line
        layer.emitterMode = .surface
        layer.renderMode = .unordered
        layer.birthRate = 1
        layer.speed = 1
        layer.seed = 37

        let farImage = Self.makeFlakeImage(diameter: 32, softness: 0.25)
        let midImage = Self.makeFlakeImage(diameter: 32, softness: 0.45)
        let nearImage = Self.makeFlakeImage(diameter: 32, softness: 0.7)

        addCell(image: farImage, birthRate: 8.5, lifetime: 15, velocity: 52, velocityRange: 24, scale: 0.28, scaleRange: 0.12, spin: 0.5, yAcceleration: -2, isFar: true)
        addCell(image: midImage, birthRate: 6.2, lifetime: 11.5, velocity: 84, velocityRange: 30, scale: 0.43, scaleRange: 0.14, spin: 0.8, yAcceleration: -3, isFar: false)
        addCell(image: nearImage, birthRate: 3.8, lifetime: 8.8, velocity: 126, velocityRange: 42, scale: 0.64, scaleRange: 0.18, spin: 1.3, yAcceleration: -4, isFar: false)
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

    func apply(intensity: Double, profile: EnergyProfile) {
        self.intensity = min(max(intensity, 0), 1)
        self.profile = profile
        applyRates()
    }

    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        applyRates()
    }

    private func addCell(
        image: CGImage?,
        birthRate: Float,
        lifetime: Float,
        velocity: CGFloat,
        velocityRange: CGFloat,
        scale: CGFloat,
        scaleRange: CGFloat,
        spin: CGFloat,
        yAcceleration: CGFloat,
        isFar: Bool
    ) {
        let cell = CAEmitterCell()
        cell.contents = image
        cell.birthRate = birthRate
        cell.lifetime = lifetime
        cell.lifetimeRange = lifetime * 0.25
        cell.velocity = velocity
        cell.velocityRange = velocityRange
        cell.emissionLongitude = -.pi / 2
        cell.emissionRange = .pi / 5
        cell.xAcceleration = 0
        cell.yAcceleration = yAcceleration
        cell.scale = scale
        cell.scaleRange = scaleRange
        cell.scaleSpeed = 0
        cell.alphaSpeed = -0.035
        cell.alphaRange = 0.25
        cell.spin = spin
        cell.spinRange = spin * 2.4
        cell.contentsScale = 1

        builtCells.append(cell)
        cells.append(CellEntry(cell: cell, baseBirthRate: birthRate, isFar: isFar))
    }

    private func applyRates() {
        layer.speed = paused ? 0 : 1
        layer.birthRate = paused ? 0 : 1

        let profileScale = Float(profile.snowBirthRateScale * intensity)
        for entry in cells {
            if paused {
                entry.cell.birthRate = 0
            } else if entry.isFar && !profile.includesFarSnowLayer {
                entry.cell.birthRate = 0
            } else {
                entry.cell.birthRate = entry.baseBirthRate * profileScale
            }
        }
    }

    static func makeFlakeImage(diameter: Int, softness: CGFloat) -> CGImage? {
        let size = max(4, diameter)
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
        let radius = CGFloat(size) / 2
        let coreAlpha = min(1, 0.45 + softness * 0.6)
        let colors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: coreAlpha),
            CGColor(red: 1, green: 1, blue: 1, alpha: coreAlpha * 0.45),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0)
        ] as CFArray
        let locations: [CGFloat] = [0, softness, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: []
        )
        return context.makeImage()
    }
}
