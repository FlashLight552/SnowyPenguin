import AppKit
import SpriteKit
import SnowyPenguinCore

private func penguinEllipse(width: CGFloat, height: CGFloat, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1) -> SKShapeNode {
    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    let node = SKShapeNode(path: CGPath(ellipseIn: rect, transform: nil))
    node.fillColor = fill
    node.strokeColor = stroke ?? .clear
    node.lineWidth = lineWidth
    node.isAntialiased = true
    return node
}

/// Vector penguin with switchable facial emotions. Origin is at its feet; canonical height is 60 pt.
final class PenguinNode: SKNode {
    private let rig = SKNode()
    private let facePatch = SKShapeNode()
    private var eyeNodes: [SKShapeNode] = []
    private var browNodes: [SKShapeNode] = []
    private let emotionLabel = SKLabelNode()

    private let snowWhite = NSColor(calibratedRed: 0.97, green: 0.985, blue: 1.0, alpha: 1)
    private let bodyDark = NSColor(calibratedRed: 0.075, green: 0.09, blue: 0.14, alpha: 1)
    private let beakOrange = NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.12, alpha: 1)
    private var facing: CGFloat = 1
    private(set) var sizePoints: Double

    init(size: Double) {
        self.sizePoints = size
        super.init()
        isUserInteractionEnabled = false
        addChild(rig)
        buildCanonicalPenguin()
        setSize(size)
        setEmotion(.neutral)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSize(_ size: Double) {
        sizePoints = min(max(size, 32), 96)
        let factor = CGFloat(sizePoints / 60.0)
        xScale = factor
        yScale = factor
        rig.xScale = facing
    }

    func setFacing(_ direction: CGFloat) {
        facing = direction >= 0 ? 1 : -1
        rig.xScale = facing
    }

    func setEmotion(_ emotion: PenguinEmotion) {
        // Reset expression state.
        facePatch.fillColor = snowWhite
        for eye in eyeNodes {
            eye.isHidden = false
            eye.xScale = 1
            eye.yScale = 1
            eye.fillColor = bodyDark
        }
        for brow in browNodes {
            brow.isHidden = true
            brow.alpha = 1
        }
        emotionLabel.isHidden = true
        emotionLabel.text = ""

        switch emotion {
        case .neutral:
            break
        case .curious:
            emotionLabel.text = "❓"
            for eye in eyeNodes { eye.yScale = 1.12 }
        case .happy:
            for eye in eyeNodes { eye.yScale = 0.38 }
            emotionLabel.text = "❤️"
        case .proud:
            for eye in eyeNodes { eye.yScale = 0.58 }
            emotionLabel.text = "❄️"
        case .angry:
            facePatch.fillColor = NSColor(calibratedRed: 0.97, green: 0.62, blue: 0.62, alpha: 1)
            for brow in browNodes { brow.isHidden = false }
            for eye in eyeNodes { eye.fillColor = NSColor(calibratedRed: 0.25, green: 0.02, blue: 0.02, alpha: 1) }
            emotionLabel.text = "💢"
        case .shocked:
            for eye in eyeNodes {
                eye.xScale = 1.35
                eye.yScale = 1.4
            }
            emotionLabel.text = "❗"
        case .dizzy:
            for eye in eyeNodes { eye.isHidden = true }
            facePatch.fillColor = NSColor(calibratedRed: 0.9, green: 0.95, blue: 1.0, alpha: 1)
            emotionLabel.text = "💫"
        case .grumpy:
            for brow in browNodes {
                brow.isHidden = false
                brow.alpha = 0.75
            }
            for eye in eyeNodes { eye.yScale = 0.55 }
            emotionLabel.text = "😤"
        }

        emotionLabel.isHidden = emotionLabel.text?.isEmpty ?? true
    }

    func playShake() {
        rig.removeAction(forKey: "shake")
        let action = SKAction.sequence([
            SKAction.rotate(byAngle: -0.12, duration: 0.06),
            SKAction.rotate(byAngle: 0.24, duration: 0.12),
            SKAction.rotate(byAngle: -0.24, duration: 0.12),
            SKAction.rotate(byAngle: 0.12, duration: 0.06)
        ])
        rig.run(action, withKey: "shake")
    }

    func playPetBounce() {
        rig.removeAction(forKey: "bounce")
        let up = SKAction.moveBy(x: 0, y: 3.5, duration: 0.11)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: 0, y: -3.5, duration: 0.13)
        down.timingMode = .easeIn
        rig.run(SKAction.sequence([up, down]), withKey: "bounce")
    }

    func stopAnimations() {
        rig.removeAllActions()
        rig.zRotation = 0
        rig.position = .zero
        rig.xScale = facing
    }

    private func buildCanonicalPenguin() {
        // Feet.
        let footColor = beakOrange
        for sign in [-1.0, 1.0] as [CGFloat] {
            let foot = penguinEllipse(width: 12, height: 5, fill: footColor)
            foot.position = CGPoint(x: sign * 8, y: 2.4)
            foot.zPosition = 0.1
            rig.addChild(foot)
        }

        // Flippers behind the body silhouette.
        for sign in [-1.0, 1.0] as [CGFloat] {
            let flipper = penguinEllipse(width: 9.5, height: 22, fill: bodyDark)
            flipper.position = CGPoint(x: sign * 19, y: 25)
            flipper.zRotation = sign * 0.34
            flipper.zPosition = 0.4
            rig.addChild(flipper)
        }

        // Body and head.
        let body = penguinEllipse(width: 35, height: 43, fill: bodyDark)
        body.position = CGPoint(x: 0, y: 26)
        body.zPosition = 1
        rig.addChild(body)

        let head = penguinEllipse(width: 26, height: 25, fill: bodyDark)
        head.position = CGPoint(x: 0, y: 45.5)
        head.zPosition = 1.05
        rig.addChild(head)

        let belly = penguinEllipse(width: 23, height: 27, fill: snowWhite)
        belly.position = CGPoint(x: 0, y: 23)
        belly.zPosition = 1.2
        rig.addChild(belly)

        facePatch.path = CGPath(ellipseIn: CGRect(x: -10.8, y: -8.2, width: 21.6, height: 16.4), transform: nil)
        facePatch.fillColor = snowWhite
        facePatch.strokeColor = .clear
        facePatch.position = CGPoint(x: 0, y: 44.4)
        facePatch.zPosition = 1.25
        rig.addChild(facePatch)

        // Cheeks.
        let blush = NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.62, alpha: 0.55)
        for sign in [-1.0, 1.0] as [CGFloat] {
            let cheek = penguinEllipse(width: 4.6, height: 2.6, fill: blush)
            cheek.position = CGPoint(x: sign * 7.6, y: 41.6)
            cheek.zPosition = 1.3
            rig.addChild(cheek)
        }

        // Beak.
        let beakPath = CGMutablePath()
        beakPath.move(to: CGPoint(x: -4.2, y: 42.2))
        beakPath.addLine(to: CGPoint(x: 4.2, y: 42.2))
        beakPath.addLine(to: CGPoint(x: 0, y: 37.7))
        beakPath.closeSubpath()
        let beak = SKShapeNode(path: beakPath)
        beak.fillColor = beakOrange
        beak.strokeColor = NSColor(calibratedRed: 0.8, green: 0.38, blue: 0.05, alpha: 1)
        beak.lineWidth = 0.9
        beak.lineJoin = .round
        beak.zPosition = 1.45
        rig.addChild(beak)

        // Eyes.
        for sign in [-1.0, 1.0] as [CGFloat] {
            let eye = penguinEllipse(width: 4.2, height: 4.8, fill: bodyDark)
            eye.position = CGPoint(x: sign * 5.3, y: 45.8)
            eye.zPosition = 1.6
            rig.addChild(eye)
            eyeNodes.append(eye)
        }

        // Eyebrows, shown for angry/grumpy expressions.
        let browColor = NSColor(calibratedRed: 0.25, green: 0.03, blue: 0.03, alpha: 1)
        for sign in [-1.0, 1.0] as [CGFloat] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: sign * 8.4, y: 49.3))
            path.addLine(to: CGPoint(x: sign * 3.4, y: 47.5))
            let brow = SKShapeNode(path: path)
            brow.strokeColor = browColor
            brow.fillColor = .clear
            brow.lineWidth = 1.9
            brow.lineCap = .round
            brow.zPosition = 1.7
            brow.isHidden = true
            rig.addChild(brow)
            browNodes.append(brow)
        }

        // Emotion bubble above the head. It lives outside the mirrored rig so emoji are not flipped.
        emotionLabel.fontName = "Apple Color Emoji"
        emotionLabel.fontSize = 17
        emotionLabel.fontColor = .white
        emotionLabel.horizontalAlignmentMode = .center
        emotionLabel.verticalAlignmentMode = .center
        emotionLabel.position = CGPoint(x: 0, y: 74)
        emotionLabel.zPosition = 6
        emotionLabel.isHidden = true
        addChild(emotionLabel)
    }
}
