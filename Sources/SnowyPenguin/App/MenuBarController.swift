import AppKit
import SwiftUI

/// Menu bar status item hosting the SwiftUI settings popover.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let store: SettingsStore
    private let contextMenuController: PenguinContextMenuController

    init(store: SettingsStore, contextMenuController: PenguinContextMenuController) {
        self.store = store
        self.contextMenuController = contextMenuController
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "SnowyPenguin")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "SnowyPenguin"
            button.target = self
            button.action = #selector(togglePopover(_:))
            _ = button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 380, height: 760)
        popover.contentViewController = NSHostingController(rootView: SettingsView(store: store))
    }

    @objc private func togglePopover(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.type == .rightMouseDown {
            closePopover()
            showContextMenu()
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            store.refreshStatus()
            guard let button = statusItem.button else { return }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = contextMenuController.makeMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }
}
