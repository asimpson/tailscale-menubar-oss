//
//  TailscaleModels.swift
//  tailscale-menubar
//

import Foundation

struct TailscaleStatus: Decodable, Equatable {
    let backendState: String
    let selfNode: TailscalePeer?
    let peer: [String: TailscalePeer]?
    let currentTailnet: TailscaleCurrentTailnet?
    let magicDNSSuffix: String?

    enum CodingKeys: String, CodingKey {
        case backendState = "BackendState"
        case selfNode = "Self"
        case peer = "Peer"
        case currentTailnet = "CurrentTailnet"
        case magicDNSSuffix = "MagicDNSSuffix"
    }

    var isConnected: Bool {
        backendState == "Running"
    }

    private var peers: [TailscalePeer] {
        peer.map { Array($0.values) } ?? []
    }

    var sortedPeers: [TailscalePeer] {
        peers.sorted { lhs, rhs in
            if lhs.online != rhs.online {
                return lhs.online
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    var exitNodes: [TailscalePeer] {
        sortedPeers.filter(\.exitNodeOption)
    }

    var onlineServices: [TailnetService] {
        guard let selfNode, let services = selfNode.capabilities?.services, !services.isEmpty else { return [] }

        // A service can stay visible after its hosts go offline. Match its exact IP routes.
        let routes = Set(([selfNode] + peers).filter(\.online).flatMap { $0.allowedIPs ?? [] })
        return services.filter { service in
            service.addresses.contains { ip in
                routes.contains(ip.contains(":") ? "\(ip)/128" : "\(ip)/32")
            }
        }
    }

    var currentExitNode: TailscalePeer? {
        peer?.values.first { $0.exitNode }
    }
}

struct TailscaleCurrentTailnet: Decodable, Equatable {
    let name: String?
    let magicDNSSuffix: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case magicDNSSuffix = "MagicDNSSuffix"
    }
}

struct TailscaleTailnet: Identifiable, Equatable {
    let id: String
    let name: String
    let account: String
    let isActive: Bool

    var displayName: String {
        name.caseInsensitiveCompare(account) == .orderedSame ? name : "\(name) (\(account))"
    }

    static func parseList(_ output: String) -> [TailscaleTailnet] {
        output.split(whereSeparator: { $0.isNewline }).compactMap { line in
            var columns = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !columns.isEmpty else {
                return nil
            }

            let activeMarkers = Set(["*", "active", "(active)", "current", "(current)"])
            var isActive = columns.contains { activeMarkers.contains($0.lowercased()) }
            columns.removeAll { activeMarkers.contains($0.lowercased()) }

            if let first = columns.first, first.hasPrefix("*") {
                columns[0].removeFirst()
                isActive = true
            }
            if let last = columns.last, last.hasSuffix("*") {
                let lastIndex = columns.index(before: columns.endIndex)
                columns[lastIndex].removeLast()
                isActive = true
            }

            guard columns.count >= 3,
                  columns[0].caseInsensitiveCompare("ID") != .orderedSame,
                  !columns[0].isEmpty else {
                return nil
            }

            return TailscaleTailnet(
                id: columns[0],
                name: columns[1],
                account: columns.dropFirst(2).joined(separator: " "),
                isActive: isActive
            )
        }
    }
}

struct TailscalePeer: Decodable, Identifiable, Equatable {
    let id: String
    let hostName: String
    let dnsName: String
    let tailscaleIPs: [String]?
    let allowedIPs: [String]?
    let capabilities: TailscaleCapabilities?
    let online: Bool
    let exitNode: Bool
    let exitNodeOption: Bool

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case hostName = "HostName"
        case dnsName = "DNSName"
        case tailscaleIPs = "TailscaleIPs"
        case allowedIPs = "AllowedIPs"
        case capabilities = "CapMap"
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

struct TailscaleCapabilities: Decodable, Equatable {
    let services: [TailnetService]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        services = container.allKeys.filter { $0.stringValue.hasPrefix("services/") }.flatMap { key in
            (try? container.decode([TailnetService].self, forKey: key)) ?? []
        }.sorted { $0.shortName.localizedCaseInsensitiveCompare($1.shortName) == .orderedAscending }
    }
}

struct TailnetService: Decodable, Equatable {
    let name: String
    let addresses: [String]

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case addresses = "Addrs"
    }

    var shortName: String {
        name.hasPrefix("svc:") ? String(name.dropFirst(4)) : name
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
