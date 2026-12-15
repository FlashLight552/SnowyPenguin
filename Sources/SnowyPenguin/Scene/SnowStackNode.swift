import AppKit
import SpriteKit
import SnowyPenguinCore

/// Renders an unfinished stack of placed snowballs. The node origin is the base on the surface.
final class SnowStackNode: SKNode {
    private var tierNodes: [SnowballNode] = []
    private let highlightNode = SKShapeNode()

    init(radii: [CGFloat]) {
        super.init()
        isUserInteractionEnabled = false

        highlightNode.fillColor = .clear
        highlightNode.strokeColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.25, alpha: 0.95)
        highlightNode.lineWidth = 2.4
        highlightNode.glowWidth = 4
        highlightNode.isHidden = true
        highlightNode.zPosition = -1
        addChild(highlightNode)

        update(radii: radii)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(radii: [CGFloat]) {
        for node in tierNodes {
            node.removeFromParent()
        }
        tierNodes.removeAll()

        let centers = SnowmanBuilder.relativeTierCenters(radii: radii)
        for (index, radius) in radii.enumerated() {
            let ball = SnowballNode(radius: radius)
            ball.position = centers[index]
            ball.zPosition = CGFloat(index)
            addChild(ball)
            tierNodes.append(ball)
        }
    }

    func showSnapHighlight(center: CGPoint, ballRadius: CGFloat) {
        let radius = max(6, ballRadius + 4)
        highlightNode.path = CGPath(
            ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2),
            transform: nil
        )
        highlightNode.position = center
        highlightNode.isHidden = false
    }

    func hideSnapHighlight() {
        highlightNode.isHidden = true
    }
}
