import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class ScreenGeometryTests: XCTestCase {
    func testAXToAppKitConversion() {
        let ax = CGRect(x: 100, y: 50, width: 300, height: 200)
        let appKit = ScreenGeometry.appKitRect(fromAX: ax, primaryScreenHeight: 900)
        XCTAssertEqual(appKit.origin.x, 100)
        XCTAssertEqual(appKit.origin.y, 650)
        XCTAssertEqual(appKit.size, CGSize(width: 300, height: 200))
    }

    func testLocalizePointAndRect() {
        let screen = ScreenDescriptor(id: 1, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))
        let local = ScreenGeometry.localize(CGRect(x: -1800, y: 100, width: 400, height: 300), in: screen)
        XCTAssertEqual(local, CGRect(x: 120, y: 100, width: 400, height: 300))
        XCTAssertEqual(ScreenGeometry.localize(point: CGPoint(x: -1900, y: 50), in: screen), CGPoint(x: 20, y: 50))
    }

    func testFullscreenPredicate() {
        let screen = ScreenDescriptor(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 60, width: 1440, height: 815))
        XCTAssertTrue(ScreenGeometry.isFullscreen(windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), screens: [screen]))
        XCTAssertTrue(ScreenGeometry.isFullscreen(windowFrame: CGRect(x: 1, y: -1, width: 1439, height: 901), screens: [screen]))
        XCTAssertFalse(ScreenGeometry.isFullscreen(windowFrame: CGRect(x: 0, y: 60, width: 1440, height: 815), screens: [screen]))
        XCTAssertFalse(ScreenGeometry.isFullscreen(windowFrame: .null, screens: [screen]))
    }

    func testScreenContainingLargestIntersection() {
        let left = ScreenDescriptor(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 775))
        let right = ScreenDescriptor(id: 2, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 1000, y: 0, width: 1000, height: 775))
        let window = CGRect(x: 850, y: 100, width: 400, height: 300)
        XCTAssertEqual(ScreenGeometry.screen(containing: window, screens: [left, right])?.id, 2)
        XCTAssertEqual(ScreenGeometry.primaryScreen(in: [right, left])?.id, 1)
    }

    func testBottomDockFallbackGeometry() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 80, width: 1440, height: 800)
        let screen = ScreenDescriptor(id: 1, frame: frame, visibleFrame: visible)
        let dock = ScreenGeometry.fallbackDockGeometry(for: screen)
        XCTAssertEqual(dock?.edge, .bottom)
        XCTAssertEqual(dock?.ledgeY ?? 0, 80, accuracy: 0.001)
        // The ledge sits exactly on the Dock's top edge (visibleFrame.minY in AppKit).
        XCTAssertEqual(dock?.ledgeY ?? -1, screen.visibleFrame.minY, accuracy: 0.001)
        XCTAssertEqual(dock?.xRange.lowerBound ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(dock?.xRange.upperBound ?? -1, 1440, accuracy: 0.001)
        XCTAssertTrue(ScreenGeometry.hasReservedDockSpace(screen))

        let actual = DockGeometry(edge: .bottom, dockRect: CGRect(x: 400, y: 0, width: 640, height: 80))
        XCTAssertEqual(actual.ledgeY, actual.dockRect.maxY)
        XCTAssertEqual(actual.ledgeY, 80, accuracy: 0.001)
    }

    func testAutoHiddenDockHasNoReservedSpaceOrFallback() {
        // With auto-hide the Dock does not reserve space: visibleFrame only excludes the menu bar.
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let screen = ScreenDescriptor(id: 1, frame: frame, visibleFrame: visible)
        XCTAssertNil(ScreenGeometry.fallbackDockGeometry(for: screen))
        XCTAssertFalse(ScreenGeometry.hasReservedDockSpace(screen))
    }

    func testLeftDockFallbackGeometry() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 70, y: 0, width: 1370, height: 875)
        let screen = ScreenDescriptor(id: 1, frame: frame, visibleFrame: visible)
        let dock = ScreenGeometry.fallbackDockGeometry(for: screen)
        XCTAssertEqual(dock?.edge, .left)
        XCTAssertEqual(dock?.dockRect, CGRect(x: 0, y: 0, width: 70, height: 900))
        XCTAssertEqual(dock?.ledgeWidth, 70)
    }

    func testDockSnowRangeStaysInsideRoundedPlateEnds() {
        // Typical bottom Dock: 660 pt wide, 72 pt tall, top ledge at y = 922.
        let dock = DockGeometry(edge: .bottom, dockRect: CGRect(x: 470, y: 850, width: 660, height: 72))
        XCTAssertEqual(dock.snowCornerInset, 26, accuracy: 0.001)
        XCTAssertEqual(dock.snowRange.lowerBound, 496, accuracy: 0.001)
        XCTAssertEqual(dock.snowRange.upperBound, 1104, accuracy: 0.001)
        XCTAssertEqual(dock.snowWidth, 608, accuracy: 0.001)
        // Snow range never touches or exceeds the rounded ends of the Dock plate.
        XCTAssertGreaterThan(dock.snowRange.lowerBound, dock.xRange.lowerBound)
        XCTAssertLessThan(dock.snowRange.upperBound, dock.xRange.upperBound)
    }

    func testNarrowDockSnowInsetScalesWithWidth() {
        let dock = DockGeometry(edge: .right, dockRect: CGRect(x: 1380, y: 180, width: 60, height: 700))
        XCTAssertEqual(dock.snowCornerInset, 9.6, accuracy: 0.001)
        XCTAssertEqual(dock.snowWidth, 40.8, accuracy: 0.001)
    }
}
