//
//  TailscaleModels.swift
//  tailscale-menubar
//

import Foundation

struct TailscaleStatus: Decodable {
    let backendState: String
    let selfNode: TailscalePeer?
    let peer: [String: TailscalePeer]?

    enum CodingKeys: String, CodingKey {
        case backendState = "BackendState"
        case selfNode = "Self"
        case peer = "Peer"
    }

    var isConnected: Bool {
        backendState == "Running"
    }

    var sortedPeers: [TailscalePeer] {
        let peers = peer.map { Array($0.values) } ?? []
        return peers.sorted { lhs, rhs in
            if lhs.online != rhs.online {
                return lhs.online
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    var exitNodes: [TailscalePeer] {
        sortedPeers.filter(\.exitNodeOption)
    }

    var currentExitNode: TailscalePeer? {
        peer?.values.first { $0.exitNode }
    }
}

struct TailscalePeer: Decodable, Identifiable {
    let id: String
    let hostName: String
    let dnsName: String
    let tailscaleIPs: [String]?
    let online: Bool
    let exitNode: Bool
    let exitNodeOption: Bool

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case hostName = "HostName"
        case dnsName = "DNSName"
        case tailscaleIPs = "TailscaleIPs"
        case online = "Online"
        case exitNode = "ExitNode"
        case exitNodeOption = "ExitNodeOption"
    }

    var displayName: String {
        dnsName.split(separator: ".", maxSplits: 1).first.map(String.init) ?? hostName
    }

    var primaryIP: String? {
        tailscaleIPs?.first
    }
}
