import AppKit
import CoreGraphics
import QuartzCore
import SnowyPenguinCore

/// One transparent click-through window per display with a CAEmitterLayer snowfall.
/// A CAShapeLayer mask with the even-odd fill rule cuts out the focused window rectangle.
@MainActor
final class SnowOverlayController {
    let screen: ScreenDescriptor

    private let contentSize: CGSize
    private let window: NSWindow
    private let containerLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let emitter: SnowEmitterController

    private var holeLocalRect: CGRect?
    private var paused = true
    private var isVisible = false

    init(screen: ScreenDescriptor, settings: SnowSettings, profile: EnergyProfile) {
        self.screen = screen
        self.contentSize = CGSize(width: max(1, screen.frame.width), height: max(1, screen.frame.height))
        self.window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.emitter = SnowEmitterController(size: contentSize, settings: settings, profile: profile)
        configureWindow()
        configureLayers()
        // A fresh overlay starts paused; the coordinator's first applyStageState() decides whether to show it.
        emitter.setPaused(true)
    }

    private func configureWindow() {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.acceptsMouseMovedEvents = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.setFrame(screen.frame, display: false)

        let view = NSView(frame: CGRect(origin: .zero, size: contentSize))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.masksToBounds = true
        window.contentView = view
    }

    private func configureLayers() {
        let bounds = CGRect(origin: .zero, size: contentSize)
        let scale = screen.backingScaleFactor

        containerLayer.frame = bounds
        containerLayer.masksToBounds = true
        containerLayer.contentsScale = scale
        window.contentView?.layer?.addSublayer(containerLayer)

        emitter.layer.frame = bounds
        emitter.layer.contentsScale = scale
        emitter.updateSize(contentSize)
        containerLayer.addSublayer(emitter.layer)

        maskLayer.frame = bounds
        maskLayer.contentsScale = scale
        maskLayer.fillRule = .evenOdd
        maskLayer.fillColor = NSColor.white.cgColor
        maskLayer.strokeColor = nil
        emitter.layer.mask = maskLayer
        updateMask()
    }

    /// `localRect` is the focused-window intersection in screen-local coordinates (bottom-left origin).
    func setHole(localRect: CGRect?) {
        let bounds = CGRect(origin: .zero, size: contentSize)
        if let localRect {
            let clipped = localRect.intersection(bounds)
            holeLocalRect = (!clipped.isNull && clipped.width > 0.5 && clipped.height > 0.5) ? clipped : nil
        } else {
            holeLocalRect = nil
        }
        updateMask()
    }

    private func updateMask() {
        let bounds = CGRect(origin: .zero, size: contentSize)
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole = holeLocalRect {
            path.addRect(hole)
        }
        maskLayer.frame = bounds
        maskLayer.path = path
    }

    func apply(settings: SnowSettings, profile: EnergyProfile) {
        emitter.apply(settings: settings, profile: profile)
    }

    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        if paused {
            emitter.setPaused(true)
            window.orderOut(nil)
            isVisible = false
        } else {
            emitter.setPaused(false)
            window.orderFrontRegardless()
            isVisible = true
        }
    }

    func refreshOrder() {
        guard !paused else { return }
        window.orderFrontRegardless()
        isVisible = true
    }
}
