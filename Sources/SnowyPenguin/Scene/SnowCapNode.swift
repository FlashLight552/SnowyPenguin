import AppKit
import SpriteKit
import SnowyPenguinCore

/// One snow cap renderer per surface: a single SKShapeNode rebuilt from the 1D heightmap.
final class SnowCapNode: SKNode {
    private let shape = SKShapeNode()
    /// Dock caps disable the downward sand-drape so snow rests above the Dock top edge.
    var drape = true

    override init() {
        super.init()
        isUserInteractionEnabled = false

        shape.fillColor = NSColor(calibratedRed: 0.97, green: 0.985, blue: 1.0, alpha: 0.97)
        shape.strokeColor = NSColor(calibratedRed: 0.78, green: 0.88, blue: 0.98, alpha: 0.75)
        shape.lineWidth = 1.1
        shape.glowWidth = 2.6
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
        shape.path = heightmap.makePath(baseY: 0, includeDrape: drape)
        shape.isHidden = heightmap.isEmpty
    }
}
