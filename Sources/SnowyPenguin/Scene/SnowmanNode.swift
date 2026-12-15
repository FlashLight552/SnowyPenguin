import AppKit
import SpriteKit
import SnowyPenguinCore

private func snowEllipse(width: CGFloat, height: CGFloat, fill: NSColor, stroke: NSColor?, lineWidth: CGFloat = 1) -> SKShapeNode {
    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    let node = SKShapeNode(path: CGPath(ellipseIn: rect, transform: nil))
    node.fillColor = fill
    node.strokeColor = stroke ?? .clear
    node.lineWidth = lineWidth
    node.isAntialiased = true
    return node
}

private func snowRect(width: CGFloat, height: CGFloat, corner: CGFloat = 0, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1) -> SKShapeNode {
    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    let node = SKShapeNode(path: path)
    node.fillColor = fill
    node.strokeColor = stroke ?? .clear
    node.lineWidth = lineWidth
    node.isAntialiased = true
    return node
}

private func snowStroke(_ path: CGPath, color: NSColor, lineWidth: CGFloat) -> SKShapeNode {
    let node = SKShapeNode(path: path)
    node.fillColor = .clear
    node.strokeColor = color
    node.lineWidth = lineWidth
    node.lineCap = .round
    node.lineJoin = .round
    node.isAntialiased = true
    return node
}

/// Fully assembled snowman: three snow tiers plus carrot nose, coal eyes/buttons, twig arms,
/// a scarf and a random hat. Origin is at the base on the snowy surface.
final class SnowmanNode: SKNode {
    let appearance: SnowmanAppearance
    private let root = SKNode()
    private(set) var radii: [CGFloat]

    init(radii: [CGFloat], appearance: SnowmanAppearance) {
        self.radii = radii
        self.appearance = appearance
        super.init()
        isUserInteractionEnabled = false
        addChild(root)
        rebuild()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setRadii(_ newRadii: [CGFloat]) {
        guard newRadii != radii else { return }
        radii = newRadii
        rebuild()
    }

    func playWobble() {
        root.removeAction(forKey: "wobble")
        let action = SKAction.sequence([
            SKAction.rotate(byAngle: 0.065, duration: 0.08),
            SKAction.rotate(byAngle: -0.13, duration: 0.15),
            SKAction.rotate(byAngle: 0.09, duration: 0.12),
            SKAction.rotate(byAngle: -0.025, duration: 0.08)
        ])
        root.run(action, withKey: "wobble")
    }

    func stopAnimations() {
        root.removeAllActions()
        root.zRotation = 0
    }

    private func rebuild() {
        root.removeAllChildren()
        guard radii.count >= 3 else { return }

        let centers = SnowmanBuilder.relativeTierCenters(radii: radii)
        let bottomR = radii[0]
        let midR = radii[1]
        let topR = radii[2]
        let c0 = centers[0]
        let c1 = centers[1]
        let c2 = centers[2]

        let snowFill = NSColor(calibratedRed: 0.975, green: 0.99, blue: 1.0, alpha: 1.0)
        let snowOutline = NSColor(calibratedRed: 0.68, green: 0.81, blue: 0.93, alpha: 0.95)
        let coal = NSColor(calibratedWhite: 0.13, alpha: 1.0)
        let twig = NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.12, alpha: 1.0)
        let carrot = NSColor(calibratedRed: 0.98, green: 0.49, blue: 0.12, alpha: 1.0)
        let carrotDark = NSColor(calibratedRed: 0.78, green: 0.32, blue: 0.05, alpha: 1.0)

        // Tiers, bottom-up. Later tiers are drawn on top of earlier ones.
        let tierSpecs: [(CGPoint, CGFloat)] = [(c0, bottomR), (c1, midR), (c2, topR)]
        for (index, spec) in tierSpecs.enumerated() {
            let tier = snowEllipse(width: spec.1 * 2, height: spec.1 * 2, fill: snowFill, stroke: snowOutline, lineWidth: 1.6)
            tier.position = spec.0
            tier.zPosition = CGFloat(index)
            root.addChild(tier)
        }

        // Snow highlight arcs (soft blue-white shading on the left side of each tier).
        let highlight = NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.55)
        for (index, spec) in tierSpecs.enumerated() {
            let shade = snowEllipse(width: spec.1 * 0.9, height: spec.1 * 0.55, fill: highlight, stroke: nil)
            shade.position = CGPoint(x: spec.0.x - spec.1 * 0.28, y: spec.0.y + spec.1 * 0.34)
            shade.zPosition = CGFloat(index) + 0.1
            shade.alpha = 0.35
            root.addChild(shade)
        }

        // Twig arms.
        let armY = c1.y + midR * 0.22
        let leftArm = CGMutablePath()
        leftArm.move(to: CGPoint(x: -midR * 0.9, y: armY))
        leftArm.addLine(to: CGPoint(x: -midR * 1.55, y: armY + midR * 0.42))
        leftArm.addLine(to: CGPoint(x: -midR * 1.9, y: armY + midR * 0.32))
        leftArm.move(to: CGPoint(x: -midR * 1.55, y: armY + midR * 0.42))
        leftArm.addLine(to: CGPoint(x: -midR * 1.62, y: armY + midR * 0.72))

        let rightArm = CGMutablePath()
        rightArm.move(to: CGPoint(x: midR * 0.9, y: armY))
        rightArm.addLine(to: CGPoint(x: midR * 1.55, y: armY + midR * 0.42))
        rightArm.addLine(to: CGPoint(x: midR * 1.9, y: armY + midR * 0.32))
        rightArm.move(to: CGPoint(x: midR * 1.55, y: armY + midR * 0.42))
        rightArm.addLine(to: CGPoint(x: midR * 1.62, y: armY + midR * 0.72))

        let leftArmNode = snowStroke(leftArm, color: twig, lineWidth: max(1.8, 2.3 * midR / 24))
        leftArmNode.zPosition = 3.4
        let rightArmNode = snowStroke(rightArm, color: twig, lineWidth: max(1.8, 2.3 * midR / 24))
        rightArmNode.zPosition = 3.4
        root.addChild(leftArmNode)
        root.addChild(rightArmNode)

        // Coal buttons on the middle tier.
        let buttonRadius = max(1.5, midR * 0.105)
        let buttonOffsets: [CGFloat] = [-0.4, -0.02, 0.36]
        for offset in buttonOffsets {
            let button = snowEllipse(width: buttonRadius * 2, height: buttonRadius * 2, fill: coal, stroke: nil)
            button.position = CGPoint(x: 0, y: c1.y + midR * offset)
            button.zPosition = 3.5
            root.addChild(button)
        }

        // Coal eyes.
        let eyeRadius = max(1.6, topR * 0.115)
        for sign in [-1.0, 1.0] as [CGFloat] {
            let eye = snowEllipse(width: eyeRadius * 2, height: eyeRadius * 2.1, fill: coal, stroke: nil)
            eye.position = CGPoint(x: sign * topR * 0.32, y: c2.y + topR * 0.18)
            eye.zPosition = 5
            root.addChild(eye)

            let glint = snowEllipse(width: eyeRadius * 0.55, height: eyeRadius * 0.55, fill: NSColor(calibratedWhite: 1, alpha: 0.85), stroke: nil)
            glint.position = CGPoint(x: sign * topR * 0.32 - eyeRadius * 0.28, y: c2.y + topR * 0.18 + eyeRadius * 0.32)
            glint.zPosition = 5.1
            root.addChild(glint)
        }

        // Carrot nose.
        let nose = CGMutablePath()
        nose.move(to: CGPoint(x: 0, y: c2.y + topR * 0.03))
        nose.addLine(to: CGPoint(x: topR * 1.38, y: c2.y - topR * 0.08))
        nose.addLine(to: CGPoint(x: 0, y: c2.y - topR * 0.22))
        nose.closeSubpath()
        let noseNode = SKShapeNode(path: nose)
        noseNode.fillColor = carrot
        noseNode.strokeColor = carrotDark
        noseNode.lineWidth = 1.1
        noseNode.zPosition = 6
        root.addChild(noseNode)

        // Scarf: a thick ring around the neck plus a hanging tail.
        let scarfColor = Self.scarfColor(appearance.scarf)
        let neckY = c2.y - topR * 0.84
        let neckBand = snowEllipse(width: topR * 2.08, height: topR * 0.54, fill: .clear, stroke: scarfColor, lineWidth: max(2.8, topR * 0.28))
        neckBand.position = CGPoint(x: 0, y: neckY)
        neckBand.zPosition = 7
        root.addChild(neckBand)

        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: topR * 0.55, y: neckY - topR * 0.1))
        tail.addLine(to: CGPoint(x: topR * 0.88, y: neckY - midR * 0.78))
        tail.addLine(to: CGPoint(x: topR * 0.45, y: neckY - midR * 0.84))
        let tailNode = SKShapeNode(path: tail)
        tailNode.fillColor = scarfColor
        tailNode.strokeColor = scarfColor
        tailNode.lineWidth = max(2.6, topR * 0.24)
        tailNode.lineCap = .round
        tailNode.lineJoin = .round
        tailNode.zPosition = 7.1
        root.addChild(tailNode)

        // Random hat.
        let headTopY = c2.y + topR
        let hat = SKNode()
        hat.position = CGPoint(x: 0, y: headTopY)
        hat.zRotation = appearance.tilt
        hat.zPosition = 8
        buildHat(on: hat, topR: topR)
        root.addChild(hat)
    }

    private func buildHat(on hat: SKNode, topR: CGFloat) {
        let dark = NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.18, alpha: 1)
        let bandColor = Self.scarfColor(appearance.scarf)

        switch appearance.hat {
        case .topHat:
            let brim = snowRect(width: topR * 2.55, height: topR * 0.17, corner: topR * 0.08, fill: dark)
            brim.position = CGPoint(x: 0, y: topR * 0.04)
            hat.addChild(brim)
            let crown = snowRect(width: topR * 1.45, height: topR * 0.95, corner: topR * 0.06, fill: dark)
            crown.position = CGPoint(x: 0, y: topR * 0.12 + topR * 0.475)
            hat.addChild(crown)
            let band = snowRect(width: topR * 1.48, height: topR * 0.2, corner: 0, fill: bandColor)
            band.position = CGPoint(x: 0, y: topR * 0.3)
            hat.addChild(band)

        case .beanie:
            let domeColor = Self.hatColor(for: appearance)
            let dome = snowEllipse(width: topR * 2.06, height: topR * 1.3, fill: domeColor, stroke: dark.withAlphaComponent(0.35), lineWidth: 1)
            dome.position = CGPoint(x: 0, y: topR * 0.28)
            hat.addChild(dome)
            let cuff = snowRect(width: topR * 2.16, height: topR * 0.34, corner: topR * 0.15, fill: bandColor)
            cuff.position = CGPoint(x: 0, y: topR * 0.05)
            hat.addChild(cuff)
            let pom = snowEllipse(width: topR * 0.5, height: topR * 0.5, fill: NSColor(calibratedWhite: 0.97, alpha: 1), stroke: NSColor(calibratedWhite: 0.8, alpha: 1), lineWidth: 1)
            pom.position = CGPoint(x: 0, y: topR * 0.98)
            hat.addChild(pom)

        case .bucket:
            let bucketPath = CGMutablePath()
            bucketPath.move(to: CGPoint(x: -topR * 0.74, y: 0))
            bucketPath.addLine(to: CGPoint(x: topR * 0.74, y: 0))
            bucketPath.addLine(to: CGPoint(x: topR * 1.04, y: topR * 1.04))
            bucketPath.addLine(to: CGPoint(x: -topR * 1.04, y: topR * 1.04))
            bucketPath.closeSubpath()
            let bucket = SKShapeNode(path: bucketPath)
            bucket.fillColor = NSColor(calibratedRed: 0.55, green: 0.66, blue: 0.76, alpha: 1)
            bucket.strokeColor = NSColor(calibratedRed: 0.32, green: 0.41, blue: 0.5, alpha: 1)
            bucket.lineWidth = 1.6
            bucket.lineJoin = .round
            hat.addChild(bucket)
            let rim = snowRect(width: topR * 2.26, height: topR * 0.16, corner: topR * 0.07, fill: NSColor(calibratedRed: 0.68, green: 0.78, blue: 0.87, alpha: 1), stroke: NSColor(calibratedRed: 0.32, green: 0.41, blue: 0.5, alpha: 1), lineWidth: 1.2)
            rim.position = CGPoint(x: 0, y: topR * 1.05)
            hat.addChild(rim)
            let handle = CGMutablePath()
            handle.addArc(center: CGPoint(x: 0, y: topR * 1.0), radius: topR * 0.66, startAngle: 0.12 * .pi, endAngle: 0.88 * .pi, clockwise: false)
            let handleNode = snowStroke(handle, color: NSColor(calibratedRed: 0.32, green: 0.41, blue: 0.5, alpha: 1), lineWidth: 1.6)
            hat.addChild(handleNode)

        case .earmuffs:
            let band = CGMutablePath()
            band.addArc(center: CGPoint(x: 0, y: topR * 0.05), radius: topR * 1.05, startAngle: 0.16 * .pi, endAngle: 0.84 * .pi, clockwise: false)
            let bandNode = snowStroke(band, color: dark, lineWidth: max(2.2, topR * 0.15))
            hat.addChild(bandNode)
            let muffColor = Self.hatColor(for: appearance)
            for sign in [-1.0, 1.0] as [CGFloat] {
                let muff = snowEllipse(width: topR * 0.72, height: topR * 0.82, fill: muffColor, stroke: dark.withAlphaComponent(0.3), lineWidth: 1)
                muff.position = CGPoint(x: sign * topR * 1.0, y: topR * 0.2)
                hat.addChild(muff)
            }
        }
    }

    private static func scarfColor(_ scarf: SnowmanScarf) -> NSColor {
        switch scarf {
        case .red: return NSColor(calibratedRed: 0.86, green: 0.2, blue: 0.22, alpha: 1)
        case .blue: return NSColor(calibratedRed: 0.2, green: 0.45, blue: 0.86, alpha: 1)
        case .green: return NSColor(calibratedRed: 0.22, green: 0.62, blue: 0.34, alpha: 1)
        case .mustard: return NSColor(calibratedRed: 0.9, green: 0.66, blue: 0.16, alpha: 1)
        }
    }

    private static func hatColor(for appearance: SnowmanAppearance) -> NSColor {
        switch appearance.hat {
        case .beanie:
            return appearance.scarf == .red ? NSColor(calibratedRed: 0.24, green: 0.56, blue: 0.85, alpha: 1) : NSColor(calibratedRed: 0.86, green: 0.3, blue: 0.3, alpha: 1)
        case .earmuffs:
            return appearance.scarf == .blue ? NSColor(calibratedRed: 0.86, green: 0.45, blue: 0.58, alpha: 1) : NSColor(calibratedRed: 0.34, green: 0.62, blue: 0.86, alpha: 1)
        default:
            return NSColor(calibratedRed: 0.3, green: 0.45, blue: 0.7, alpha: 1)
        }
    }
}
