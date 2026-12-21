//
//  FileTransferTest.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct FileTransferMessagesTest {
    @Test func chunkRoundTrips() throws {
        let chunk = FileChunk(transferID: UUID(), offset: 123_456_789, data: Data([1, 2, 3, 4]))

        #expect(FileChunk.deserialize(chunk.serialize()) == chunk)
    }

    @Test func malformedChunksAreRejected() {
        let id = UUID()
        let empty = FileChunk(transferID: id, offset: 0, data: Data())
        let huge = FileChunk(
            transferID: id, offset: 0, data: Data(count: FileTransferLimits.chunkSize + 1))

        #expect(FileChunk.deserialize(empty.serialize()) == nil)
        #expect(FileChunk.deserialize(huge.serialize()) == nil)
        #expect(FileChunk.deserialize(Data([1, 2, 3])) == nil)
    }

    @Test func offerValidation() throws {
        let offer = FileOffer(name: "report.pdf", size: 1024)

        #expect(try FileOffer.deserialize(offer.serialize()) == offer)

        #expect(throws: (any Error).self) { try FileOffer(name: "", size: 1).serialize() }
        #expect(throws: (any Error).self) {
            try FileOffer(name: "big", size: FileTransferLimits.maximumFileSize + 1).serialize()
        }
        #expect(throws: (any Error).self) {
            try FileOffer(name: String(repeating: "a", count: 300), size: 1).serialize()
        }
    }

    @Test func statusRoundTrips() throws {
        let status = FileStatus(transferID: UUID(), state: .progress, receivedBytes: 4096)

        #expect(try FileStatus.deserialize(status.serialize()) == status)
    }

    @Test func namesCannotEscapeTheFolder() {
        #expect(SafeFileName.sanitize("../../etc/passwd") == "_.._etc_passwd")
        #expect(SafeFileName.sanitize(".hidden") == "hidden")
        #expect(SafeFileName.sanitize("a/b\\c:d") == "a_b_c_d")
        #expect(SafeFileName.sanitize("   ") == nil)
        #expect(SafeFileName.sanitize("...") == nil)
        #expect(SafeFileName.sanitize("보고서.pdf") == "보고서.pdf")
        #expect(
            SafeFileName.sanitize(String(repeating: "a", count: 400))!.utf8.count
                <= SafeFileName.maximumByteCount)
    }
}

@Suite struct FileTransferPolicyTest {
    @Test func fileTransferIsKnownButNeverRequestedByDefault() throws {
        #expect(SessionCapabilities.known.contains(.fileTransfer))
        #expect(!SessionCapabilities.all.contains(.fileTransfer))
        try SessionCapabilities([.videoStreaming, .fileTransfer]).validate()
    }

    @Test func onlyTheIPadSendsFilesAndOnlyTheMacReportsStatus() throws {
        for type in [MessageType.fileOffer, .fileChunk, .fileCancel] {
            let policy = try #require(SessionMessagePolicy.policy(for: type))

            #expect(policy.senderRole == .client)
            #expect(policy.requiredCapability == .fileTransfer)
        }

        let status = try #require(SessionMessagePolicy.policy(for: .fileStatus))

        #expect(status.senderRole == .host)
        #expect(status.requiredCapability == .fileTransfer)
    }

    @Test func fileMessagesTravelOnTheControlLane() {
        for type in [
            MessageType.fileOffer, .fileStatus, .fileChunk, .fileCancel, .hostFileOffer,
            .clientFileStatus, .hostFileChunk, .hostFileCancel,
        ] {
            #expect(MessageLane(type) == .control)
        }
    }

    @Test func hostToClientFileMessagesEnforceDirection() throws {
        for type in [MessageType.hostFileOffer, .hostFileChunk, .hostFileCancel] {
            let policy = try #require(SessionMessagePolicy.policy(for: type))

            #expect(policy.senderRole == .host)
            #expect(policy.requiredCapability == .fileTransfer)
        }

        let status = try #require(SessionMessagePolicy.policy(for: .clientFileStatus))

        #expect(status.senderRole == .client)
        #expect(status.requiredCapability == .fileTransfer)
    }
}

@MainActor @Suite struct HostFileReceiverTest {
    private func makeReceiver() throws -> (HostFileReceiver, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        return (HostFileReceiver(directory: directory), directory)
    }

    private func files(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    @Test func receivesAFileInChunks() throws {
        let (receiver, directory) = try makeReceiver()
        let payload = Data((0..<100).map { UInt8($0) })
        let offer = FileOffer(name: "data.bin", size: UInt64(payload.count))

        #expect(receiver.receive(offer).state == .accepted)

        let first = receiver.receive(
            FileChunk(transferID: offer.transferID, offset: 0, data: payload.prefix(60)))

        #expect(first?.state == .progress)
        #expect(first?.receivedBytes == 60)

        let last = receiver.receive(
            FileChunk(transferID: offer.transferID, offset: 60, data: payload.suffix(40)))

        #expect(last?.state == .completed)
        #expect(try files(in: directory) == ["data.bin"])
        #expect(try Data(contentsOf: directory.appendingPathComponent("data.bin")) == payload)
    }

    @Test func existingFilesAreNeverOverwritten() throws {
        let (receiver, directory) = try makeReceiver()

        for _ in 0..<2 {
            let offer = FileOffer(name: "note.txt", size: 1)

            #expect(receiver.receive(offer).state == .accepted)
            #expect(
                receiver.receive(
                    FileChunk(transferID: offer.transferID, offset: 0, data: Data([65])))?.state
                    == .completed)
        }

        #expect(try files(in: directory) == ["note 2.txt", "note.txt"])
    }

    @Test func emptyFilesCompleteImmediately() throws {
        let (receiver, directory) = try makeReceiver()

        #expect(receiver.receive(FileOffer(name: "empty", size: 0)).state == .completed)
        #expect(try files(in: directory) == ["empty"])
    }

    @Test func oneFileAtATime() throws {
        let (receiver, _) = try makeReceiver()

        #expect(receiver.receive(FileOffer(name: "a", size: 10)).state == .accepted)
        #expect(receiver.receive(FileOffer(name: "b", size: 10)).state == .busy)
    }

    @Test func outOfOrderOrOversizedChunksFailAndLeaveNothing() throws {
        let (receiver, directory) = try makeReceiver()
        let offer = FileOffer(name: "x", size: 10)

        #expect(receiver.receive(offer).state == .accepted)
        #expect(
            receiver.receive(
                FileChunk(transferID: offer.transferID, offset: 5, data: Data([1])))?.state
                == .failed)
        #expect(try files(in: directory).isEmpty)
        #expect(!receiver.isReceiving)
    }

    @Test func cancelRemovesThePartialFile() throws {
        let (receiver, directory) = try makeReceiver()
        let offer = FileOffer(name: "x", size: 10)

        #expect(receiver.receive(offer).state == .accepted)
        #expect(
            receiver.receive(
                FileChunk(transferID: offer.transferID, offset: 0, data: Data([1, 2])))?.state
                == .progress)

        receiver.cancel(offer.transferID)

        #expect(try files(in: directory).isEmpty)
    }

    @Test func hostileNamesAreSanitized() throws {
        let (receiver, directory) = try makeReceiver()

        #expect(receiver.receive(FileOffer(name: "../../evil", size: 0)).state == .completed)
        #expect(try files(in: directory) == ["_.._evil"])
    }
}

@MainActor @Suite struct HostFileSenderTest {
    @Test func fileStoppedOnTheIPadLetsTheNextOneStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let urls = ["one.txt", "two.txt"].map(directory.appendingPathComponent)
        for url in urls { try Data("hello".utf8).write(to: url) }

        var sent: [MessageType] = []
        let sender = HostFileSender { type, _ in
            sent.append(type)
            return true
        }

        sender.add(urls)
        sender.handle(FileStatus(transferID: sender.items[0].id, state: .accepted))
        sender.handle(FileStatus(transferID: sender.items[0].id, state: .failed))

        #expect(sender.items[0].phase == .failed(.failed))
        #expect(sent == [.hostFileOffer, .hostFileChunk, .hostFileOffer])

        sender.handle(FileStatus(transferID: sender.items[1].id, state: .accepted))
        sender.handle(FileStatus(transferID: sender.items[1].id, state: .completed))

        #expect(sender.items[1].phase == .done)
    }
}
