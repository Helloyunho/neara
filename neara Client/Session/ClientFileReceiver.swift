//
//  ClientFileReceiver.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import os

/// Receives files sent from the Mac into neara's folder in the Files app, where
/// they stay after the session. Unfinished files wait in a staging folder.
@MainActor @Observable final class ClientFileReceiver {
    // MARK: - Types

    enum Phase: Equatable {
        case receiving
        case done(URL)
        case failed
    }

    struct Item: Identifiable, Equatable {
        let id: UUID
        let name: String
        let size: UInt64
        var received: UInt64 = 0
        var phase: Phase = .receiving
    }

    private struct Transfer {
        let id: UUID
        let name: String
        let size: UInt64
        let partURL: URL
        let handle: FileHandle
        var received: UInt64 = 0
    }

    // MARK: - Private Properties

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let staging: URL
    @ObservationIgnored private let sendStatus: (FileStatus) -> Void
    @ObservationIgnored private var transfer: Transfer?

    // MARK: - Properties

    private(set) var items: [Item] = []

    // MARK: - Initialization

    init(
        directory: URL = .documentsDirectory,
        staging: URL = .temporaryDirectory.appending(
            path: "neara-received", directoryHint: .isDirectory),
        sendStatus: @escaping (FileStatus) -> Void
    ) {
        self.directory = directory
        self.staging = staging
        self.sendStatus = sendStatus

        // Left behind if the app was killed in the middle of a transfer.
        try? FileManager.default.removeItem(at: staging)
    }

    isolated deinit { close() }

    // MARK: - Private Methods

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }

        change(&items[index])
    }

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

            update(transfer.id) {
                $0.received = transfer.size
                $0.phase = .done(destination)
            }

            NearaLog.session.info(
                "File received from Mac: \(transfer.size, privacy: .public) bytes")

            return FileStatus(
                transferID: transfer.id, state: .completed, receivedBytes: transfer.size)
        } catch {
            try? FileManager.default.removeItem(at: transfer.partURL)
            update(transfer.id) { $0.phase = .failed }

            NearaLog.session.error(
                "Received file could not be saved: \(String(describing: error), privacy: .public)")

            return FileStatus(transferID: transfer.id, state: .failed)
        }
    }

    // MARK: - Methods

    func receive(_ offer: FileOffer) -> FileStatus {
        guard transfer == nil else { return FileStatus(transferID: offer.transferID, state: .busy) }

        guard let name = SafeFileName.sanitize(offer.name) else {
            return FileStatus(transferID: offer.transferID, state: .failed)
        }

        do {
            for folder in [directory, staging] {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
            }
        } catch { return FileStatus(transferID: offer.transferID, state: .failed) }

        let available =
            (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage).flatMap { UInt64(exactly: $0) } ?? 0

        guard offer.size <= available else {
            return FileStatus(transferID: offer.transferID, state: .tooLarge)
        }

        let partURL = staging.appendingPathComponent("\(offer.transferID.uuidString).neara-part")

        guard FileManager.default.createFile(atPath: partURL.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: partURL)
        else { return FileStatus(transferID: offer.transferID, state: .failed) }

        items.append(Item(id: offer.transferID, name: name, size: offer.size))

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
        update(current.id) { $0.received = end }

        if end == current.size { return finish(current) }

        return FileStatus(transferID: current.id, state: .progress, receivedBytes: end)
    }

    func cancel(_ id: UUID) {
        if let current = transfer, current.id == id {
            transfer = nil
            try? current.handle.close()
            try? FileManager.default.removeItem(at: current.partURL)
        }

        items.removeAll { $0.id == id }
    }

    /// Hides a finished file, which stays in the Files app, or stops one that
    /// is still arriving and tells the Mac to move on.
    func dismiss(_ id: UUID) {
        let isArriving = transfer?.id == id

        cancel(id)

        if isArriving { sendStatus(FileStatus(transferID: id, state: .failed)) }
    }

    func close() {
        if let id = transfer?.id { cancel(id) }

        items.removeAll()
    }
}
