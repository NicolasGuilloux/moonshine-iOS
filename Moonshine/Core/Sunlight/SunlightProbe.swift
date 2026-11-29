//
//  SunlightProbe.swift
//  Moonshine
//
//  Finds Sunlight without Bonjour: asks `/v1/info` on Sunlight's port at
//  every address Moonlight knows for a paired Sunshine host (mDNS can be
//  filtered, or answer over IPv6 only). Sunlight serves Sunshine's own
//  certificate, so a companion whose fingerprint is the certificate pinned
//  for that host is that very PC. Kept apart from the app so it can be
//  tested.
//

import Foundation

/// What the probe needs to know about a Sunshine host.
struct SunlightProbeHost: Equatable {
    var uuid: String
    var paired: Bool
    /// The certificate Moonlight pinned when it paired (DER).
    var serverCert: Data?
    /// Active, local, external, IPv6 and manual addresses, as Moonlight
    /// keeps them ("192.168.1.20", "pc.lan:47989", "[fe80::1]").
    var addresses: [String?]
    /// A Sunlight address typed by hand, port included: tried first.
    var manualEndpoint: SunlightEndpoint?
}

enum SunlightProbe {
    /// Per address: an answer within this, or nothing there.
    static let timeout: TimeInterval = 2
    /// Consecutive failures before only events (launch, foreground, the PC
    /// coming online or moving) probe again.
    static let maxFailures = 3
    /// Waits before the second and third tries after an event.
    static let retryDelays: [TimeInterval] = [5, 20]

    /// Only paired hosts, whose certificate identifies the PC.
    static func shouldProbe(_ host: SunlightProbeHost) -> Bool {
        host.paired && expectedFingerprint(host) != nil
    }

    static func expectedFingerprint(_ host: SunlightProbeHost) -> String? {
        guard let der = host.serverCert, !der.isEmpty else { return nil }
        return SunlightAuth.fingerprint(ofDER: der)
    }

    /// The manual endpoint first, then each known address on Sunlight's
    /// default port (a port in Moonlight's addresses is Sunshine's).
    static func candidates(for host: SunlightProbeHost) -> [SunlightEndpoint] {
        var out: [SunlightEndpoint] = []
        if let manual = host.manualEndpoint { out.append(manual) }
        for case let address? in host.addresses {
            let bare = bareHost(address)
            guard !bare.isEmpty else { continue }
            let endpoint = SunlightEndpoint(host: bare)
            if !out.contains(endpoint) { out.append(endpoint) }
        }
        return out
    }

    /// The same PC: it serves the pinned certificate and names it in
    /// `/v1/info`, and names this Sunshine when it names one.
    static func accepts(_ info: SunlightInfo, observedFingerprint: String?, host: SunlightProbeHost) -> Bool {
        guard let expected = expectedFingerprint(host),
              normalizedFingerprint(observedFingerprint) == expected,
              normalizedFingerprint(info.fingerprint) == expected else { return false }
        if let sunshineID = info.sunshineID, !sunshineID.isEmpty {
            return sunshineID.caseInsensitiveCompare(host.uuid) == .orderedSame
        }
        return true
    }

    /// `/v1/info` at an endpoint, with the certificate it served.
    typealias Fetch = @Sendable (SunlightEndpoint, String) async -> (info: SunlightInfo, observed: String?)?

    /// Asks every candidate at once; the first accepted answer wins. nil
    /// when nothing answers within `timeout` (plus a little slack), or only
    /// another machine does.
    static func find(_ host: SunlightProbeHost, timeout: TimeInterval = timeout,
                     fetch: @escaping Fetch = fetchInfo) async -> (endpoint: SunlightEndpoint, info: SunlightInfo)? {
        guard shouldProbe(host), let expected = expectedFingerprint(host) else { return nil }
        let candidates = candidates(for: host)
        guard !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: (SunlightEndpoint, SunlightInfo)?.self) { group in
            for endpoint in candidates {
                group.addTask {
                    guard let answer = await deadline(timeout + 0.5, { await fetch(endpoint, expected) }),
                          accepts(answer.info, observedFingerprint: answer.observed, host: host) else { return nil }
                    return (endpoint, answer.info)
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return (endpoint: result.0, info: result.1)
                }
            }
            return nil
        }
    }

    /// The real request: pinned to the expected certificate, so another
    /// machine is refused before anything is read. Nothing secret is sent.
    @Sendable static func fetchInfo(_ endpoint: SunlightEndpoint, expected: String) async -> (info: SunlightInfo, observed: String?)? {
        let client = SunlightClient(endpoint: endpoint, fingerprint: expected, token: nil, timeout: timeout)
        guard let info = try? await client.info() else { return nil }
        return (info, client.observedFingerprint)
    }

    /// `work`, or nil once `seconds` have passed.
    private static func deadline<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// "192.168.1.20:47989" -> "192.168.1.20"; "[fe80::1]:47989" -> "fe80::1".
    static func bareHost(_ address: String) -> String {
        let address = address.trimmingCharacters(in: .whitespaces)
        if address.hasPrefix("["), let close = address.firstIndex(of: "]") {
            return String(address[address.index(after: address.startIndex)..<close]).lowercased()
        }
        if address.filter({ $0 == ":" }).count == 1, let colon = address.firstIndex(of: ":") {
            return String(address[..<colon]).lowercased()
        }
        return address.lowercased()
    }
}

/// When to probe a host again: after an event, up to `maxFailures` tries
/// spaced by `retryDelays`, then nothing until the next event.
struct SunlightProbeBackoff {
    private(set) var failures: [String: Int] = [:]

    /// Launch, foreground, online, new address: a fresh round.
    mutating func event(_ hostID: String) { failures[hostID] = 0 }

    func mayProbe(_ hostID: String) -> Bool { (failures[hostID] ?? 0) < SunlightProbe.maxFailures }

    /// Nothing answered: the delay before the next try, or nil to wait for
    /// an event.
    mutating func failed(_ hostID: String) -> TimeInterval? {
        let count = (failures[hostID] ?? 0) + 1
        failures[hostID] = count
        guard count < SunlightProbe.maxFailures else { return nil }
        let delays = SunlightProbe.retryDelays
        return delays[min(count - 1, delays.count - 1)]
    }

    mutating func succeeded(_ hostID: String) { failures[hostID] = 0 }
}
