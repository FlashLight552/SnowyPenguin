import AppKit
import Foundation

@main
struct SnowyPenguinApplication {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        if ProcessInfo.processInfo.environment["SNOWYPENGUIN_VERIFY_SPRITES"] == "1" {
            let count = PenguinSpriteAtlas.shared.loadedFrameCount
            let message = "SnowyPenguinSpriteFrames=\(count)\n"
            FileHandle.standardError.write(Data(message.utf8))
        }
        let appDelegate = AppDelegate()
        application.delegate = appDelegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
