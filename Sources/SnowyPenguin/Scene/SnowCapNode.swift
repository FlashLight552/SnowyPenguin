import AppKit
import SpriteKit
import SnowyPenguinCore

/// One snow cap renderer per surface: a single SKShapeNode rebuilt from the 1D heightmap.
final class SnowCapNode: SKNode {
    private let shape = SKShapeNode()

    override init() {
        super.init()
        isUserInteractionEnabled = false

        shape.fillColor = NSColor(calibratedRed: 0.97, green: 0.985, blue: 1.0, alpha: 0.98)
        shape.strokeColor = NSColor(calibratedRed: 0.72, green: 0.84, blue: 0.95, alpha: 0.9)
        shape.lineWidth = 1.2
        shape.lineJoin = .round
        shape.lineCap = .round
        shape.isAntialiased = true
        shape.isUserInteractionEnabled = false
        addChild(shape)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(heightmap: SnowCapHeightmap) {
        shape.path = heightmap.makePath(baseY: 0)
        shape.isHidden = heightmap.isEmpty
    }
}
