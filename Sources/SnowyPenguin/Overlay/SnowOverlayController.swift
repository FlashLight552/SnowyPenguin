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
    /// Screen-local rectangle below the menu bar that may contain falling snow.
    private let snowContentRect: CGRect
    private let window: NSWindow
    private let containerLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let emitter: SnowEmitterController

    private var holeLocalRect: CGRect?
    /// Screen-local Dock rect excluded from falling snow so flakes lie/collect on its top edge
    /// instead of covering the Dock bar.
    private var dockLocalRect: CGRect?
    private var paused = true
    private var isVisible = false

    init(screen: ScreenDescriptor, settings: SnowSettings, profile: EnergyProfile) {
        self.screen = screen
        let contentSize = CGSize(width: max(1, screen.frame.width), height: max(1, screen.frame.height))
        self.contentSize = contentSize
        // Clamp the emitter and its clip layer to `visibleFrame.maxY` so snow never falls over
        // the top menu bar, even on displays with a tall notch/menu bar.
        let topLocalY = min(contentSize.height, max(1, screen.visibleFrame.maxY - screen.frame.minY))
        let snowRect = CGRect(x: 0, y: 0, width: contentSize.width, height: topLocalY)
        self.snowContentRect = snowRect
        self.window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.emitter = SnowEmitterController(size: snowRect.size, settings: settings, profile: profile)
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
        // Above the Dock, below the top menu bar.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.setFrame(screen.frame, display: false)

        let view = NSView(frame: CGRect(origin: .zero, size: contentSize))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.masksToBounds = true
        window.contentView = view
    }

    private func configureLayers() {
        let snowBounds = CGRect(origin: .zero, size: snowContentRect.size)
        let scale = screen.backingScaleFactor

        containerLayer.frame = snowContentRect
        containerLayer.masksToBounds = true
        containerLayer.contentsScale = scale
        window.contentView?.layer?.addSublayer(containerLayer)

        emitter.layer.frame = snowBounds
        emitter.layer.contentsScale = scale
        emitter.updateSize(snowContentRect.size)
        containerLayer.addSublayer(emitter.layer)

        maskLayer.frame = snowBounds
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

    /// Excludes the Dock bar from the falling-snow emitter mask.
    func setDockExclusion(localRect: CGRect?) {
        let bounds = CGRect(origin: .zero, size: contentSize)
        if let localRect {
            let clipped = localRect.intersection(bounds)
            dockLocalRect = (!clipped.isNull && clipped.width > 0.5 && clipped.height > 0.5) ? clipped : nil
        } else {
            dockLocalRect = nil
        }
        updateMask()
    }

    private func subtract(_ cut: CGRect, from rect: CGRect) -> [CGRect] {
        let intersection = rect.intersection(cut)
        guard !intersection.isNull, intersection.width > 0.5, intersection.height > 0.5 else {
            return [rect]
        }
        var pieces: [CGRect] = []
        if intersection.minY > rect.minY + 0.01 {
            pieces.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: intersection.minY - rect.minY))
        }
        if intersection.maxY < rect.maxY - 0.01 {
            pieces.append(CGRect(x: rect.minX, y: intersection.maxY, width: rect.width, height: rect.maxY - intersection.maxY))
        }
        if intersection.minX > rect.minX + 0.01 {
            pieces.append(CGRect(x: rect.minX, y: intersection.minY, width: intersection.minX - rect.minX, height: intersection.height))
        }
        if intersection.maxX < rect.maxX - 0.01 {
            pieces.append(CGRect(x: intersection.maxX, y: intersection.minY, width: rect.maxX - intersection.maxX, height: intersection.height))
        }
        return pieces
    }

    private func updateMask() {
        let bounds = CGRect(origin: .zero, size: snowContentRect.size)
        let path = CGMutablePath()
        path.addRect(bounds)

        let offset = CGPoint(x: -snowContentRect.minX, y: -snowContentRect.minY)
        var dockRect: CGRect?
        if let dockLocalRect {
            let local = dockLocalRect.offsetBy(dx: offset.x, dy: offset.y).intersection(bounds)
            if !local.isNull, local.width > 0.5, local.height > 0.5 {
                dockRect = local
            }
        }
        if let hole = holeLocalRect {
            var localHole = hole.offsetBy(dx: offset.x, dy: offset.y).intersection(bounds)
            if !localHole.isNull, localHole.width > 0.5, localHole.height > 0.5 {
                if let dockRect {
                    for piece in subtract(dockRect, from: localHole) where piece.width > 0.01 && piece.height > 0.01 {
                        path.addRect(piece)
                    }
                } else {
                    path.addRect(localHole)
                }
            }
        }
        if let dockRect {
            path.addRect(dockRect)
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
