//
//  MicrophoneDriverInstaller.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Observation
import os

/// Installs and removes the "neara Microphone" Audio Server plug-in.
///
/// Plug-ins load from `/Library/Audio/Plug-Ins/HAL`, which only root can
/// write, so changes go through the system's administrator prompt, and
/// `coreaudiod` is restarted afterwards to pick the plug-in up.
@MainActor @Observable final class MicrophoneDriverInstaller {
    // MARK: - Types

    enum Status: Equatable {
        case notInstalled
        /// Installed, but not the version shipped in this app.
        case outdated
        case installed
        /// This build of the app carries no driver to install.
        case unavailable
    }

    enum InstallError: Error, Equatable {
        case driverMissingFromApp
        case cancelled
        case failed(String)
    }

    // MARK: - Private Methods

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func executableURL(of bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent("Contents/MacOS/neara Microphone")
    }

    nonisolated private static func runAsAdministrator(_ command: String) throws {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        var errorInfo: NSDictionary?
        let script = NSAppleScript(
            source: "do shell script \"\(escaped)\" with administrator privileges")

        script?.executeAndReturnError(&errorInfo)

        guard let errorInfo else { return }

        // -128 is "User canceled".
        if (errorInfo[NSAppleScript.errorNumber] as? Int) == -128 { throw InstallError.cancelled }

        throw InstallError.failed(
            (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Unknown error")
    }

    // MARK: - Properties

    private(set) var status: Status = .notInstalled
    private(set) var isWorking = false

    // MARK: - Initialization

    init() { refresh() }

    // MARK: - Methods

    func refresh() {
        let fileManager = FileManager.default
        let installed = MicrophoneDriverProtocol.installedURL

        guard let embedded = MicrophoneDriverProtocol.embeddedURL,
            fileManager.fileExists(atPath: embedded.path)
        else {
            status = fileManager.fileExists(atPath: installed.path) ? .installed : .unavailable
            return
        }

        guard fileManager.fileExists(atPath: installed.path) else {
            status = .notInstalled
            return
        }

        let sameBinary = fileManager.contentsEqual(
            atPath: Self.executableURL(of: installed).path,
            andPath: Self.executableURL(of: embedded).path)
        let sameInfo = fileManager.contentsEqual(
            atPath: installed.appendingPathComponent("Contents/Info.plist").path,
            andPath: embedded.appendingPathComponent("Contents/Info.plist").path)

        status = sameBinary && sameInfo ? .installed : .outdated
    }

    func install() async throws {
        guard let embedded = MicrophoneDriverProtocol.embeddedURL,
            FileManager.default.fileExists(atPath: embedded.path)
        else { throw InstallError.driverMissingFromApp }

        let destination = MicrophoneDriverProtocol.installedURL
        let directory = MicrophoneDriverProtocol.installDirectory

        // Replace the whole bundle, then restart coreaudiod, which relaunches on its own.
        let command = [
            "/bin/mkdir -p \(Self.quoted(directory.path))",
            "/bin/rm -rf \(Self.quoted(destination.path))",
            "/bin/cp -R \(Self.quoted(embedded.path)) \(Self.quoted(destination.path))",
            "/usr/sbin/chown -R root:wheel \(Self.quoted(destination.path))",
            "/usr/bin/killall coreaudiod || true",
        ].joined(separator: " && ")

        try await perform(command)
    }

    func uninstall() async throws {
        let destination = MicrophoneDriverProtocol.installedURL

        try await perform(
            "/bin/rm -rf \(Self.quoted(destination.path)) && /usr/bin/killall coreaudiod || true")
    }

    private func perform(_ command: String) async throws {
        guard !isWorking else { return }

        isWorking = true
        defer {
            isWorking = false
            refresh()
        }

        // The administrator prompt blocks until the user answers.
        try await Task.detached { try Self.runAsAdministrator(command) }.value

        NearaLog.audio.info("Microphone driver changed")
    }
}
