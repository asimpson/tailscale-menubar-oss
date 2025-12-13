//
//  MenuBarView.swift
//  tailscale-menubar
//

import SwiftUI

struct MenuBarMenu: View {
    @Bindable var tailscale: TailscaleService

    private static let adminURL = URL(string: "https://login.tailscale.com/admin")!

    var body: some View {
        if let status = tailscale.status {
            Group {
                if status.isConnected, let selfNode = status.selfNode, let ip = selfNode.primaryIP {
                    Button("This device: \(selfNode.displayName) (\(ip))") {
                        tailscale.copyIPToClipboard(ip)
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
                                        tailscale.copyIPToClipboard(ip)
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

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } else if let error = tailscale.error {
            Label("Error: \(error)", systemImage: "exclamationmark.triangle")

            Button("Retry") {
                Task { await tailscale.refreshStatus() }
            }
            .disabled(tailscale.isLoading)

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
}
