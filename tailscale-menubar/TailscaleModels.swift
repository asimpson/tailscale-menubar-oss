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

struct TailscaleVersionInfo: Decodable {
    let majorMinorPatch: String
    let upstream: String?

    enum CodingKeys: String, CodingKey {
        case majorMinorPatch
        case upstream
    }
}

struct TailscaleAvailableUpdate: Equatable {
    let installedVersion: String
    let latestVersion: String

    var installCommand: String {
        "go install tailscale.com/cmd/tailscale{,d}@v\(latestVersion)"
    }

    var releaseNotesURL: URL {
        URL(string: "https://github.com/tailscale/tailscale/releases/tag/v\(latestVersion)")!
    }
}

struct SemanticVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        let coreVersion = normalized.split(separator: "-", maxSplits: 1).first.map(String.init) ?? normalized
        let components = coreVersion.split(separator: ".")

        guard components.count == 3,
              let major = Int(components[0]),
              let minor = Int(components[1]),
              let patch = Int(components[2]) else {
            return nil
        }

        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major {
            return lhs.major < rhs.major
        }
        if lhs.minor != rhs.minor {
            return lhs.minor < rhs.minor
        }
        return lhs.patch < rhs.patch
    }
}
