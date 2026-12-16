import AppKit
import SpriteKit
import SnowyPenguinCore

/// A snowball or snowman tier. No physics body is used anywhere.
final class SnowballNode: SKNode {
    private let body = SKShapeNode()
    private let speckles: [SKShapeNode] = (0..<3).map { _ in SKShapeNode() }
    private let smartCapHalo = SKShapeNode()
    private(set) var radius: CGFloat
    private var isSmartCapped = false

    init(radius: CGFloat) {
        self.radius = radius
        super.init()
        isUserInteractionEnabled = false
        body.lineWidth = 1.4
        body.fillColor = NSColor(calibratedRed: 0.975, green: 0.99, blue: 1.0, alpha: 1.0)
        body.strokeColor = NSColor(calibratedRed: 0.68, green: 0.81, blue: 0.93, alpha: 0.95)
        addChild(body)
        smartCapHalo.fillColor = .clear
        smartCapHalo.strokeColor = NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.22, alpha: 0.95)
        smartCapHalo.lineWidth = 2.2
        smartCapHalo.glowWidth = 5
        smartCapHalo.zPosition = -1
        smartCapHalo.isHidden = true
        addChild(smartCapHalo)
        for speckle in speckles {
            speckle.fillColor = NSColor(calibratedRed: 0.74, green: 0.85, blue: 0.95, alpha: 0.75)
            speckle.strokeColor = .clear
            speckle.isUserInteractionEnabled = false
            addChild(speckle)
        }
        setRadius(radius)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setRadius(_ newRadius: CGFloat) {
        radius = max(1, newRadius)
        let haloRadius = radius + 3
        let haloRect = CGRect(x: -haloRadius, y: -haloRadius, width: haloRadius * 2, height: haloRadius * 2)
        smartCapHalo.path = CGPath(ellipseIn: haloRect, transform: nil)
        let rect = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
        body.path = CGPath(ellipseIn: rect, transform: nil)
        body.lineWidth = max(1.1, radius * 0.08)

        let offsets: [CGPoint] = [
            CGPoint(x: -0.32, y: 0.20),
            CGPoint(x: 0.26, y: -0.10),
            CGPoint(x: 0.08, y: 0.38)
        ]
        for (index, speckle) in speckles.enumerated() {
            let speckleRadius = max(0.9, radius * 0.085)
            let offset = CGPoint(x: offsets[index].x * radius, y: offsets[index].y * radius)
            speckle.position = offset
            speckle.path = CGPath(
                ellipseIn: CGRect(x: -speckleRadius, y: -speckleRadius, width: speckleRadius * 2, height: speckleRadius * 2),
                transform: nil
            )
        }
    }

    /// Highlights and blinks the ball when a smart cap stopped its growth at the needed snowman size.
    func setSmartCapped(_ capped: Bool) {
        guard capped != isSmartCapped else { return }
        isSmartCapped = capped
        smartCapHalo.removeAllActions()
        if capped {
            smartCapHalo.isHidden = false
            smartCapHalo.alpha = 1
            let blink = SKAction.sequence([
                SKAction.fadeAlpha(to: 0.25, duration: 0.22),
                SKAction.fadeAlpha(to: 1.0, duration: 0.22)
            ])
            smartCapHalo.run(SKAction.repeatForever(blink), withKey: "smartCapBlink")
        } else {
            smartCapHalo.isHidden = true
            smartCapHalo.alpha = 1
        }
    }
}
