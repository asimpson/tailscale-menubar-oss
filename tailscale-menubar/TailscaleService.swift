//
//  TailscaleService.swift
//  tailscale-menubar
//

import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class TailscaleService {
    var status: TailscaleStatus?
    var tailnets: [TailscaleTailnet] = []
    var availableUpdate: TailscaleAvailableUpdate?
    var isLoading = false
    var isRefreshingTailnets = false
    var error: String?
    var tailnetError: String?

    private static let refreshInterval: TimeInterval = 5
    private static let updateCheckInterval: TimeInterval = 60 * 60 * 6
    private static let updateRetryInterval: TimeInterval = 60
    private var refreshTimer: Timer?
    private var updateTimer: Timer?
    private var updateRetryTimer: Timer?
    private let tailscalePath: String

    init() {
        tailscalePath = Self.findTailscalePath()
        Task { await refreshStatus() }
        Task { await refreshTailnets() }
        Task { await refreshAvailableUpdate() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            Task { await self?.refreshStatus() }
        }
        refreshTimer?.tolerance = Self.refreshInterval * 0.2

        updateTimer = Timer.scheduledTimer(withTimeInterval: Self.updateCheckInterval, repeats: true) { [weak self] _ in
            Task { await self?.refreshAvailableUpdate() }
        }
        updateTimer?.tolerance = Self.updateCheckInterval * 0.2
    }

    func setConnected(_ isConnected: Bool) async throws {
        try await perform([isConnected ? "up" : "down"])
    }

    func setExitNode(_ peer: TailscalePeer?) async throws {
        try await perform(["set", "--exit-node=\(peer?.dnsName ?? "")"])
    }

    func switchTailnet(_ tailnet: TailscaleTailnet) async throws {
        guard !isCurrentTailnet(tailnet) else {
            return
        }

        try await perform(["switch", tailnet.id])
        await refreshTailnets()
    }

    func isCurrentTailnet(_ tailnet: TailscaleTailnet) -> Bool {
        if tailnets.contains(where: \.isActive) {
            return tailnet.isActive
        }

        let currentNames = [
            status?.currentTailnet?.name,
            status?.currentTailnet?.magicDNSSuffix,
            status?.magicDNSSuffix
        ].compactMap { $0?.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }

        return currentNames.contains {
            $0.caseInsensitiveCompare(tailnet.name.trimmingCharacters(in: CharacterSet(charactersIn: "."))) == .orderedSame
        }
    }

    func refreshStatus() async {
        do {
            let output = try await runCommand(["status", "--json"])
            status = try JSONDecoder().decode(TailscaleStatus.self, from: Data(output.utf8))
            error = nil
        } catch {
            status = nil
            if error is DecodingError {
                self.error = "Failed to parse status: \(error.localizedDescription)"
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    func refreshTailnets() async {
        guard !isRefreshingTailnets else {
            return
        }

        isRefreshingTailnets = true
        defer { isRefreshingTailnets = false }

        do {
            let output = try await runCommand(["switch", "--list"])
            tailnets = TailscaleTailnet.parseList(output)
            tailnetError = nil
        } catch {
            tailnetError = error.localizedDescription
        }
    }

    func refreshAvailableUpdate() async {
        do {
            let output = try await runCommand(["version", "--json", "--upstream"])
            let versionInfo = try JSONDecoder().decode(TailscaleVersionInfo.self, from: Data(output.utf8))
            cancelUpdateRetry()
            availableUpdate = Self.makeAvailableUpdate(from: versionInfo)
        } catch {
            availableUpdate = nil
            scheduleUpdateRetry()
        }
    }

    func copyToClipboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    /// Runs a command that changes state, refreshes status either way, and rethrows a failure for the UI to report.
    private func perform(_ arguments: [String]) async throws {
        isLoading = true
        defer { isLoading = false }

        do {
            _ = try await runCommand(arguments)
        } catch {
            await refreshStatus()
            throw error
        }
        await refreshStatus()
    }

    private func runCommand(_ arguments: [String]) async throws -> String {
        try await Self.runCommand(path: tailscalePath, arguments: arguments)
    }

    private nonisolated static func runCommand(path: String, arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let (executableURL, resolvedArguments) = resolveExecutable(path: path, arguments: arguments)
                let process = Process()
                let stdout = Pipe()
                let stderr = Pipe()

                process.executableURL = executableURL
                process.arguments = resolvedArguments
                // Separate pipes so CLI warnings on stderr never end up in the JSON we decode.
                process.standardOutput = stdout
                process.standardError = stderr

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                // Read stdout first: status JSON can outgrow the pipe buffer, stderr is a few lines.
                let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let errorOutput = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                process.waitUntilExit()

                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    let message = [errorOutput, output].first { !$0.isEmpty } ?? "Command failed"
                    let error = NSError(
                        domain: "TailscaleService",
                        code: Int(process.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func findTailscalePath() -> String {
        let paths = [
            "/usr/local/bin/tailscale",
            "/opt/homebrew/bin/tailscale",
            "/usr/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        ]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "tailscale"
    }

    private nonisolated static func resolveExecutable(path: String, arguments: [String]) -> (URL, [String]) {
        if path.hasPrefix("/") {
            return (URL(fileURLWithPath: path), arguments)
        }
        return (URL(fileURLWithPath: "/usr/bin/env"), [path] + arguments)
    }

    private func scheduleUpdateRetry() {
        guard updateRetryTimer == nil else {
            return
        }

        updateRetryTimer = Timer.scheduledTimer(withTimeInterval: Self.updateRetryInterval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateRetryTimer = nil
                await self?.refreshAvailableUpdate()
            }
        }
        updateRetryTimer?.tolerance = Self.updateRetryInterval * 0.2
    }

    private func cancelUpdateRetry() {
        updateRetryTimer?.invalidate()
        updateRetryTimer = nil
    }

    private static func makeAvailableUpdate(from versionInfo: TailscaleVersionInfo) -> TailscaleAvailableUpdate? {
        guard let upstreamVersion = versionInfo.upstream,
              let installedVersion = SemanticVersion(versionInfo.majorMinorPatch),
              let latestVersion = SemanticVersion(upstreamVersion),
              installedVersion < latestVersion else {
            return nil
        }

        return TailscaleAvailableUpdate(
            installedVersion: versionInfo.majorMinorPatch,
            latestVersion: upstreamVersion
        )
    }
}
