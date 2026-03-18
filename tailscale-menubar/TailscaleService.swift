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
    var availableUpdate: TailscaleAvailableUpdate?
    var isLoading = false
    var error: String?

    private static let refreshInterval: TimeInterval = 5
    private static let updateCheckInterval: TimeInterval = 60 * 60 * 6
    private var refreshTimer: Timer?
    private var updateTimer: Timer?
    private let tailscalePath: String

    init() {
        tailscalePath = Self.findTailscalePath()
        Task {
            await refreshStatus()
            await refreshAvailableUpdate()
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            Task { await self?.refreshStatus() }
        }
        refreshTimer?.tolerance = Self.refreshInterval * 0.2

        updateTimer = Timer.scheduledTimer(withTimeInterval: Self.updateCheckInterval, repeats: true) { [weak self] _ in
            Task { await self?.refreshAvailableUpdate() }
        }
        updateTimer?.tolerance = Self.updateCheckInterval * 0.2
    }

    func setConnected(_ isConnected: Bool) async {
        await perform([isConnected ? "up" : "down"])
    }

    func setExitNode(_ peer: TailscalePeer?) async {
        await perform(["set", "--exit-node=\(peer?.dnsName ?? "")"])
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

    func refreshAvailableUpdate() async {
        do {
            let output = try await runCommand(["version", "--json", "--upstream"])
            let versionInfo = try JSONDecoder().decode(TailscaleVersionInfo.self, from: Data(output.utf8))
            availableUpdate = Self.makeAvailableUpdate(from: versionInfo)
        } catch {
            availableUpdate = nil
        }
    }

    func copyToClipboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    private func perform(_ arguments: [String]) async {
        isLoading = true
        defer { isLoading = false }

        let commandError: String?
        do {
            _ = try await runCommand(arguments)
            commandError = nil
        } catch {
            commandError = error.localizedDescription
        }

        await refreshStatus()
        if let commandError {
            error = commandError
        }
    }

    private func runCommand(_ arguments: [String]) async throws -> String {
        try await Self.runCommand(path: tailscalePath, arguments: arguments)
    }

    private nonisolated static func runCommand(path: String, arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let (executableURL, resolvedArguments) = resolveExecutable(path: path, arguments: arguments)
                let process = Process()
                let pipe = Pipe()

                process.executableURL = executableURL
                process.arguments = resolvedArguments
                process.standardOutput = pipe
                process.standardError = pipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    let error = NSError(
                        domain: "TailscaleService",
                        code: Int(process.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: output.isEmpty ? "Command failed" : output]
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
