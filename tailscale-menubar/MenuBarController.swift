//
//  MenuBarController.swift
//  tailscale-menubar
//

import AppKit
import Observation

@main
final class MenuBarController: NSObject, NSApplicationDelegate {
    static func main() {
        let controller = MenuBarController()
        NSApplication.shared.delegate = controller
        // The delegate property is weak; keep the controller alive for the app's lifetime.
        withExtendedLifetime(controller) {
            NSApplication.shared.run()
        }
    }

    private static let adminURL = URL(string: "https://login.tailscale.com/admin")!
    private static let installGuideURL = URL(string: "https://github.com/tailscale/tailscale/wiki/Tailscaled-on-macOS")!

    private var statusItem: NSStatusItem!
    private var tailscale: TailscaleService!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        tailscale = TailscaleService()
        render()
    }

    /// Rebuilds the icon and menu, then re-renders whenever a service property read here changes.
    private func render() {
        withObservationTracking {
            statusItem.button?.image = Self.icon(for: tailscale.status)
            statusItem.menu = buildMenu()
        } onChange: {
            // onChange fires before the new value is stored, so render on the next main-actor turn.
            Task { @MainActor in self.render() }
        }
    }

    private func buildMenu() -> NSMenu {
        let menu = Self.makeMenu()

        if let status = tailscale.status {
            let enabled = !tailscale.isLoading

            if status.isConnected, let selfNode = status.selfNode, let ip = selfNode.primaryIP {
                menu.addItem(item("This device: \(selfNode.displayName) (\(ip))", enabled: enabled) { [tailscale] in
                    tailscale?.copyToClipboard(ip)
                })
            }

            menu.addItem(item(status.isConnected ? "Disconnect" : "Connect", enabled: enabled) { [tailscale] in
                self.runAction { try await tailscale?.setConnected(!status.isConnected) }
            })

            menu.addItem(.separator())

            if status.isConnected {
                menu.addItem(submenu("Network Devices", items: networkDeviceItems(status), enabled: enabled))
                menu.addItem(submenu("Services", items: serviceItems(status), enabled: enabled))
                menu.addItem(submenu("Exit Nodes", items: exitNodeItems(status), enabled: enabled))
            }

            if tailscale.tailnets.count > 1 {
                menu.addItem(submenu("Switch Tailnet", items: tailnetItems(), enabled: enabled))
            }

            menu.addItem(.separator())

            menu.addItem(item("Admin Console...", enabled: enabled) {
                NSWorkspace.shared.open(Self.adminURL)
            })
        } else if let error = tailscale.error {
            let errorItem = label("Error: \(error)")
            errorItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            menu.addItem(errorItem)

            menu.addItem(item("Retry", enabled: !tailscale.isLoading) { [tailscale] in
                Task {
                    await tailscale?.refreshStatus()
                    await tailscale?.refreshTailnets()
                    await tailscale?.refreshAvailableUpdate()
                }
            })
        } else {
            menu.addItem(label("Connecting..."))
        }

        if let update = tailscale.availableUpdate {
            menu.addItem(.separator())
            menu.addItem(submenu("Update Available: \(update.latestVersion)", items: updateItems(update)))
        }

        if tailscale.status != nil || tailscale.error != nil {
            menu.addItem(.separator())
            let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            menu.addItem(quit)
        }

        return menu
    }

    private func networkDeviceItems(_ status: TailscaleStatus) -> [NSMenuItem] {
        let onlinePeers = status.sortedPeers.filter(\.online)
        guard !onlinePeers.isEmpty else {
            return [label("No devices online")]
        }

        return onlinePeers.map { peer in
            item(peer.displayName) { [tailscale] in
                if let ip = peer.primaryIP {
                    tailscale?.copyToClipboard(ip)
                }
            }
        }
    }

    private func serviceItems(_ status: TailscaleStatus) -> [NSMenuItem] {
        let services = status.onlineServices
        guard !services.isEmpty else {
            return [label("No services online")]
        }

        let suffix = (status.currentTailnet?.magicDNSSuffix ?? status.magicDNSSuffix ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return services.flatMap { service in
            let short = serviceItem(service.shortName)
            guard !suffix.isEmpty else { return [short] }

            short.isAlternate = true
            short.keyEquivalentModifierMask = .option
            return [serviceItem("\(service.shortName).\(suffix)"), short]
        }
    }

    private func serviceItem(_ host: String) -> NSMenuItem {
        item(host) {
            if let url = URL(string: "https://\(host)") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func exitNodeItems(_ status: TailscaleStatus) -> [NSMenuItem] {
        let none = item("None") { [tailscale] in
            self.runAction { try await tailscale?.setExitNode(nil) }
        }
        none.state = status.currentExitNode == nil ? .on : .off

        let exitNodes = status.exitNodes
        guard !exitNodes.isEmpty else {
            return [none]
        }

        return [none, .separator()] + exitNodes.map { node in
            let nodeItem = item(node.displayName, enabled: node.online) { [tailscale] in
                self.runAction { try await tailscale?.setExitNode(node) }
            }
            nodeItem.state = node.exitNode ? .on : .off
            return nodeItem
        }
    }

    private func tailnetItems() -> [NSMenuItem] {
        tailscale.tailnets.map { tailnet in
            let isCurrent = tailscale.isCurrentTailnet(tailnet)
            let tailnetItem = item(tailnet.displayName, enabled: !isCurrent) { [tailscale] in
                self.runAction { try await tailscale?.switchTailnet(tailnet) }
            }
            tailnetItem.state = isCurrent ? .on : .off
            return tailnetItem
        }
    }

    private func updateItems(_ update: TailscaleAvailableUpdate) -> [NSMenuItem] {
        [
            label("Installed: \(update.installedVersion)"),
            label("Latest: \(update.latestVersion)"),
            .separator(),
            item("Copy Go install command") { [tailscale] in
                tailscale?.copyToClipboard(update.installCommand)
            },
            item("Open OSS install guide...") {
                NSWorkspace.shared.open(Self.installGuideURL)
            },
            item("View release notes...") {
                NSWorkspace.shared.open(update.releaseNotesURL)
            }
        ]
    }

    /// Runs a state-changing action and shows an alert if it fails; the menu has already closed, so it can't show the error.
    private func runAction(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                let alert = NSAlert()
                alert.messageText = "Tailscale command failed"
                alert.informativeText = error.localizedDescription
                NSApp.activate()
                alert.runModal()
            }
        }
    }

    // MARK: - Menu item helpers

    /// Menus manage isEnabled by hand instead of letting AppKit infer it from targets.
    private static func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }

    private func item(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> NSMenuItem {
        let menuItem = ClosureMenuItem(title: title, handler: action)
        menuItem.isEnabled = enabled
        return menuItem
    }

    private func label(_ title: String) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menuItem.isEnabled = false
        return menuItem
    }

    private func submenu(_ title: String, items: [NSMenuItem], enabled: Bool = true) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = Self.makeMenu()
        items.forEach(menu.addItem)
        menuItem.submenu = menu
        menuItem.isEnabled = enabled
        return menuItem
    }

    // MARK: - Icon

    /// Tailscale logo: 3x3 grid of dots matching official app
    private static let dim: CGFloat = 0.35
    private static let bright: CGFloat = 1
    private static let disconnectedIcon = createIcon(pattern: Array(repeating: dim, count: 9))
    private static let connectedIcon = createIcon(pattern: [
        dim, dim, dim,
        bright, bright, bright,
        dim, bright, dim
    ])
    private static let exitNodeIcon = createIcon(pattern: Array(repeating: bright, count: 9))

    private static func icon(for status: TailscaleStatus?) -> NSImage {
        if status?.currentExitNode != nil {
            return exitNodeIcon
        }
        if status?.isConnected == true {
            return connectedIcon
        }
        return disconnectedIcon
    }

    private static func createIcon(pattern: [CGFloat]) -> NSImage {
        let size = CGFloat(18)
        let dotRadius = CGFloat(2)
        let spacing = CGFloat(5.5)

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let gridWidth = spacing * 2
            let startX = (size - gridWidth) / 2
            let startY = (size - gridWidth) / 2

            for row in 0..<3 {
                for col in 0..<3 {
                    let centerX = startX + CGFloat(col) * spacing
                    let centerY = startY + CGFloat(2 - row) * spacing

                    NSColor.black.withAlphaComponent(pattern[row * 3 + col]).setFill()
                    NSBezierPath(
                        ovalIn: NSRect(
                            x: centerX - dotRadius,
                            y: centerY - dotRadius,
                            width: dotRadius * 2,
                            height: dotRadius * 2
                        )
                    ).fill()
                }
            }

            return true
        }

        image.isTemplate = true
        return image
    }
}

/// NSMenuItem that runs a closure when chosen, so each item doesn't need its own @objc method.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func run() {
        handler()
    }
}
