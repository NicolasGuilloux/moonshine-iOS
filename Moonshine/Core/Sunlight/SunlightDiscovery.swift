//
//  SunlightDiscovery.swift
//  Moonshine
//
//  Finds Sunlight servers on the LAN: Bonjour `_moonshine._tcp`, TXT
//  records `id`, `fp`, `api`, `version`, `stores` and `sunshine_id`. The
//  last one is Sunshine's unique id, the uuid Moonlight knows the PC by,
//  so a companion is matched to a paired PC even when the addresses
//  differ.
//

import Foundation
import Network

struct DiscoveredCompanion: Equatable, Identifiable {
    /// Bonjour instance name: the PC's name.
    var name: String
    var serverID: String?
    var fingerprint: String?
    var apiVersion: Int?
    var version: String?
    var stores: [String]
    var sunshineID: String?
    /// Filled once the service is resolved.
    var endpoint: SunlightEndpoint?

    var id: String { serverID ?? name }

    static let serviceType = "_moonshine._tcp"

    init(name: String, txt: [String: String], endpoint: SunlightEndpoint? = nil) {
        func value(_ key: String) -> String? {
            let v = txt[key]?.trimmingCharacters(in: .whitespaces)
            return (v?.isEmpty ?? true) ? nil : v
        }
        self.name = name
        serverID = value("id")
        fingerprint = normalizedFingerprint(value("fp"))
        apiVersion = value("api").flatMap { Int($0) }
        version = value("version")
        stores = (value("stores") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        sunshineID = value("sunshine_id")
        self.endpoint = endpoint
    }
}

/// Browses `_moonshine._tcp` and resolves each service to an address.
final class SunlightBrowser {
    /// Called on the main queue with every companion currently seen.
    var onChange: (([DiscoveredCompanion]) -> Void)?

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "moonshine.sunlight.browser")
    private var found: [String: DiscoveredCompanion] = [:]   // by Bonjour name
    private var resolving: [String: NWConnection] = [:]

    func start() {
        queue.async { [weak self] in
            guard let self, self.browser == nil else { return }
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: DiscoveredCompanion.serviceType, domain: nil),
                                    using: NWParameters())
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.update(results)
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    // Restart later: the local network permission may have
                    // been granted meanwhile.
                    self?.queue.asyncAfter(deadline: .now() + 10) {
                        self?.browser?.cancel()
                        self?.browser = nil
                        self?.start()
                    }
                }
            }
            self.browser = browser
            browser.start(queue: self.queue)
        }
    }

    func stop() {
        queue.async {
            self.browser?.cancel()
            self.browser = nil
            self.resolving.values.forEach { $0.cancel() }
            self.resolving.removeAll()
        }
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var seen = Set<String>()
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            seen.insert(name)
            var txt: [String: String] = [:]
            if case .bonjour(let record) = result.metadata { txt = record.dictionary }
            var companion = DiscoveredCompanion(name: name, txt: txt)
            companion.endpoint = found[name]?.endpoint
            found[name] = companion
            if companion.endpoint == nil { resolve(name: name, endpoint: result.endpoint) }
        }
        for name in found.keys where !seen.contains(name) {
            found[name] = nil
            resolving[name]?.cancel()
            resolving[name] = nil
        }
        publish()
    }

    private func publish() {
        let list = found.values.sorted { $0.name < $1.name }
        DispatchQueue.main.async { self.onChange?(list) }
    }

    /// Connects once to learn the service's address (IPv4 first), then
    /// closes the connection.
    private func resolve(name: String, endpoint: NWEndpoint, ipv4Only: Bool = true) {
        guard resolving[name] == nil else { return }
        let parameters = NWParameters.tcp
        if ipv4Only, let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        resolving[name] = connection
        var finished = false
        func finish(_ result: SunlightEndpoint?) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            resolving[name] = nil
            if let result, found[name] != nil {
                found[name]?.endpoint = result
                publish()
            } else if result == nil, ipv4Only {
                resolve(name: name, endpoint: endpoint, ipv4Only: false)
            }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint {
                    finish(SunlightEndpoint(host: Self.string(host), port: Int(port.rawValue)))
                } else {
                    finish(nil)
                }
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 6) { finish(nil) }
    }

    static func string(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address):
            // Drop the interface scope ("%en0"): URLs do not take it.
            return "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        case .name(let name, _): return name
        @unknown default: return "\(host)"
        }
    }
}
