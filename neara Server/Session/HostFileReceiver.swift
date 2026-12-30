//
//  HostFileReceiver.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import CoreServices
import Foundation
import os

/// Receives one file at a time from an iPad into the Downloads folder.
///
/// The bytes go to a hidden `.part` file that is renamed only when every
/// byte has arrived, so a dropped connection never leaves a half file
/// under a real name.
@MainActor final class HostFileReceiver {
    // MARK: - Types

    private struct Transfer {
        let id: UUID
        let name: String
        let size: UInt64
        let partURL: URL
        let handle: FileHandle
        var received: UInt64 = 0
    }

    // MARK: - Properties

    private let directory: URL
    private var transfer: Transfer?

    // MARK: - Initialization

    init(
        directory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    ) {
        self.directory = directory
    }

    isolated deinit { cancelAll() }

    // MARK: - Private Methods

    private func uniqueURL(for name: String) -> URL {
        let url = directory.appendingPathComponent(name)
        let manager = FileManager.default

        guard manager.fileExists(atPath: url.path) else { return url }

        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension

        for number in 2...10_000 {
            let candidate = directory.appendingPathComponent(
                ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")

            if !manager.fileExists(atPath: candidate.path) { return candidate }
        }

        return directory.appendingPathComponent("\(UUID().uuidString) \(name)")
    }

    private func finish(_ transfer: Transfer) -> FileStatus {
        self.transfer = nil

        do {
            try transfer.handle.close()

            let destination = uniqueURL(for: transfer.name)

            try FileManager.default.moveItem(at: transfer.partURL, to: destination)

            var quarantined = destination
            var values = URLResourceValues()

            values.quarantineProperties = [
                kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String
            ]
            try? quarantined.setResourceValues(values)

            NearaLog.session.info("File received: \(transfer.size, privacy: .public) bytes")

            return FileStatus(
                transferID: transfer.id, state: .completed, receivedBytes: transfer.size)
        } catch {
            try? FileManager.default.removeItem(at: transfer.partURL)

            NearaLog.session.error(
                "File could not be saved: \(String(describing: error), privacy: .public)")

            return FileStatus(transferID: transfer.id, state: .failed)
        }
    }

    // MARK: - Methods

    var isReceiving: Bool { transfer != nil }

    func receive(_ offer: FileOffer) -> FileStatus {
        guard transfer == nil else { return FileStatus(transferID: offer.transferID, state: .busy) }

        guard let name = SafeFileName.sanitize(offer.name) else {
            return FileStatus(transferID: offer.transferID, state: .failed)
        }

        let available =
            (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage).flatMap { UInt64(exactly: $0) } ?? 0

        guard offer.size <= available else {
            return FileStatus(transferID: offer.transferID, state: .tooLarge)
        }

        let partURL = directory.appendingPathComponent(".\(offer.transferID.uuidString).neara-part")

        guard FileManager.default.createFile(atPath: partURL.path, contents: nil) else {
            return FileStatus(transferID: offer.transferID, state: .failed)
        }

        guard let handle = try? FileHandle(forWritingTo: partURL) else {
            try? FileManager.default.removeItem(at: partURL)
            return FileStatus(transferID: offer.transferID, state: .failed)
        }

        let started = Transfer(
            id: offer.transferID, name: name, size: offer.size, partURL: partURL, handle: handle)

        if offer.size == 0 { return finish(started) }

        transfer = started

        return FileStatus(transferID: offer.transferID, state: .accepted)
    }

    func receive(_ chunk: FileChunk) -> FileStatus? {
        guard var current = transfer, current.id == chunk.transferID else { return nil }

        let end = current.received + UInt64(chunk.data.count)

        guard chunk.offset == current.received, end <= current.size else {
            cancel(chunk.transferID)
            return FileStatus(transferID: chunk.transferID, state: .failed)
        }

        do { try current.handle.write(contentsOf: chunk.data) } catch {
            cancel(chunk.transferID)
            return FileStatus(transferID: chunk.transferID, state: .failed)
        }

        current.received = end
        transfer = current

        if end == current.size { return finish(current) }

        return FileStatus(transferID: current.id, state: .progress, receivedBytes: end)
    }

    func cancel(_ id: UUID) {
        guard let current = transfer, current.id == id else { return }

        transfer = nil
        try? current.handle.close()
        try? FileManager.default.removeItem(at: current.partURL)
    }

    /// Drops whatever is arriving, as when the session ends.
    func cancelAll() { if let id = transfer?.id { cancel(id) } }
}
