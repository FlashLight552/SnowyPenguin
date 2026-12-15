import AppKit
import Foundation
import SnowyPenguinCore

enum ScreenProvider {
    static func currentScreens() -> [ScreenDescriptor] {
        var result: [ScreenDescriptor] = []
        for (index, screen) in NSScreen.screens.enumerated() {
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number?.uint32Value ?? UInt32(index + 1)
            result.append(ScreenDescriptor(
                id: id,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                backingScaleFactor: screen.backingScaleFactor
            ))
        }
        return result
    }

    static var primaryScreenHeight: CGFloat {
        let screens = NSScreen.screens
        return screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screens.first?.frame.height
            ?? 0
    }
}
