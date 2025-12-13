//
//  tailscale_menubarApp.swift
//  tailscale-menubar
//

import SwiftUI
import AppKit

@main
struct TailscaleMenubarApp: App {
    @State private var tailscale = TailscaleService()

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu(tailscale: tailscale)
        } label: {
            TailscaleIcon(status: tailscale.status)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Tailscale logo: 3x3 grid of dots matching official app
struct TailscaleIcon: View {
    let status: TailscaleStatus?

    private static let dim: CGFloat = 0.35
    private static let bright: CGFloat = 1
    private static let disconnectedIcon = createIcon(pattern: Array(repeating: dim, count: 9))
    private static let connectedIcon = createIcon(pattern: [
        dim, dim, dim,
        bright, bright, bright,
        dim, bright, dim
    ])
    private static let exitNodeIcon = createIcon(pattern: Array(repeating: bright, count: 9))

    var body: some View {
        Image(nsImage: icon)
    }

    private var icon: NSImage {
        if status?.currentExitNode != nil {
            return Self.exitNodeIcon
        }
        if status?.isConnected == true {
            return Self.connectedIcon
        }
        return Self.disconnectedIcon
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
