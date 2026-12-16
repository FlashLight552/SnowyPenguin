import AppKit
import Foundation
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

/// Frame-based penguin animations backed by the 52 PNG sprites in
/// `Resources/PenguinSprites/`. Frame counts and timing mirror the sprite sheet.
enum PenguinAnimation: String, CaseIterable, Equatable {
    case idle
    case walk
    case shovel
    case roll
    case happy
    case angry
    case hit
    case bellySlide = "belly_slide"
    case dance
    case dive
    case emerge
    case nervous
    case snowfall

    var frameCount: Int {
        switch self {
        case .idle: return 4
        case .walk: return 6
        case .shovel: return 4
        case .roll: return 4
        case .happy: return 3
        case .angry: return 3
        case .hit: return 4
        case .bellySlide: return 4
        case .dance: return 4
        case .dive: return 4
        case .emerge: return 4
        case .nervous: return 4
        case .snowfall: return 4
        }
    }

    /// Seconds per frame.
    var frameDuration: TimeInterval {
        switch self {
        case .idle: return 0.20
        case .walk: return 0.12
        case .shovel: return 0.16
        case .roll: return 0.16
        case .happy: return 0.18
        case .angry: return 0.18
        case .hit: return 0.13
        case .bellySlide: return 0.11
        case .dance: return 0.16
        case .dive: return 0.13
        case .emerge: return 0.14
        case .nervous: return 0.12
        case .snowfall: return 0.15
        }
    }

    var loops: Bool {
        switch self {
        case .hit, .dive, .emerge, .snowfall:
            return false
        default:
            return true
        }
    }

    func textureName(index: Int) -> String {
        "penguin_\(rawValue)_\(index)"
    }
}

/// Locates the `PenguinSprites` directory without using SwiftPM's `Bundle.module`.
/// `Bundle.module` calls `fatalError` when the resource bundle is not where SwiftPM expects
/// (it looks next to the `.app` bundle, not in `Contents/Resources`), which crashed the app at
/// launch. This lookup checks every sensible location and returns nil so the procedural vector
/// penguin can be used as a fallback instead of terminating the process.
private enum PenguinResourceLocator {
    private final class BundleToken: NSObject {}

    static let spriteDirectory: URL? = {
        let fileManager = FileManager.default
        let bundleName = "SnowyPenguin_SnowyPenguin.bundle"
        let main = Bundle.main
        var containerCandidates: [URL] = []

        if let resource = main.resourceURL {
            containerCandidates.append(resource.appendingPathComponent(bundleName))
            containerCandidates.append(resource)
        }
        containerCandidates.append(main.bundleURL.appendingPathComponent(bundleName))
        containerCandidates.append(main.bundleURL.appendingPathComponent("Contents/Resources/\(bundleName)"))
        if let executable = main.executableURL {
            let executableDirectory = executable.deletingLastPathComponent()
            containerCandidates.append(executableDirectory.appendingPathComponent(bundleName))
            containerCandidates.append(executableDirectory.deletingLastPathComponent().appendingPathComponent("Resources/\(bundleName)"))
            containerCandidates.append(executableDirectory.deletingLastPathComponent().appendingPathComponent("Resources"))
        }
        if let frameworkResource = Bundle(for: BundleToken.self).resourceURL {
            containerCandidates.append(frameworkResource.appendingPathComponent(bundleName))
            containerCandidates.append(frameworkResource)
        }

        var directoryCandidates: [URL] = []
        for container in containerCandidates {
            directoryCandidates.append(container.appendingPathComponent("PenguinSprites"))
            directoryCandidates.append(container)
        }

        let probeName = "penguin_idle_0.png"
        for directory in directoryCandidates {
            let probe = directory.appendingPathComponent(probeName)
            if fileManager.fileExists(atPath: probe.path) {
                return directory
            }
        }
        return nil
    }()
}

/// Loads every animation's frames once at startup from the bundled `PenguinSprites` PNG files.
/// Any animation whose files are missing is simply absent so `PenguinNode` can fall back to
/// the procedural vector penguin for that animation.
final class PenguinSpriteAtlas {
    static let shared = PenguinSpriteAtlas()

    let textures: [PenguinAnimation: [SKTexture]]

    var loadedFrameCount: Int {
        textures.values.reduce(0) { $0 + $1.count }
    }

    private init() {
        var loaded: [PenguinAnimation: [SKTexture]] = [:]
        let spriteDirectory = PenguinResourceLocator.spriteDirectory
        for animation in PenguinAnimation.allCases {
            var frames: [SKTexture] = []
            var complete = true
            for index in 0..<animation.frameCount {
                let name = animation.textureName(index: index)
                guard let url = spriteDirectory?.appendingPathComponent("\(name).png"),
                      let image = NSImage(contentsOf: url) else {
                    complete = false
                    break
                }
                let texture = SKTexture(image: image)
                texture.filteringMode = .nearest
                frames.append(texture)
            }
            if complete, frames.count == animation.frameCount {
                loaded[animation] = frames
            }
        }
        self.textures = loaded
    }

    func hasTextures(for animation: PenguinAnimation) -> Bool {
        textures[animation] != nil
    }
}

/// Sprite-based penguin with a procedural vector fallback. Origin is at its feet;
/// canonical height is 60 pt. The PNG sprites face right and are mirrored on the X axis
/// for leftward motion through the rig's negative xScale.
final class PenguinNode: SKNode {
    private let rig = SKNode()
    private let vectorRig = SKNode()
    private let sprite = SKSpriteNode()
    private let facePatch = SKShapeNode()
    private var eyeNodes: [SKShapeNode] = []
    private var browNodes: [SKShapeNode] = []
    private let emotionLabel = SKLabelNode()

    private let snowWhite = NSColor(calibratedRed: 0.97, green: 0.985, blue: 1.0, alpha: 1)
    private let bodyDark = NSColor(calibratedRed: 0.075, green: 0.09, blue: 0.14, alpha: 1)
    private let beakOrange = NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.12, alpha: 1)
    private var facing: CGFloat = 1
    private var currentAnimation: PenguinAnimation?
    private var currentAnimationLoops = true
    private var currentFrameRange: ClosedRange<Int>?
    private var currentEmotion: PenguinEmotion = .neutral
    private(set) var sizePoints: Double

    init(size: Double) {
        self.sizePoints = size
        super.init()
        isUserInteractionEnabled = false

        rig.addChild(vectorRig)
        // 144x144 PNG frames have ~4 pt bottom padding below the feet; anchor there so the
        // penguin stands on the snow surface. 84 pt canonical size makes the visible body ~55 pt tall.
        sprite.size = CGSize(width: 84, height: 84)
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0.028)
        sprite.position = .zero
        sprite.zPosition = 2
        sprite.isHidden = true
        rig.addChild(sprite)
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
        let magnitude = abs(rig.xScale) < 0.0001 ? 1 : abs(rig.xScale)
        rig.xScale = facing >= 0 ? magnitude : -magnitude
    }

    func setFacing(_ direction: CGFloat) {
        let newFacing: CGFloat = direction >= 0 ? 1 : -1
        facing = newFacing
        let magnitude = abs(rig.xScale) < 0.0001 ? 1 : abs(rig.xScale)
        rig.xScale = newFacing > 0 ? magnitude : -magnitude
    }

    /// Plays one of the sprite-sheet animations. When the matching PNG frames are missing,
    /// falls back to the procedural vector penguin.
    func play(
        _ animation: PenguinAnimation,
        loop: Bool? = nil,
        frameRange: ClosedRange<Int>? = nil,
        force: Bool = false
    ) {
        let shouldLoop = loop ?? animation.loops
        if !force,
           currentAnimation == animation,
           currentAnimationLoops == shouldLoop,
           currentFrameRange == frameRange {
            return
        }
        currentAnimation = animation
        currentAnimationLoops = shouldLoop
        currentFrameRange = frameRange

        sprite.removeAction(forKey: "frameAnimation")
        guard let allFrames = PenguinSpriteAtlas.shared.textures[animation], !allFrames.isEmpty else {
            sprite.isHidden = true
            vectorRig.isHidden = false
            applyFallbackAnimation(animation)
            updateEmotionLabelVisibility()
            return
        }

        vectorRig.isHidden = true
        sprite.isHidden = false
        rig.removeAction(forKey: "fallback")

        var frames = allFrames
        if let range = frameRange {
            let lower = max(0, min(allFrames.count - 1, range.lowerBound))
            let upper = max(lower, min(allFrames.count - 1, range.upperBound))
            frames = Array(allFrames[lower...upper])
        }
        guard !frames.isEmpty else { return }
        sprite.texture = frames[0]

        let animate = SKAction.animate(
            with: frames,
            timePerFrame: animation.frameDuration,
            resize: false,
            restore: false
        )
        if shouldLoop {
            sprite.run(SKAction.repeatForever(animate), withKey: "frameAnimation")
        } else {
            // One-shot animations play through once and leave the last frame on screen.
            sprite.run(animate, withKey: "frameAnimation")
        }
        updateEmotionLabelVisibility()
    }

    func setEmotion(_ emotion: PenguinEmotion) {
        currentEmotion = emotion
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

        updateEmotionLabelVisibility()
    }

    private func updateEmotionLabelVisibility() {
        if !sprite.isHidden {
            emotionLabel.isHidden = true
        } else {
            emotionLabel.isHidden = emotionLabel.text?.isEmpty ?? true
        }
    }

    private func applyFallbackAnimation(_ animation: PenguinAnimation) {
        rig.removeAction(forKey: "fallback")
        switch animation {
        case .happy, .dance:
            playPetBounce()
            if animation == .dance {
                let hop = SKAction.sequence([
                    SKAction.moveBy(x: 0, y: 4, duration: 0.16),
                    SKAction.moveBy(x: 0, y: -4, duration: 0.16)
                ])
                rig.run(SKAction.repeatForever(hop), withKey: "fallback")
            }
        case .angry, .hit, .nervous, .snowfall, .dive, .emerge, .bellySlide, .roll, .shovel, .walk, .idle:
            if animation == .angry || animation == .hit || animation == .nervous || animation == .snowfall {
                playShake()
            }
        }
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
        setFacing(facing)
    }

    private func buildCanonicalPenguin() {
        // Feet.
        let footColor = beakOrange
        for sign in [-1.0, 1.0] as [CGFloat] {
            let foot = penguinEllipse(width: 12, height: 5, fill: footColor)
            foot.position = CGPoint(x: sign * 8, y: 2.4)
            foot.zPosition = 0.1
            vectorRig.addChild(foot)
        }

        // Flippers behind the body silhouette.
        for sign in [-1.0, 1.0] as [CGFloat] {
            let flipper = penguinEllipse(width: 9.5, height: 22, fill: bodyDark)
            flipper.position = CGPoint(x: sign * 19, y: 25)
            flipper.zRotation = sign * 0.34
            flipper.zPosition = 0.4
            vectorRig.addChild(flipper)
        }

        // Body and head.
        let body = penguinEllipse(width: 35, height: 43, fill: bodyDark)
        body.position = CGPoint(x: 0, y: 26)
        body.zPosition = 1
        vectorRig.addChild(body)

        let head = penguinEllipse(width: 26, height: 25, fill: bodyDark)
        head.position = CGPoint(x: 0, y: 45.5)
        head.zPosition = 1.05
        vectorRig.addChild(head)

        let belly = penguinEllipse(width: 23, height: 27, fill: snowWhite)
        belly.position = CGPoint(x: 0, y: 23)
        belly.zPosition = 1.2
        vectorRig.addChild(belly)

        facePatch.path = CGPath(ellipseIn: CGRect(x: -10.8, y: -8.2, width: 21.6, height: 16.4), transform: nil)
        facePatch.fillColor = snowWhite
        facePatch.strokeColor = .clear
        facePatch.position = CGPoint(x: 0, y: 44.4)
        facePatch.zPosition = 1.25
        vectorRig.addChild(facePatch)

        // Cheeks.
        let blush = NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.62, alpha: 0.55)
        for sign in [-1.0, 1.0] as [CGFloat] {
            let cheek = penguinEllipse(width: 4.6, height: 2.6, fill: blush)
            cheek.position = CGPoint(x: sign * 7.6, y: 41.6)
            cheek.zPosition = 1.3
            vectorRig.addChild(cheek)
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
        vectorRig.addChild(beak)

        // Eyes.
        for sign in [-1.0, 1.0] as [CGFloat] {
            let eye = penguinEllipse(width: 4.2, height: 4.8, fill: bodyDark)
            eye.position = CGPoint(x: sign * 5.3, y: 45.8)
            eye.zPosition = 1.6
            vectorRig.addChild(eye)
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
            vectorRig.addChild(brow)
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
