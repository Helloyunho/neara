//
//  HostDiscovery.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import Network
import Observation
import os

struct DiscoveredHost: Identifiable, Equatable, Sendable {
    let endpoint: NWEndpoint
    let name: String
    let txt: NearaServiceTXT
    let wiredInterface: NWInterface?

    var id: String { "\(name)::\(txt.fingerprintPrefixHex)" }

    var fingerprintPrefixHex: String { txt.fingerprintPrefixHex }

    var doorbellPort: UInt16? { txt.doorbellPort }

    var isWired: Bool { wiredInterface != nil }
}

@MainActor @Observable final class HostDiscovery {
    // MARK: - Private Properties

    @ObservationIgnored private let queue = DispatchQueue(label: "neara.bonjour.discovery")
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var generation: UUID?

    // MARK: - Private Methods

    private nonisolated static func preferredWiredInterface(from interfaces: [NWInterface])
        -> NWInterface?
    {
        if let ethernet = interfaces.first(where: { $0.type == .wiredEthernet }) {
            return ethernet
        }
        return interfaces.first(where: { $0.type == .other && $0.name.hasPrefix("en") })
    }

    private func applyBrowseResults(
        _ rawEntries: [(NWEndpoint, String, [String: String], NWInterface?)]
    ) {
        var hosts: [DiscoveredHost] = []

        for (endpoint, name, dictionary, wiredInterface) in rawEntries {
            guard let txt = NearaServiceTXT(dictionary: dictionary) else { continue }

            hosts.append(
                DiscoveredHost(
                    endpoint: endpoint, name: name, txt: txt, wiredInterface: wiredInterface))
        }

        hosts.sort { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }

            return lhs.fingerprintPrefixHex < rhs.fingerprintPrefixHex
        }

        discoveredHosts = hosts
        onHostsChanged?()
    }

    // MARK: - Types

    struct UnpairedHost: Identifiable, Equatable, Sendable {
        let host: DiscoveredHost
        let doorbellPort: UInt16?

        var id: String { host.id }

        var name: String { host.name }

        var endpoint: NWEndpoint { host.endpoint }

        var fingerprintPrefixHex: String { host.fingerprintPrefixHex }
    }

    // MARK: - Properties

    private(set) var discoveredHosts: [DiscoveredHost] = []
    private(set) var isRunning = false

    @ObservationIgnored var onHostsChanged: (@MainActor () -> Void)?

    // MARK: - Methods

    func start() {
        guard browser == nil else { return }

        let currentGeneration = UUID()
        generation = currentGeneration

        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: NearaServiceTXT.serviceType, domain: nil)

        let browserParams = NWParameters.udp
        browserParams.includePeerToPeer = true
        let newBrowser = NWBrowser(for: descriptor, using: browserParams)

        newBrowser.stateUpdateHandler = { [weak self] state in
            let isReady: Bool
            let failureDescription: String?

            switch state {
            case .ready:
                isReady = true
                failureDescription = nil

            case .failed(let error):
                isReady = false
                failureDescription = String(describing: error)

            default:
                isReady = false
                failureDescription = nil
            }

            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }

                if isReady {
                    NearaLog.network.info("Bonjour browser ready")
                } else if let failureDescription {
                    NearaLog.network.error(
                        "Bonjour browser failed: \(failureDescription, privacy: .public)")
                    self.stop()
                }
            }
        }

        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in

            var rawEntries: [(NWEndpoint, String, [String: String], NWInterface?)] = []

            for result in results {
                guard
                    case .service(name: let name, type: _, domain: _, interface: _) = result
                        .endpoint, case .bonjour(let txtRecord) = result.metadata
                else { continue }

                let wired = Self.preferredWiredInterface(from: result.interfaces)
                let interfaceSummary = result.interfaces.map { "\($0.name)(\($0.type))" }.joined(
                    separator: ", ")
                NearaLog.network.info(
                    "Bonjour: \(name, privacy: .public) interfaces=[\(interfaceSummary, privacy: .public)] wired=\(wired?.name ?? "none", privacy: .public)"
                )

                rawEntries.append((result.endpoint, name, txtRecord.dictionary, wired))
            }

            let entries = rawEntries

            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }

                self.applyBrowseResults(entries)
            }
        }

        browser = newBrowser
        isRunning = true

        newBrowser.start(queue: queue)
    }

    func stop() {
        generation = nil

        let oldBrowser = browser
        browser = nil
        isRunning = false

        oldBrowser?.stateUpdateHandler = nil
        oldBrowser?.browseResultsChangedHandler = nil
        oldBrowser?.cancel()

        discoveredHosts = []
    }

    func matchingHost(forFingerprint fingerprint: Data) -> DiscoveredHost? {
        discoveredHosts.first { host in host.txt.matches(fingerprint: fingerprint) }
    }

    func unpairedHosts(excluding directory: TrustedDeviceDirectory) -> [UnpairedHost] {
        discoveredHosts.compactMap { host in
            let isTrusted = directory.devices.contains { device in
                host.txt.matches(fingerprint: device.fingerprint)
            }

            guard !isTrusted else { return nil }

            return UnpairedHost(host: host, doorbellPort: host.doorbellPort)
        }
    }
}
