import AppKit

/// Commands available from the penguin right-click menu and the status bar context menu.
enum PenguinMenuCommand: Int {
    case idle
    case walk
    case bellySlide
    case shovel
    case roll
    case diveEmerge
    case dance
    case snowfall
    case nervous
    case happy
    case angry
    case toggleSnowfall
    case toggleMelting
    case scaleSmall
    case scaleMedium
    case scaleLarge
}

/// Builds the shared NSMenu used by right-clicking the penguin and by right-clicking the menu-bar icon.
@MainActor
final class PenguinContextMenuController: NSObject {
    var onCommand: ((PenguinMenuCommand) -> Void)?
    var currentScale: () -> Double = { 56 }
    var isSnowfallEnabled: () -> Bool = { true }
    var isMeltingEnabled: () -> Bool = { false }

    func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "SnowyPenguin")
        menu.autoenablesItems = false

        let stateItems: [(String, PenguinMenuCommand)] = [
            ("Idle", .idle),
            ("Walk", .walk),
            ("Belly Slide", .bellySlide),
            ("Shovel", .shovel),
            ("Roll", .roll),
            ("Dive -> Emerge", .diveEmerge),
            ("Dance", .dance),
            ("Snowfall", .snowfall),
            ("Nervous", .nervous),
            ("Happy", .happy),
            ("Angry", .angry)
        ]
        for (title, command) in stateItems {
            menu.addItem(makeItem(title: title, command: command))
        }

        menu.addItem(.separator())

        let snowTitle = isSnowfallEnabled() ? "Toggle Snowfall (Off)" : "Toggle Snowfall (On)"
        menu.addItem(makeItem(title: snowTitle, command: .toggleSnowfall))
        let meltTitle = isMeltingEnabled() ? "Toggle Melting (Off)" : "Toggle Melting (On)"
        menu.addItem(makeItem(title: meltTitle, command: .toggleMelting))

        menu.addItem(.separator())

        let scaleItem = NSMenuItem(title: "Penguin Scale", action: nil, keyEquivalent: "")
        let scaleMenu = NSMenu(title: "Penguin Scale")
        scaleMenu.autoenablesItems = false
        let current = currentScale()
        let presets: [(String, PenguinMenuCommand, Double)] = [
            ("Small", .scaleSmall, 40),
            ("Medium", .scaleMedium, 56),
            ("Large", .scaleLarge, 76)
        ]
        var closestCommand: PenguinMenuCommand = .scaleMedium
        var closestDistance = Double.greatestFiniteMagnitude
        for (title, command, value) in presets {
            let item = makeItem(title: title, command: command)
            let distance = abs(value - current)
            if distance < closestDistance {
                closestDistance = distance
                closestCommand = command
            }
            scaleMenu.addItem(item)
        }
        if let item = scaleMenu.items.first(where: { ($0.representedObject as? NSNumber)?.intValue == closestCommand.rawValue }) {
            item.state = .on
        }
        scaleItem.submenu = scaleMenu
        menu.addItem(scaleItem)

        return menu
    }

    private func makeItem(title: String, command: PenguinMenuCommand) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = NSNumber(value: command.rawValue)
        item.isEnabled = true
        return item
    }

    @objc private func handleItem(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber,
              let command = PenguinMenuCommand(rawValue: number.intValue) else { return }
        onCommand?(command)
    }
}
