import AppKit
import CoreGraphics
import SpriteKit
import SnowyPenguinCore

/// SKView subclass that forwards mouse interactions to the scene.
/// Mouse-move hover is routed separately by PassthroughEventRouter.
final class InteractiveSKView: SKView {
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: ((CGPoint) -> Void)?
    var onMouseUp: ((CGPoint) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseDragged?(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        onMouseUp?(convert(event.locationInWindow, from: nil))
    }
}

/// Borderless non-activating panel that never becomes key or main.
final class InteractivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One transparent interactive overlay per display, hosting a SpriteKit scene above the snow layer.
@MainActor
final class InteractiveOverlayController {
    let screen: ScreenDescriptor
    let scene: InteractiveScene
    let panel: InteractivePanel
    let skView: InteractiveSKView

    private var isVisible = false
    private var isInteractive = false

    init(screen: ScreenDescriptor) {
        self.screen = screen
        let size = CGSize(width: max(1, screen.frame.width), height: max(1, screen.frame.height))

        let createdPanel = InteractivePanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let createdView = InteractiveSKView(frame: CGRect(origin: .zero, size: size))
        let createdScene = InteractiveScene(screen: screen)

        self.panel = createdPanel
        self.skView = createdView
        self.scene = createdScene

        configurePanel(createdPanel, screen: screen)
        configureView(createdView, size: size)
        configureScene(createdScene, size: size)
    }

    private func configurePanel(_ panel: InteractivePanel, screen: ScreenDescriptor) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.setFrame(screen.frame, display: false)
        panel.contentView = skView
    }

    private func configureView(_ view: InteractiveSKView, size: CGSize) {
        view.frame = CGRect(origin: .zero, size: size)
        view.autoresizingMask = [.width, .height]
        view.allowsTransparency = true
        view.backgroundColor = .clear
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        view.preferredFramesPerSecond = 24
        view.isPaused = true

        let interactiveScene = scene
        view.onMouseDown = { [weak interactiveScene] point in interactiveScene?.beginInteraction(at: point) }
        view.onMouseDragged = { [weak interactiveScene] point in interactiveScene?.updateInteraction(to: point) }
        view.onMouseUp = { [weak interactiveScene] point in interactiveScene?.endInteraction(at: point) }
    }

    private func configureScene(_ scene: InteractiveScene, size: CGSize) {
        scene.size = size
        scene.scaleMode = .resizeFill
        scene.anchorPoint = .zero
        scene.backgroundColor = .clear
        skView.presentScene(scene)
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible {
            panel.orderFrontRegardless()
        } else {
            setInteractive(false)
            panel.orderOut(nil)
        }
    }

    func setRunning(_ running: Bool) {
        let shouldPause = !running
        if skView.isPaused != shouldPause {
            skView.isPaused = shouldPause
        }
    }

    func setFPS(_ fps: Int) {
        guard fps > 0 else { return }
        if skView.preferredFramesPerSecond != fps {
            skView.preferredFramesPerSecond = fps
        }
    }

    func setInteractive(_ interactive: Bool) {
        guard interactive != isInteractive else { return }
        isInteractive = interactive
        panel.ignoresMouseEvents = !interactive
    }
}
