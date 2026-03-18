//
//  MenuBarView.swift
//  tailscale-menubar
//

import SwiftUI

struct MenuBarMenu: View {
    @Bindable var tailscale: TailscaleService

    private static let adminURL = URL(string: "https://login.tailscale.com/admin")!
    private static let installGuideURL = URL(string: "https://github.com/tailscale/tailscale/wiki/Tailscaled-on-macOS")!

    var body: some View {
        if let status = tailscale.status {
            Group {
                if status.isConnected, let selfNode = status.selfNode, let ip = selfNode.primaryIP {
                    Button("This device: \(selfNode.displayName) (\(ip))") {
                        tailscale.copyToClipboard(ip)
                    }
                }

                Button(status.isConnected ? "Disconnect" : "Connect") {
                    Task { await tailscale.setConnected(!status.isConnected) }
                }

                Divider()

                if status.isConnected {
                    let onlinePeers = status.sortedPeers.filter(\.online)
                    let exitNodes = status.exitNodes

                    Menu("Network Devices") {
                        if onlinePeers.isEmpty {
                            Text("No devices online")
                        } else {
                            ForEach(onlinePeers) { peer in
                                Button(peer.displayName) {
                                    if let ip = peer.primaryIP {
                                        tailscale.copyToClipboard(ip)
                                    }
                                }
                            }
                        }
                    }

                    Menu("Exit Nodes") {
                        Button(status.currentExitNode == nil ? "✓ None" : "None") {
                            Task { await tailscale.setExitNode(nil) }
                        }

                        if !exitNodes.isEmpty {
                            Divider()

                            ForEach(exitNodes) { node in
                                Button(node.exitNode ? "✓ \(node.displayName)" : node.displayName) {
                                    Task { await tailscale.setExitNode(node) }
                                }
                                .disabled(!node.online)
                            }
                        }
                    }

                    Divider()
                }

                Button("Admin Console...") {
                    NSWorkspace.shared.open(Self.adminURL)
                }
            }
            .disabled(tailscale.isLoading)

            updateMenuItem

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } else if let error = tailscale.error {
            Label("Error: \(error)", systemImage: "exclamationmark.triangle")

            Button("Retry") {
                Task {
                    await tailscale.refreshStatus()
                    await tailscale.refreshAvailableUpdate()
                }
            }
            .disabled(tailscale.isLoading)

            updateMenuItem

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        } else {
            HStack {
                ProgressView()
                Text("Connecting...")
            }
        }
    }

    @ViewBuilder
    private var updateMenuItem: some View {
        if let update = tailscale.availableUpdate {
            Divider()

            Menu("Update Available: \(update.latestVersion)") {
                Text("Installed: \(update.installedVersion)")
                Text("Latest: \(update.latestVersion)")

                Divider()

                Button("Copy Go install command") {
                    tailscale.copyToClipboard(update.installCommand)
                }

                Button("Open OSS install guide...") {
                    NSWorkspace.shared.open(Self.installGuideURL)
                }

                Button("View release notes...") {
                    NSWorkspace.shared.open(update.releaseNotesURL)
                }
            }
        }
    }
}
