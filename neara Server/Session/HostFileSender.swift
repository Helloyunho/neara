//
//  HostFileSender.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation

/// Sends files from the Mac to a connected iPad one after another while the
/// session holds `.fileTransfer`.
@MainActor @Observable final class HostFileSender {
    // MARK: - Types

    enum Phase: Equatable {
        case waiting
        case sending
        case done
        case failed(Failure)
    }

    enum Failure: Equatable {
        case unreadable
        case tooLarge
        case busy
        case failed
    }

    struct Item: Identifiable, Equatable {
        let id: UUID
        let name: String
        let size: UInt64
        var acknowledged: UInt64 = 0
        var phase: Phase = .waiting

        var isFinished: Bool {
            switch phase {
            case .done, .failed: return true
            case .waiting, .sending: return false
            }
        }
    }

    private struct Source {
        let handle: FileHandle
        var nextOffset: UInt64 = 0
    }

    // MARK: - Private Properties

    @ObservationIgnored private let transmit: (MessageType, Data) -> Bool
    @ObservationIgnored private var sources: [UUID: Source] = [:]
    @ObservationIgnored private var queue: [(id: UUID, url: URL)] = []
    @ObservationIgnored private var activeID: UUID?

    // MARK: - Properties

    private(set) var items: [Item] = []

    var hasFinishedItems: Bool { items.contains(where: \.isFinished) }

    // MARK: - Initialization

    init(transmit: @escaping (MessageType, Data) -> Bool) { self.transmit = transmit }

    // MARK: - Private Methods

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }

        change(&items[index])
    }

    private func finish(_ id: UUID, as phase: Phase) {
        update(id) { $0.phase = phase }

        if let source = sources.removeValue(forKey: id) { try? source.handle.close() }

        if activeID == id { activeID = nil }

        startNext()
    }

    private func startNext() {
        guard activeID == nil, !queue.isEmpty else { return }

        let next = queue.removeFirst()

        guard let item = items.first(where: { $0.id == next.id }) else { return startNext() }

        guard let handle = try? FileHandle(forReadingFrom: next.url) else {
            update(next.id) { $0.phase = .failed(.unreadable) }
            return startNext()
        }

        sources[next.id] = Source(handle: handle)
        activeID = next.id

        let offer = FileOffer(transferID: next.id, name: item.name, size: item.size)

        guard let payload = try? offer.serialize(), transmit(.hostFileOffer, payload) else {
            return finish(next.id, as: .failed(.failed))
        }
    }

    private func pump(_ id: UUID) {
        guard id == activeID, var source = sources[id],
            let item = items.first(where: { $0.id == id })
        else { return }

        while source.nextOffset < item.size,
            source.nextOffset - item.acknowledged < UInt64(FileTransferLimits.windowSize)
        {
            let length = min(UInt64(FileTransferLimits.chunkSize), item.size - source.nextOffset)

            guard let data = try? source.handle.read(upToCount: Int(length)), !data.isEmpty else {
                return fail(id, sending: .failed)
            }

            let chunk = FileChunk(transferID: id, offset: source.nextOffset, data: data)

            guard transmit(.hostFileChunk, chunk.serialize()) else {
                return fail(id, sending: .failed)
            }

            source.nextOffset += UInt64(data.count)
        }

        sources[id] = source
    }

    private func fail(_ id: UUID, sending failure: Failure) {
        if let payload = try? FileCancel(transferID: id).serialize() {
            _ = transmit(.hostFileCancel, payload)
        }

        finish(id, as: .failed(failure))
    }

    // MARK: - Methods

    func add(_ urls: [URL]) {
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            let id = UUID()

            guard values?.isRegularFile == true,
                let size = values?.fileSize.flatMap({ UInt64(exactly: $0) })
            else {
                items.append(
                    Item(
                        id: id, name: url.lastPathComponent, size: 0, phase: .failed(.unreadable)))
                continue
            }

            guard size <= FileTransferLimits.maximumFileSize else {
                items.append(
                    Item(
                        id: id, name: url.lastPathComponent, size: size, phase: .failed(.tooLarge)))
                continue
            }

            items.append(Item(id: id, name: url.lastPathComponent, size: size))
            queue.append((id, url))
        }

        startNext()
    }

    func handle(_ status: FileStatus) {
        guard status.transferID == activeID else { return }

        switch status.state {
        case .accepted:
            update(status.transferID) { $0.phase = .sending }
            pump(status.transferID)

        case .progress:
            update(status.transferID) { $0.acknowledged = status.receivedBytes }
            pump(status.transferID)

        case .completed:
            update(status.transferID) { $0.acknowledged = $0.size }
            finish(status.transferID, as: .done)

        case .busy: finish(status.transferID, as: .failed(.busy))

        case .tooLarge: finish(status.transferID, as: .failed(.tooLarge))

        case .failed: finish(status.transferID, as: .failed(.failed))
        }
    }

    func cancel(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), !item.isFinished else { return }

        if id == activeID {
            fail(id, sending: .failed)
        } else if let index = queue.firstIndex(where: { $0.id == id }) {
            queue.remove(at: index)
        }

        items.removeAll { $0.id == id }
    }

    func dismissFinished() { items.removeAll(where: \.isFinished) }

    func close() {
        queue.removeAll()

        if let activeID { fail(activeID, sending: .failed) }

        items.removeAll()
    }
}
