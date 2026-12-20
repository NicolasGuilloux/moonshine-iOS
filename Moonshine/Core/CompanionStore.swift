//
//  CompanionStore.swift
//  Moonshine
//
//  Sunlight, the companion that runs next to Sunshine on the PC: found
//  over Bonjour (or typed by hand), paired with a PIN, then the source of
//  the library: installed and installable games, downloads, artwork and
//  game pages, kept live by its event stream. It replaces Sunshine's app
//  list; without a usable companion the library is Sunshine's app list,
//  as before.
//

import Combine
import SwiftUI
import UIKit

/// What Moonshine keeps about the companion of one PC; the token is in
/// the Keychain.
struct CompanionRecord: Codable, Equatable {
    var serverID: String
    var name: String
    var endpoint: SunlightEndpoint
    /// The pinned certificate fingerprint.
    var fingerprint: String?
    var sunshineID: String?
    var paired = false
    /// The address was typed by hand.
    var manual = false
    /// The generic Sunshine app that starts queued games.
    var sunshineApp: String?
    var version: String?
    /// How the last connection was authenticated.
    var auth: SunlightAuthMode?
}

enum CompanionStatus: Equatable {
    /// No companion known for this PC.
    case none
    /// Known (found on the network or typed) but not paired.
    case unpaired
    case connecting
    case connected
    case unreachable(String)
}

/// A game's session moved on (events), for the launch screen.
enum SunlightSessionSignal: Equatable {
    case started(SunlightGameKey)
    case ready(SunlightGameKey, reason: String?, detection: SunlightReadyDetection?)
    /// The ended session: why it ended (end_reason, error_code, error).
    case stopped(SunlightSession)
    /// game.attention: the launch waits for an answer on the PC, or no
    /// longer does (the session, with or without `attention_code`).
    case attention(SunlightSession)
}

final class CompanionStore: ObservableObject {
    /// game.started, game.ready and game.stopped as they come.
    let sessionSignals = PassthroughSubject<SunlightSessionSignal, Never>()
    static let defaultSunshineApp = "Sunlight"

    @Published private(set) var records: [String: CompanionRecord] = [:]   // by Sunshine host uuid
    @Published private(set) var discovered: [DiscoveredCompanion] = []
    /// Seen over Bonjour.
    private var bonjourFound: [DiscoveredCompanion] = []
    /// Found by asking `/v1/info` at a paired PC's addresses, for networks
    /// Bonjour does not cross (Docker bridge, VLANs, mDNS filtered or IPv6
    /// only): by Sunshine host uuid.
    private var probed: [String: DiscoveredCompanion] = [:]
    private var probing: Set<String> = []
    private var probeBackoff = SunlightProbeBackoff()
    /// Online state and addresses of each PC when last seen: a change is
    /// an event that probes again.
    private var probeSignatures: [String: String] = [:]
    @Published private(set) var status: CompanionStatus = .none {
        // The library follows: Sunlight's games only while it is usable.
        didSet { if status != oldValue { rebuildItems() } }
    }
    @Published private(set) var pairing: SunlightPairingPhase = .idle
    @Published private(set) var info: SunlightInfo?
    @Published private(set) var games: [SunlightGame] = []
    @Published private(set) var downloads: [SunlightGameKey: SunlightDownload] = [:]
    /// Downloads the PC waits on (install.attention), until they move on.
    @Published private(set) var attention = SunlightAttention()
    /// Sunshine's health as Sunlight sees it ("sunshine_restart").
    @Published private(set) var sunshine: SunlightSunshineStatus?
    /// GET /v1/sunshine said 501: Sunlight finds no Sunshine to restart.
    @Published private(set) var sunshineNotFound = false
    /// "Redémarrer Sunshine", while it is asked or runs.
    @Published private(set) var restartFlow = SunshineRestartFlow()
    private var restartTimer: Timer?
    private var lastRestartPoll: Date?
    @Published private(set) var sessions: [SunlightSession] = []
    @Published private(set) var capabilities: [String: SunlightCapabilities] = [:]
    @Published private(set) var providerNames: [String: String] = [:]
    @Published private(set) var system: SunlightSystem?
    /// Disks and libraries from GET /v1/libraries, on servers that have it.
    @Published private(set) var libraries: SunlightLibraries?
    /// Desktop and Big Picture as Sunlight launches them (GET /v1/shortcuts,
    /// "shortcuts"); nil without the feature or before it answered.
    @Published private(set) var shortcuts: [SunlightGame]?
    /// Questions of the PC's providers ("prompts"), e.g. where to install
    /// a Steam game; `presented` is the one the sheet shows.
    @Published private(set) var prompts = SunlightPromptQueue()
    let promptText = SunlightPromptText()
    /// Full games (with details) fetched for their page.
    @Published private(set) var details: [SunlightGameKey: SunlightGame] = [:]
    /// The library of the selected PC: Sunlight's games, or Sunshine's
    /// apps when no usable Sunlight (never both).
    @Published private(set) var items: [GameItem] = []
    /// Where `items` come from.
    @Published private(set) var librarySource: LibrarySource = .sunshine
    /// Operations sent and not answered yet, to show a spinner.
    @Published private(set) var busy: Set<SunlightGameKey> = []
    @Published private(set) var isLoading = false
    /// How the current connection is authenticated: Sunshine's pairing, or
    /// the token of a PIN pairing.
    @Published private(set) var authMode: SunlightAuthMode?
    /// Companions forgotten while Sunshine's pairing let them in, by server
    /// id: not used again through Sunshine until asked.
    @Published private(set) var sunshineOptOut: Set<String> = []

    unowned let store: HostStore
    private let defaults = UserDefaults.standard
    private let browser = SunlightBrowser()
    private var client: SunlightClient?
    /// The last client connected to the selected PC, kept while it
    /// reconnects (back from the background): its artwork keeps resolving,
    /// so cached covers stay on screen instead of flashing placeholders.
    private var artworkClient: SunlightClient?
    private var stream: SunlightEventStream?
    private var connectedHostID: String?
    private var pairingTask: Task<Void, Never>?
    /// The request being waited for, to withdraw it on cancel.
    private var pairingID: String?
    private var pairingClient: SunlightClient?
    private var pairingFeatures: Set<String> = []
    private var refreshWork: DispatchWorkItem?
    /// The modes of the current connection, best first.
    private var authModes: [SunlightAuthMode] = []
    /// The connection being set up; a newer one supersedes it.
    private var connectAttempt = UUID()
    /// Moonlight's client identity, read once and off the main thread.
    private var identityTask: Task<SunlightClientIdentity?, Never>?
    /// An address was just typed: show a PIN if Sunshine's pairing fails.
    private var pinIfUnpaired: String?
    private var cancellables = Set<AnyCancellable>()
    private var started = false
    private var itemIndex: [String: Int] = [:]
    /// The PC whose Sunlight games are in `games`.
    private var loadedHostID: String?
    /// When the selected PC's Sunlight started being waited for.
    private var waitStart = Date()
    private var waitWork: DispatchWorkItem?

    init(store: HostStore) {
        self.store = store
        if let data = defaults.data(forKey: "ms.sunlight.companions"),
           let saved = try? JSONDecoder().decode([String: CompanionRecord].self, from: data) {
            records = saved
        }
        sunshineOptOut = Set(defaults.stringArray(forKey: "ms.sunlight.sunshineOptOut") ?? [])
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        browser.onChange = { [weak self] list in self?.discoveredChanged(list) }
        browser.start()
        // The library follows the Sunshine apps and the selected PC.
        store.$games.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuildItems() } }
            .store(in: &cancellables)
        store.$selectedHostID.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.selectedHostChanged() } }
            .store(in: &cancellables)
        store.$hosts.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.matchDiscovered(); self?.hostsChanged() } }
            .store(in: &cancellables)
        // Sunshine's pairing just worked: Sunlight, found before it and left
        // "à appairer", can now let this device in without a PIN.
        store.$pairing.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard state == .idle else { return }
                DispatchQueue.main.async { if self?.status == .unpaired { self?.connect() } }
            }
            .store(in: &cancellables)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        selectedHostChanged()
    }

    @objc private func foreground() {
        prompts.expire()
        guard started, !store.isStreaming else { return }
        browser.start()
        probeHosts(event: true)
        connect()
    }

    @objc private func background() {
        stream?.stop()
        stream = nil
        browser.stop()
    }

    /// The events stay open while the launch screen covers the stream: it
    /// waits for the game's signals. `streamRevealed()` closes them.
    func streamWillStart() {
        browser.stop()
    }

    /// The stream is shown: it needs the network; events resume when it ends.
    func streamRevealed() {
        stream?.stop()
        stream = nil
    }

    func streamDidEnd() {
        browser.start()
        if case .connected = status { connect() }
    }

    // MARK: Selected PC

    var hostID: String? { store.selectedHostID }

    var record: CompanionRecord? { hostID.flatMap { records[$0] } }

    var isConnected: Bool { status == .connected }

    /// The PC's Sunlight is connected and authenticated: it serves the
    /// artwork and metadata, so Moonshine's own SteamGridDB stays off.
    func servesArtwork(hostID: String) -> Bool {
        isConnected && hostID == self.hostID && connectedHostID == hostID
    }

    /// The server lists the addition in /v1/info `features`.
    func supports(_ feature: String) -> Bool { info?.features?.contains(feature) ?? false }

    /// The companion found on the network for the selected PC, paired or not.
    var discoveredForSelected: DiscoveredCompanion? {
        guard let host = store.selectedHost else { return nil }
        return match(for: host)
    }

    private func selectedHostChanged() {
        disconnect()
        artworkClient = nil
        loadedHostID = nil
        startWaiting()
        games = []
        shortcuts = nil
        prompts.clear()
        downloads = [:]
        attention.clear()
        sunshine = nil
        sunshineNotFound = false
        sessions = []
        details = [:]
        system = nil
        libraries = nil
        info = nil
        authMode = nil
        authModes = []
        capabilities = [:]
        providerNames = [:]
        cancelPairing()
        matchDiscovered()
        connect()
        rebuildItems()
    }

    private func disconnect() {
        connectAttempt = UUID()
        stream?.stop()
        stream = nil
        client = nil
        connectedHostID = nil
    }

    // MARK: Discovery

    private func discoveredChanged(_ list: [DiscoveredCompanion]) {
        bonjourFound = list
        publishDiscovered()
    }

    /// Bonjour first; a probed companion only when Bonjour lacks it.
    private func publishDiscovered() {
        var all = bonjourFound
        for companion in probed.values where !all.contains(where: { $0.serverID == companion.serverID }) {
            all.append(companion)
        }
        discovered = all
        matchDiscovered()
    }

    /// What the probe knows of a PC.
    private func probeHost(_ host: TemporaryHost) -> SunlightProbeHost {
        let record = records[host.uuid]
        return SunlightProbeHost(uuid: host.uuid, paired: host.pairState == .paired, serverCert: host.serverCert,
                                 addresses: [host.activeAddress, host.localAddress, host.externalAddress,
                                             host.ipv6Address, host.address],
                                 manualEndpoint: record?.manual == true ? record?.endpoint : nil)
    }

    /// A PC came online or moved (or showed up, at launch): probe it again.
    private func hostsChanged() {
        for host in store.hosts {
            let signature = ([host.state == .online ? "online" : "-"]
                             + [host.activeAddress, host.localAddress, host.externalAddress, host.ipv6Address, host.address]
                                .map { $0 ?? "" }).joined(separator: "|")
            guard probeSignatures[host.uuid] != signature else { continue }
            probeSignatures[host.uuid] = signature
            probeBackoff.event(host.uuid)
            probe(host)
        }
    }

    /// Every PC (launch, foreground); `event` starts a fresh round of tries.
    private func probeHosts(event: Bool = false) {
        for host in store.hosts {
            if event { probeBackoff.event(host.uuid) }
            probe(host)
        }
    }

    /// Sunlight runs next to Sunshine and serves Sunshine's certificate:
    /// asks `/v1/info` (nothing secret sent) at every address of a paired
    /// PC Bonjour found nothing for, in the background and in parallel, and
    /// keeps the companion that serves the certificate pinned for that PC.
    /// After a few tries without an answer, only events probe again.
    private func probe(_ host: TemporaryHost) {
        let target = probeHost(host)
        let hostID = host.uuid
        guard SunlightProbe.shouldProbe(target), bonjourMatch(for: host) == nil,
              !probing.contains(hostID), probeBackoff.mayProbe(hostID) else { return }
        probing.insert(hostID)
        Task { @MainActor [weak self] in
            // The requests and the waiting stay off the main thread.
            let found = await Task.detached(priority: .utility) { await SunlightProbe.find(target) }.value
            guard let self else { return }
            self.probing.remove(hostID)
            guard let (endpoint, info) = found else {
                if let delay = self.probeBackoff.failed(hostID) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self, let host = self.store.hosts.first(where: { $0.uuid == hostID }) else { return }
                        self.probe(host)
                    }
                }
                return
            }
            self.probeBackoff.succeeded(hostID)
            let txt: [String: String] = [
                "id": info.id,
                "fp": info.fingerprint ?? "",
                "api": info.apiVersion.map(String.init) ?? "",
                "version": info.version ?? "",
                "stores": (info.providers ?? []).joined(separator: ","),
                "sunshine_id": info.sunshineID ?? hostID,
            ]
            let companion = DiscoveredCompanion(name: info.name, txt: txt, endpoint: endpoint)
            guard self.probed[hostID] != companion else { return }
            // Matched by Sunshine's id: a record, then Sunshine's pairing
            // (connect) with no action when the server offers it.
            self.probed[hostID] = companion
            self.publishDiscovered()
        }
    }

    /// Bonjour's companion of `host`, if it found one.
    private func bonjourMatch(for host: TemporaryHost) -> DiscoveredCompanion? {
        match(for: host, in: bonjourFound)
    }

    /// The companion of `host`: Sunshine's id first, the same address else.
    private func match(for host: TemporaryHost, in list: [DiscoveredCompanion]? = nil) -> DiscoveredCompanion? {
        let discovered = list ?? self.discovered
        if let byID = discovered.first(where: { $0.sunshineID != nil && $0.sunshineID == host.uuid }) { return byID }
        let addresses = Set([host.activeAddress, host.localAddress, host.externalAddress, host.address, host.ipv6Address]
            .compactMap { $0 }.map { Self.bareHost($0) })
        return discovered.first { companion in
            guard let endpoint = companion.endpoint else { return false }
            return addresses.contains(Self.bareHost(endpoint.host))
        }
    }

    /// "192.168.1.20:47989" -> "192.168.1.20"; "[fe80::1]:47989" -> "fe80::1".
    static func bareHost(_ address: String) -> String { SunlightProbe.bareHost(address) }

    private func matchDiscovered() {
        var changed = false
        for host in store.hosts {
            guard let found = match(for: host), let endpoint = found.endpoint, let serverID = found.serverID else { continue }
            if var record = records[host.uuid] {
                guard record.serverID == serverID else { continue }
                // The PC moved (DHCP): follow it. The pinned fingerprint
                // never changes this way.
                if record.endpoint != endpoint, !record.manual || record.fingerprint == found.fingerprint {
                    record.endpoint = endpoint
                    record.name = found.name
                    records[host.uuid] = record
                    changed = true
                }
            } else {
                records[host.uuid] = CompanionRecord(serverID: serverID, name: found.name, endpoint: endpoint,
                                                     fingerprint: found.fingerprint, sunshineID: found.sunshineID,
                                                     paired: Keychain.token(for: serverID) != nil,
                                                     version: found.version)
                changed = true
            }
        }
        if changed {
            save()
            if connectedHostID == nil || client == nil { connect() }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: "ms.sunlight.companions") }
    }

    private func update(_ hostID: String, _ change: (inout CompanionRecord) -> Void) {
        guard var record = records[hostID] else { return }
        change(&record)
        records[hostID] = record
        save()
    }

    // MARK: Connection

    /// Connects to the selected PC's companion: through Sunshine's pairing
    /// when Sunlight serves Sunshine's certificate ("sunshine_pairing"),
    /// else with the token of a PIN pairing. Without either: unpaired.
    func connect() {
        guard let hostID, let record = records[hostID] else {
            status = .none
            return
        }
        let token = record.paired ? Keychain.token(for: record.serverID) : nil
        if record.paired, token == nil { update(hostID) { $0.paired = false } }
        let sunshineCertificate = sunshineOptOut.contains(record.serverID) ? nil : self.sunshineCertificate(for: hostID)
        guard token != nil || sunshineCertificate != nil else {
            status = .unpaired
            return
        }
        if connectedHostID == hostID, client != nil, stream != nil, status == .connected { return }
        disconnect()
        connectedHostID = hostID
        let attempt = connectAttempt
        if status != .connected { status = .connecting }
        Task { @MainActor in
            do {
                let identity = sunshineCertificate != nil ? await self.clientIdentity() : nil
                // Which certificate the port serves and what the server
                // offers. Nothing secret is sent before the check below.
                // A short timeout: when nothing answers, the library falls
                // back to Sunshine's apps and the PC shows as unreachable soon.
                let probe = SunlightClient(endpoint: record.endpoint, fingerprint: nil, token: nil, timeout: 5)
                let info = try await probe.info()
                guard self.connectAttempt == attempt else { return }
                guard let trusted = SunlightAuth.trustedFingerprint(observed: probe.observedFingerprint, pinned: record.fingerprint,
                                                                     sunshineCertificate: sunshineCertificate),
                      normalizedFingerprint(info.fingerprint) == trusted else { throw SunlightError.pinMismatch }
                let modes = SunlightAuth.modes(info: info, sunshineCertificate: sunshineCertificate,
                                               hasClientIdentity: identity != nil, hasToken: token != nil)
                self.authModes = modes
                var mode = modes.first
                while let current = mode {
                    let client = SunlightClient(endpoint: record.endpoint, fingerprint: trusted,
                                                token: current == .token ? token : nil,
                                                identity: current == .sunshine ? identity : nil)
                    do {
                        switch current {
                        case .sunshine:
                            // 401: this device is not paired in that Sunshine.
                            guard SunlightAuth.confirms(try await client.me(), .sunshine) else { throw SunlightError.unauthorized }
                        case .token:
                            if try await client.info().paired == false { throw SunlightError.unauthorized }
                        }
                    } catch SunlightError.unauthorized {
                        guard self.connectAttempt == attempt else { return }
                        switch SunlightAuth.afterUnauthorized(current, modes: modes) {
                        case .retry(let next):
                            mode = next
                        case .unpaired(let deleteToken, _):
                            if deleteToken {
                                Keychain.deleteToken(for: record.serverID)
                                self.update(hostID) { $0.paired = false }
                                self.store.show("Sunlight ne reconnaît plus cet appareil : appaire-le de nouveau.", error: true)
                            }
                            mode = nil
                        }
                        continue
                    }
                    guard self.connectAttempt == attempt else { return }
                    self.connected(client, info: info, mode: current, hostID: hostID, fingerprint: trusted)
                    return
                }
                // No way in: a PIN it is.
                self.connectedHostID = nil
                self.authMode = nil
                self.update(hostID) { $0.auth = nil }
                self.status = .unpaired
                if self.pinIfUnpaired == hostID {
                    self.pinIfUnpaired = nil
                    self.startPairing()
                }
            } catch {
                guard self.connectAttempt == attempt else { return }
                if token == nil, (error as? SunlightError) != .pinMismatch {
                    // Only Sunshine's pairing was possible: as before this
                    // feature, an unpaired companion just waits for a PIN.
                    self.connectedHostID = nil
                    self.status = .unpaired
                    return
                }
                self.failed(error, hostID: hostID)
            }
        }
    }

    private func connected(_ client: SunlightClient, info: SunlightInfo, mode: SunlightAuthMode,
                           hostID: String, fingerprint: String) {
        pinIfUnpaired = nil
        let viaSunshineBefore = records[hostID]?.auth == .sunshine
        self.client = client
        artworkClient = client
        connectedHostID = hostID
        self.info = info
        authMode = mode
        update(hostID) {
            $0.version = info.version
            $0.name = info.name
            $0.fingerprint = fingerprint
            $0.auth = mode
        }
        status = .connected
        if mode == .sunshine, !viaSunshineBefore { store.show("Connecté via l'appairage Sunshine") }
        openEvents(client)
        Task { @MainActor in await self.reload(client) }
    }

    /// The certificate Moonlight pinned when it paired with this Sunshine
    /// host (DER), if it did.
    func sunshineCertificate(for hostID: String) -> Data? {
        guard let host = store.hosts.first(where: { $0.uuid == hostID }), host.pairState == .paired,
              let der = host.serverCert, !der.isEmpty else { return nil }
        return der
    }

    /// Moonlight's client identity (Documents/client.p12), decoded off the
    /// main thread: the keychain machinery must never block it.
    private func clientIdentity() async -> SunlightClientIdentity? {
        if identityTask == nil {
            var override: URL?
            #if DEBUG
            override = Self.clientP12Override
            #endif
            identityTask = Task.detached(priority: .userInitiated) {
                guard let url = override ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                        .appendingPathComponent("client.p12"),
                      let p12 = try? Data(contentsOf: url) else { return nil }
                return SunlightClientIdentity.load(p12: p12)
            }
        }
        let identity = await identityTask?.value
        // Moonlight makes its identity on first use: look again next time.
        if identity == nil { identityTask = nil }
        return identity
    }

    private func openEvents(_ client: SunlightClient) {
        stream?.stop()
        stream = client.events(onEvent: { [weak self, weak client] event in
            guard let self, let client, self.client === client else { return }
            self.handle(event)
        }, onState: { [weak self, weak client] state in
            guard let self, let client, self.client === client, let hostID = self.connectedHostID else { return }
            switch state {
            case .unauthorized: self.failed(SunlightError.unauthorized, hostID: hostID)
            case .pinMismatch:
                // Another certificate since the stream opened: connect again,
                // which follows a switch to Sunshine's certificate (Moonlight
                // trusts it) and reports any other change.
                self.disconnect()
                self.connect()
            case .open:
                // Every (re)connection: the open prompts, shown again.
                self.loadPrompts(client)
                if self.status != .connected {
                    self.status = .connected
                    self.scheduleRefresh(after: 0)
                }
            default: break
            }
        })
    }

    private func failed(_ error: Error, hostID: String) {
        let error = error as? SunlightError ?? .transport(error.localizedDescription)
        switch error {
        case .unauthorized:
            switch SunlightAuth.afterUnauthorized(authMode ?? .token, modes: authModes) {
            case .retry:
                // Unpaired in Sunshine, but a token from a PIN pairing is
                // left: connect() tries Sunshine, gets its 401, then the token.
                disconnect()
                connect()
            case .unpaired(let deleteToken, let sunshineRefused):
                // Revoked from the PC, unpaired in Sunshine, or the PC lost
                // its state: pair again.
                if deleteToken, let serverID = records[hostID]?.serverID { Keychain.deleteToken(for: serverID) }
                update(hostID) {
                    if deleteToken { $0.paired = false }
                    $0.auth = nil
                }
                disconnect()
                authMode = nil
                loadedHostID = nil
                games = []
                shortcuts = nil
                prompts.clear()
                downloads = [:]
                attention.clear()
                sunshine = nil
                sunshineNotFound = false
                status = .unpaired
                rebuildItems()
                store.show(sunshineRefused
                           ? "Cet appareil n'est plus appairé dans Sunshine : appaire Sunlight avec un code."
                           : "Sunlight ne reconnaît plus cet appareil : appaire-le de nouveau.", error: true)
            }
        case .pinMismatch:
            disconnect()
            status = .unreachable(error.errorDescription ?? "")
        default:
            status = .unreachable(error.errorDescription ?? "Sunlight injoignable")
            // Try again later; discovery also reconnects when the PC reappears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, self.hostID == hostID, case .unreachable = self.status else { return }
                self.disconnect()
                self.connect()
            }
        }
    }

    /// Reloads the library, the providers and the disk space.
    func refresh(rescan: Bool = false) {
        guard let client, status == .connected else { connect(); return }
        Task { @MainActor in await self.reload(client, rescan: rescan) }
    }

    @MainActor
    private func reload(_ client: SunlightClient, rescan: Bool = false) async {
        isLoading = games.isEmpty
        defer { isLoading = false }
        do {
            async let games = client.games(refresh: rescan)
            async let providers = client.providers()
            async let downloads = client.downloads()
            let (list, providerList, active) = try await (games, providers, downloads)
            guard self.client === client else { return }
            self.games = SunlightShortcuts.games(list)
            loadedHostID = connectedHostID
            capabilities = Dictionary(providerList.map { ($0.id, $0.capabilities ?? SunlightCapabilities()) },
                                      uniquingKeysWith: { a, _ in a })
            providerNames = Dictionary(providerList.compactMap { p in p.name.map { (p.id, $0) } }, uniquingKeysWith: { a, _ in a })
            self.downloads = Dictionary(active.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
            attention.sync(self.downloads)
            if let sessions = try? await client.sessions().sessions { self.sessions = sessions }
            refreshSunshine()
            system = try? await client.system()
            if supports("libraries") { libraries = try? await client.libraries() }
            if supports(SunlightShortcuts.feature) {
                let list = try? await client.shortcuts()
                guard self.client === client else { return }
                shortcuts = list
            } else {
                shortcuts = nil
            }
            rebuildItems()
        } catch {
            guard self.client === client, let hostID = connectedHostID else { return }
            failed(error, hostID: hostID)
        }
    }

    private func scheduleRefresh(after delay: TimeInterval = 1) {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Events

    private func handle(_ event: SunlightEvent) {
        switch event {
        case .snapshot(let snapshot):
            downloads = Dictionary((snapshot.downloads ?? []).map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
            attention.sync(downloads)
            sessions = snapshot.sessions ?? []
            applyDownloads()
        case .installRequested(let d), .downloadProgress(let d):
            downloads[d.key] = d
            attention.update(d)
            // A runtime's progress only feeds its line under the game.
            if d.isDependency { break }
            patch(d.key) { game in
                if let state = d.state { game.state = state }
                game.progress = d.progress
            }
        case .installAttention(let d):
            // Any state: an install, a cancel or an uninstall waiting on
            // the PC. A banner stays (Accueil, Téléchargements, the game's
            // page) until the download moves on; a runtime's wait shows
            // under its game, not as a toast.
            downloads[d.key] = d
            attention.attention(d)
            if !d.isDependency {
                patch(d.key) { game in if let state = d.state { game.state = state } }
                store.show(SunlightDownloads.hint(d) ?? SunlightDownloads.attentionText(d, installed: installed(d.key)))
            }
        case .downloadState(let change):
            if let to = change.to {
                if to.isActive { downloads[change.key]?.state = to } else { downloads[change.key] = nil }
                attention.stateChanged(change.key, to: to)
                if !change.isDependency { patch(change.key) { $0.state = to } }
            }
        case .installFinished(let ref) where ref.isDependency,
             .installExpired(let ref) where ref.isDependency,
             .installCancelled(let ref) where ref.isDependency,
             .uninstallFinished(let ref) where ref.isDependency:
            // A runtime done (or dropped) for a game: its line goes, no toast.
            downloads[ref.key] = nil
            attention.gone(ref.key)
        case .uninstallRequested(let ref) where ref.isDependency:
            break
        case .installFinished(let ref):
            downloads[ref.key] = nil
            attention.gone(ref.key)
            patch(ref.key) { $0.state = .installed; $0.installed = true; $0.progress = nil }
            store.show("\(ref.name ?? "Le jeu") est installé")
            scheduleRefresh()
        case .installExpired(let ref):
            downloads[ref.key] = nil
            attention.gone(ref.key)
            patch(ref.key) { $0.state = .notInstalled; $0.progress = nil }
            store.show("L'installation de \(ref.name ?? "ce jeu") n'a pas démarré sur le PC", error: true)
            scheduleRefresh()
        case .installCancelled(let ref):
            downloads[ref.key] = nil
            attention.gone(ref.key)
            patch(ref.key) { $0.state = .notInstalled; $0.progress = nil }
            scheduleRefresh()
        case .uninstallRequested(let ref):
            downloads[ref.key]?.state = .uninstalling
            patch(ref.key) { $0.state = .uninstalling }
        case .uninstallFinished(let ref):
            downloads[ref.key] = nil
            attention.gone(ref.key)
            patch(ref.key) { $0.state = .notInstalled; $0.installed = false; $0.progress = nil }
            store.show("\(ref.name ?? "Le jeu") est désinstallé")
            scheduleRefresh()
        case .libraryChanged:
            scheduleRefresh()
        case .artworkUpdated(let update):
            if let art = update.artwork {
                patch(update.key) { $0.artwork = art }
                details[update.key]?.artwork = art
            }
        case .metadataUpdated(let ref):
            details[ref.key] = nil
            refetch(ref.key)
        case .session(let type, let session):
            sessions.removeAll { $0.id == session.id }
            if type != "game.stopped", session.isLive { sessions.append(session) }
            patch(session.key) { $0.running = type != "game.stopped" && type != "game.stopping" }
            switch type {
            case "game.started": sessionSignals.send(.started(session.key))
            case "game.stopped": sessionSignals.send(.stopped(session))
            case "game.attention": sessionSignals.send(.attention(session))
            default: break
            }
        case .gameReady(let ready):
            if let i = sessions.lastIndex(where: { session in
                if let id = ready.sessionID { return session.id == id }
                return session.key == ready.key && session.isLive
            }) {
                sessions[i].ready = true
                sessions[i].readyReason = ready.reason
                sessions[i].detection = ready.detection
            }
            sessionSignals.send(.ready(ready.key, reason: ready.reason, detection: ready.detection))
        case .activityUpdated(let update):
            patch(update.key) { game in
                game.activity = update.activity
                if let last = SunlightJSON.valid(update.activity?.lastPlayed) { game.lastPlayed = last }
            }
        case .marksUpdated(let marks):
            patch(marks.key) { $0.favorite = marks.favorite; $0.hidden = marks.hidden }
        case .launchCancelled(let launch):
            // Dropped elsewhere (web UI, another device) while this one
            // still waits to stream it.
            if store.launching?.key == launch.key {
                store.show("Le lancement de \(launch.name ?? "ce jeu") a été annulé sur le PC.", error: true)
            }
        case .promptCreated, .promptClosed:
            showPromptNote(prompts.handle(event, enabled: supports(SunlightPrompts.feature)))
        case .sunshineStatus(let status):
            sunshine = status
            restartFlow.status(status)
            if restartFlow.phase == .succeeded { restartSucceeded() }
        case .sunshineRestarted(let result):
            restartFlow.restarted(result)
            if restartFlow.phase == .succeeded { restartSucceeded() }
            refreshSunshine()
        case .launchRequested, .other:
            break
        }
    }

    // MARK: Prompts

    private func loadPrompts(_ client: SunlightClient) {
        guard supports(SunlightPrompts.feature) else {
            prompts.clear()
            return
        }
        Task { @MainActor in
            guard let list = try? await client.prompts(), self.client === client else { return }
            self.prompts.load(list)
        }
    }

    /// The open prompt about this game (its page, its download card).
    func prompt(for item: GameItem) -> SunlightPrompt? {
        item.key.flatMap { prompt(for: $0) }
    }

    func prompt(for key: SunlightGameKey) -> SunlightPrompt? {
        guard supports(SunlightPrompts.feature) else { return nil }
        if let id = downloads[key]?.promptID, let p = prompts.prompt(id) { return p }
        return prompts.prompt(for: key)
    }

    /// "Choisir l'emplacement" for an install waiting on a choice, else "Répondre".
    func promptButtonTitle(_ prompt: SunlightPrompt) -> String {
        guard let key = prompt.gameKey, !prompt.isConfirm, downloads[key]?.state == .installRequested
                || downloads[key]?.promptID == prompt.id else { return promptText.answerOnPrompt }
        return promptText.chooseLocation
    }

    func answerPrompt(_ id: String, option: String) {
        guard let client, prompts.beginAnswer(id, option: option) else { return }
        #if DEBUG
        if answerDemoPrompt(id, cancel: false) { return }
        #endif
        Task { @MainActor in
            var failure: Error?
            do { try await client.answerPrompt(id: id, option: option) } catch { failure = error }
            guard self.client === client else { return }
            if case .unauthorized? = failure as? SunlightError {
                self.prompts.clear()
                self.report(failure!)
                return
            }
            let note = self.prompts.finish(id, error: failure)
            self.showPromptNote(note)
            // The options changed on the PC (a disk filled up): read them again.
            if note == .invalidOption, let fresh = try? await client.prompt(id: id), self.client === client {
                self.prompts.replace(fresh)
            }
        }
    }

    /// Cancel: the operation that asked is dropped (an install is cancelled).
    func cancelPrompt(_ id: String) {
        guard let client, prompts.beginCancel(id) else { return }
        #if DEBUG
        if answerDemoPrompt(id, cancel: true) { return }
        #endif
        Task { @MainActor in
            var failure: Error?
            do { try await client.cancelPrompt(id: id) } catch { failure = error }
            guard self.client === client else { return }
            self.showPromptNote(self.prompts.finish(id, error: failure))
        }
    }

    /// "Plus tard": hidden until reopened from the game page or the next
    /// connection; the PC keeps waiting until it expires.
    func promptLater(_ id: String) { prompts.later(id) }

    func reopenPrompt(_ id: String) {
        prompts.expire()
        prompts.reopen(id)
    }

    private func showPromptNote(_ note: SunlightPromptNote?) {
        guard let note else { return }
        store.show(promptText.note(note), error: promptText.isError(note))
    }

    /// Applies the downloads list to the games' states.
    private func applyDownloads() {
        for (key, d) in downloads where !d.isDependency {
            patch(key, rebuild: false) { game in
                if let state = d.state { game.state = state }
                game.progress = d.progress
            }
        }
        rebuildItems()
    }

    private func patch(_ key: SunlightGameKey, rebuild: Bool = true, _ change: (inout SunlightGame) -> Void) {
        guard let i = games.firstIndex(where: { $0.key == key }) else { return }
        change(&games[i])
        if var full = details[key] {
            change(&full)
            details[key] = full
        }
        if rebuild { rebuildItems() }
    }

    /// One game again (its labels or artwork changed).
    private func refetch(_ key: SunlightGameKey) {
        guard let client else { return }
        Task { @MainActor in
            guard let game = try? await client.game(key, language: nil, details: false), self.client === client else { return }
            if let i = self.games.firstIndex(where: { $0.key == key }) {
                self.games[i] = game
                self.rebuildItems()
            }
        }
    }

    // MARK: Library

    /// The selected PC's companion, as the library sees it.
    var companionPhase: CompanionPhase {
        guard let host = store.selectedHost else { return .absent }
        switch status {
        case .none: return .absent
        case .unpaired: return .unpaired
        case .connecting: return .connecting
        case .unreachable: return .unreachable
        case .connected:
            guard connectedHostID == host.uuid else { return .connecting }
            return .connected(libraryLoaded: loadedHostID == host.uuid)
        }
    }

    /// A PC was selected: its Sunlight, if it has one, is given a few
    /// seconds before Sunshine's apps are shown instead.
    private func startWaiting() {
        waitStart = Date()
        waitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuildItems() }
        waitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LibrarySource.waitLimit + 0.05, execute: work)
    }

    /// Sunlight replaces Sunshine's app list: while it is usable, only its
    /// games are shown (no Sunshine app, merged or not; they stream through
    /// the app Sunlight names). Otherwise Sunshine's apps, as before.
    private func rebuildItems() {
        guard let host = store.selectedHost else {
            items = []
            itemIndex = [:]
            librarySource = .sunshine
            return
        }
        let source = LibrarySource.choose(companionPhase, waited: Date().timeIntervalSince(waitStart))
        let result: [GameItem]
        switch source {
        case .sunlight: result = games.map { GameItem(remote: $0, hostID: host.uuid) }
        case .waiting: result = []
        case .sunshine: result = store.games.map { GameItem(app: $0) }
        }
        if librarySource != source { librarySource = source }
        items = result
        itemIndex = Dictionary(result.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
    }

    func item(hostID: String, id: String) -> GameItem? {
        guard hostID == store.selectedHostID, let i = itemIndex[id], items.indices.contains(i) else {
            // Another PC's Sunshine app (its page opened from elsewhere).
            return store.game(hostID: hostID, appID: id).map { GameItem(app: $0) }
        }
        return items[i]
    }

    func item(for key: SunlightGameKey) -> GameItem? {
        if let item = items.first(where: { $0.key == key }) { return item }
        // Desktop or Big Picture started through Sunlight.
        guard let hostID, let shortcut = shortcuts?.first(where: { $0.key == key }) else { return nil }
        return GameItem(remote: shortcut, hostID: hostID)
    }

    /// What a top-bar button launches: Sunlight's shortcut while the PC's
    /// Sunlight is connected and lists "shortcuts", else Sunshine's app.
    func modeTarget(_ button: ModeButton) -> ModeTarget {
        let connected = hostID != nil && isConnected && connectedHostID == hostID
        return SunlightShortcuts.target(for: button, shortcuts: SunlightShortcuts.usable(shortcuts, connected: connected,
                                                                                       features: info?.features))
    }

    /// The Sunshine app that starts queued games, if the PC has it.
    var launcherApp: TemporaryApp? {
        guard let host = store.selectedHost else { return nil }
        let name = GameItem.matchKey(record?.sunshineApp ?? Self.defaultSunshineApp)
        return host.appList.compactMap { $0 as? TemporaryApp }.first { GameItem.matchKey($0.name ?? "") == name }
    }

    func isLauncherApp(_ app: TemporaryApp?) -> Bool {
        guard let app, isConnected else { return false }
        return app === launcherApp
    }

    /// The live session of a game started through Sunlight.
    func session(for key: SunlightGameKey) -> SunlightSession? {
        sessions.last { $0.key == key && $0.isLive }
    }

    /// GET /v1/sessions: the live session of a game, fresh (the launch
    /// screen's backstop for game.started and game.ready).
    @MainActor
    /// GET /v1/sessions, nil when it fails (an ended session is no longer
    /// listed: the launch screen tells "gone" from "no answer").
    func fetchSessions() async -> [SunlightSession]? {
        guard let client, let list = try? await client.sessions().sessions ?? [], self.client === client else { return nil }
        sessions = list
        return list
    }

    /// The game a running "Sunlight" stream shows.
    var sessionItem: GameItem? {
        guard let session = sessions.last(where: { $0.isLive }) else { return nil }
        return item(for: session.key)
    }

    /// "Steam", "Custom games"...
    func providerName(_ id: String) -> String {
        providerNames[id] ?? (id == "steam" ? "Steam" : id.capitalized)
    }

    func download(for item: GameItem) -> SunlightDownload? {
        item.key.flatMap { downloads[$0] }
    }

    func capabilities(for item: GameItem) -> SunlightCapabilities? {
        item.remote.flatMap { capabilities[$0.provider] }
    }

    /// The runtimes being installed for this game (Steam Linux Runtime):
    /// lines under its download, never cards of their own.
    func dependencies(for item: GameItem) -> [SunlightDownload] {
        guard let key = item.key else { return [] }
        return SunlightDownloads.dependencies(of: key, in: Array(downloads.values))
    }

    /// Whether the game was installed before (an uninstall) or not (a
    /// cancelled download): "Désinstallation" or "Annulation".
    func installed(_ key: SunlightGameKey) -> Bool? {
        (details[key] ?? games.first { $0.key == key })?.installed
    }

    /// The banner on Accueil, Téléchargements and the game pages: the PC
    /// waiting for a click, open questions, waits the server explains.
    var notices: [SunlightNotice] {
        (hostNotice.map { [$0] } ?? []) + SunlightDownloads.notices(Array(downloads.values), attention: attention,
                                  prompts: supports(SunlightPrompts.feature) ? prompts.open : [],
                                  installed: { self.installed($0) })
    }

    /// Sunshine broken on the selected PC: Sunlight says so
    /// (`sunshine.status`), or a background refresh got a bad reply.
    var hostNotice: SunlightNotice? {
        guard let hostID = store.selectedHostID else { return nil }
        let pc = store.selectedHost?.name ?? "le PC"
        let canRestart = canRestartSunshine
        if let status = sunshine, status.isTrouble || status.state == .restarting {
            let title = status.state == .restarting ? "Sunshine redémarre sur \(pc)"
                : status.state == .down ? "Sunshine est arrêté sur \(pc)" : "Sunshine répond mal sur \(pc)"
            let message = status.state == .restarting ? (status.reason ?? "Il revient dans quelques secondes.")
                : status.reason ?? (canRestart ? "Touche pour le redémarrer." : "Redémarre Sunshine sur le PC.")
            return SunlightNotice(key: nil, kind: .sunshine(hostID: hostID, canRestart: canRestart), title: title, message: message)
        }
        if let issue = store.selectedHostIssue {
            // Background refreshes: the action, what went wrong, a tap for
            // the details (and Sunshine's restart).
            return SunlightNotice(key: nil, kind: .sunshine(hostID: hostID, canRestart: canRestart),
                                  title: "Sunshine répond mal sur \(pc)",
                                  message: (issue.action.map { "\($0) : " } ?? "") + issue.title + ". Touche pour les détails.")
        }
        return nil
    }

    func notice(for item: GameItem) -> SunlightNotice? {
        guard let key = item.key else { return nil }
        return notices.first { $0.key == key }
    }

    /// Tap on a notice: a question opens again; a download opens its game.
    func act(on notice: SunlightNotice) -> GameItem? {
        if let id = notice.promptID {
            reopenPrompt(id)
            return nil
        }
        if case .sunshine(let hostID, _) = notice.kind {
            // The details, with "Redémarrer Sunshine" when Sunlight can.
            if let issue = store.hostIssues[hostID] {
                store.present(issue, hostID: hostID, retry: { [weak self] in self?.store.refreshSelected(userInitiated: true) })
            } else {
                store.presentRestart(hostID: hostID)
            }
            return nil
        }
        return notice.key.flatMap { key in items.first { $0.key == key } }
    }

    var activeDownloads: [SunlightDownload] {
        SunlightDownloads.visible(Array(downloads.values)).filter { $0.state?.isActive ?? true }
            .sorted { ($0.requestedAt ?? .distantPast, $0.name ?? "") < ($1.requestedAt ?? .distantPast, $1.name ?? "") }
    }

    // MARK: Artwork

    /// Where to load an artwork value of Sunlight from: a public URL, or
    /// a path on the server, fetched with the token.
    func artworkSource(_ value: String?) -> (url: URL, fetch: ((URL) async throws -> Data)?)? {
        guard let client = client ?? artworkClient, let url = client.resolve(value) else { return nil }
        guard client.isServerURL(url) else { return (url, nil) }
        return (url, { [weak self] url in
            // The live client when there is one: the kept one may be stale.
            let current = await MainActor.run { self?.client ?? self?.artworkClient }
            guard let current else { throw SunlightError.transport("Sunlight injoignable") }
            return try await current.data(at: url)
        })
    }

    // MARK: Game pages

    func loadDetails(_ key: SunlightGameKey) {
        guard details[key] == nil, let client else { return }
        Task { @MainActor in
            guard let game = try? await client.game(key, language: "fr"), self.client === client else { return }
            var full = game
            // Keep the live state the events gave meanwhile.
            if let current = self.games.first(where: { $0.key == key }) {
                full.state = current.state
                full.progress = current.progress
            }
            self.details[key] = full
        }
    }

    // MARK: Actions

    func install(_ item: GameItem) { perform(item, "install", success: "Installation de \(item.name) demandée") { try await $0.install($1) } }
    func uninstall(_ item: GameItem) { perform(item, "uninstall", success: "Désinstallation de \(item.name) demandée") { try await $0.uninstall($1) } }
    /// The download stays until the server says it is gone: Steam removes a
    /// partial download later (`uninstalling`, with a hint), not at once.
    func cancel(_ item: GameItem) {
        guard let key = item.key, let client, !busy.contains(key) else { return }
        busy.insert(key)
        Task { @MainActor in
            defer { self.busy.remove(key) }
            do {
                let answer = try await client.cancel(key)
                let after = SunlightDownloads.afterCancel(self.downloads[key], answer: answer)
                self.downloads[key] = after
                if let state = after?.state { self.attention.stateChanged(key, to: state) } else { self.attention.gone(key) }
                self.patch(key) { game in
                    game.state = after?.state ?? .notInstalled
                    game.progress = after?.progress
                }
                if let after {
                    self.store.show(SunlightDownloads.hint(after) ?? "Annulation de \(item.name) en cours sur le PC")
                } else {
                    self.store.show("Installation de \(item.name) annulée")
                }
                self.scheduleRefresh(after: 1.5)
            } catch {
                if let error = error as? SunlightError, error.code == "busy" {
                    // Steam: cancelling the update of an installed game would uninstall it.
                    self.store.show("Sur Steam, annuler cette mise à jour désinstallerait le jeu : laisse-la finir, ou désinstalle-le.", error: true)
                } else {
                    self.report(error, action: "Annulation de \(item.name)", request: "POST \(Self.path(key, "cancel"))") {
                        self.cancel(item)
                    }
                }
            }
        }
    }
    func pause(_ item: GameItem) { perform(item, "pause") { try await $0.pause($1) } }
    func resume(_ item: GameItem) { perform(item, "resume") { try await $0.resume($1) } }
    func update(_ item: GameItem) { perform(item, "update", success: "Mise à jour de \(item.name) demandée") { try await $0.update($1) } }

    func setFavorite(_ item: GameItem, _ on: Bool) {
        setMark(item) { try await $0.setFavorite($1, on) }
    }

    func setHidden(_ item: GameItem, _ on: Bool) {
        setMark(item) { try await $0.setHidden($1, on) }
        store.show(on ? "\(item.name) est masqué de la bibliothèque" : "\(item.name) est de nouveau visible")
    }

    private func setMark(_ item: GameItem, _ call: @escaping (SunlightClient, SunlightGameKey) async throws -> SunlightMarks) {
        guard let key = item.key, let client else { return }
        Task { @MainActor in
            do {
                let marks = try await call(client, key)
                self.patch(key) { $0.favorite = marks.favorite; $0.hidden = marks.hidden }
            } catch {
                self.report(error)
            }
        }
    }

    /// The user gave up a launch that Sunlight had queued.
    func cancelQueuedLaunch(_ item: GameItem) {
        guard let key = item.key, let client, supports("launch_options") else { return }
        Task { try? await client.cancelLaunch(key) }
    }

    func stop(_ item: GameItem, completion: @escaping (Bool) -> Void) {
        guard let key = item.key, let client else { completion(false); return }
        Task { @MainActor in
            do {
                try await client.stop(key)
                self.patch(key) { $0.running = false }
                completion(true)
            } catch {
                self.report(error, action: "Arrêt de \(item.name)", request: "POST \(Self.path(key, "stop"))") {
                    self.stop(item) { _ in }
                }
                completion(false)
            }
        }
    }

    // MARK: Sunshine restart

    /// Sunlight can restart Sunshine on the selected PC.
    var canRestartSunshine: Bool { isConnected && supports(SunshineRestart.feature) && !sunshineNotFound }

    /// Why "Redémarrer Sunshine" is greyed now, nil when it can be asked.
    var restartBlocker: String? {
        SunshineRestartFlow.blocker(status: sunshine, streaming: store.isStreaming)
    }

    func refreshSunshine() {
        guard let client, supports(SunshineRestart.feature) else { sunshine = nil; return }
        Task { @MainActor in
            let status: SunlightSunshineStatus
            do { status = try await client.sunshineStatus() } catch {
                if self.client === client, SunshineRestart.unavailable(error) { self.sunshine = nil; self.sunshineNotFound = true }
                return
            }
            guard self.client === client else { return }
            self.sunshineNotFound = false
            self.sunshine = status
            self.restartFlow.status(status)
            if self.restartFlow.phase == .succeeded { self.restartSucceeded() }
        }
    }

    func askRestart() {
        restartFlow.ask()
        refreshSunshine()
    }

    func dismissRestart() {
        restartFlow.dismiss()
    }

    /// "Redémarrer" in the confirmation. Never while this device streams.
    func confirmRestart() {
        guard let client, canRestartSunshine, !store.isStreaming, !restartFlow.isBusy else { return }
        restartFlow.start()
        lastRestartPoll = nil
        startRestartTimer()
        #if DEBUG
        if demoRestart { finishDemoRestart(); return }
        #endif
        Task { @MainActor in
            do {
                if let status = try await client.restartSunshine() { self.sunshine = status }
            } catch {
                self.restartFlow.refused(error)
            }
            if !self.restartFlow.isBusy { self.stopRestartTimer() }
        }
    }

    private func startRestartTimer() {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.restartFlow.tick()
            if self.restartFlow.shouldPoll(lastPoll: self.lastRestartPoll) {
                // sunshine.restarted may be lost (events reconnecting).
                self.lastRestartPoll = Date()
                self.refreshSunshine()
            }
            if !self.restartFlow.isBusy { self.stopRestartTimer() }
        }
    }

    private func stopRestartTimer() {
        restartTimer?.invalidate()
        restartTimer = nil
    }

    /// Sunshine is back: read the PC and its games again.
    private func restartSucceeded() {
        stopRestartTimer()
        if store.popup == nil { store.show("Sunshine a redémarré sur \(store.selectedHost?.name ?? "le PC")") }
        store.refreshSelected()
    }

    #if DEBUG
    /// -MoonshineRestart: the restart answered locally.
    var demoRestart = false
    private func finishDemoRestart() {
        sunshine = SunlightSunshineStatus(state: .restarting, canRestart: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            self.sunshine = SunlightSunshineStatus(state: .ok)
            self.restartFlow.restarted(SunlightSunshineRestarted(ok: true))
            self.stopRestartTimer()
        }
    }

    func installDemoSunshine(_ status: SunlightSunshineStatus) {
        info?.features?.append(SunshineRestart.feature)
        sunshine = status
        demoRestart = true
    }
    #endif

    /// Queues the game on the PC; calls back with the Sunshine app to stream.
    /// How long the PC keeps a queued launch waiting for the stream
    /// ("launch_options"): room for a slow Sunshine start.
    static let launchTimeoutSeconds = 180

    /// Queues `item`; the result is the Sunshine app to stream and the
    /// other games' live sessions ("launch_options"), which Sunshine would
    /// resume instead.
    func queueLaunch(_ item: GameItem, completion: @escaping (Result<(app: String, running: [SunlightSession]), Error>) -> Void) {
        guard let key = item.key, let client, let hostID = connectedHostID else {
            completion(.failure(SunlightError.transport("Sunlight injoignable")))
            return
        }
        Task { @MainActor in
            do {
                let timeout = self.supports("launch_options") ? Self.launchTimeoutSeconds : nil
                let answer = try await client.launch(key, timeoutSeconds: timeout)
                let app = answer.sunshineApp ?? Self.defaultSunshineApp
                if self.records[hostID]?.sunshineApp != app { self.update(hostID) { $0.sunshineApp = app } }
                let running = (answer.running ?? []).filter { $0.isLive && $0.key != key }
                for session in running where !self.sessions.contains(where: { $0.id == session.id }) {
                    self.sessions.append(session)
                }
                completion(.success((app: app, running: running)))
            } catch {
                if case .unauthorized = error as? SunlightError { self.failed(error, hostID: hostID) }
                completion(.failure(error))
            }
        }
    }

    private func perform(_ item: GameItem, _ action: String, success: String? = nil,
                         _ call: @escaping (SunlightClient, SunlightGameKey) async throws -> Void) {
        guard let key = item.key, let client, !busy.contains(key) else { return }
        busy.insert(key)
        Task { @MainActor in
            defer { self.busy.remove(key) }
            do {
                try await call(client, key)
                if let success { self.store.show(success) }
                if action == "install" { self.patch(key) { if !$0.currentState.isActive { $0.state = .installRequested } } }
                if action == "uninstall" { self.patch(key) { $0.state = .uninstalling } }
                self.scheduleRefresh(after: 1.5)
            } catch {
                self.report(error, action: Self.actionLabel(action, item.name), request: "POST \(Self.path(key, action))") {
                    self.perform(item, action, success: success, call)
                }
            }
        }
    }

    /// "Installation de Hades"...
    static func actionLabel(_ action: String, _ name: String) -> String {
        switch action {
        case "install": return "Installation de \(name)"
        case "uninstall": return "Désinstallation de \(name)"
        case "pause": return "Pause de \(name)"
        case "resume": return "Reprise du téléchargement de \(name)"
        case "update": return "Mise à jour de \(name)"
        default: return name
        }
    }

    static func path(_ key: SunlightGameKey, _ action: String) -> String { "/v1/games/\(key.provider)/\(key.id)/\(action)" }

    /// The popup for a failed Sunlight request.
    func alert(for error: Error, action: String?, request: String) -> MoonshineAlert {
        let text: String? = {
            guard let error = error as? SunlightError else { return nil }
            // The app's words for codes it knows; Sunlight's (localized)
            // message otherwise.
            if case .http(_, let code, let message) = error, let message, !message.isEmpty,
               SunlightError.http(status: 0, code: code, message: nil).errorDescription == "Erreur de Sunlight" {
                return message
            }
            return error.errorDescription
        }()
        return MoonshineErrors.alert(MoonshineErrors.classify(sunlight: error), action: action, host: store.selectedHost?.name ?? record?.name,
                                     details: MoonshineErrors.details(request: request, sunlight: error), sunlightText: text)
    }

    /// A failed action the user asked for: a popup (with "Réessayer" when
    /// it may help). A revoked token goes back to pairing.
    private func report(_ error: Error, action: String, request: String, retry: (() -> Void)?) {
        if case .unauthorized = error as? SunlightError, let hostID = connectedHostID {
            failed(error, hostID: hostID)
            return
        }
        if let error = error as? SunlightError, error.status == 404 || error.status == 405 {
            store.show("Mets Sunlight à jour sur le PC pour cette action.", error: true)
            return
        }
        store.present(alert(for: error, action: action, request: request), hostID: hostID, retry: retry)
    }

    private func report(_ error: Error) {
        if case .unauthorized = error as? SunlightError, let hostID = connectedHostID {
            failed(error, hostID: hostID)
            return
        }
        if let error = error as? SunlightError, error.status == 404 || error.status == 405 {
            store.show("Mets Sunlight à jour sur le PC pour cette action.", error: true)
            return
        }
        store.show((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, error: true)
    }

    // MARK: Pairing

    /// Pairs the selected PC's companion: shows a PIN to approve on the PC.
    func startPairing() {
        guard let hostID, let record = records[hostID] else { return }
        pairingTask?.cancel()
        var machine = SunlightPairingMachine(expectedFingerprint: record.fingerprint)
        let pin = SunlightPairingMachine.makePIN()
        machine.start(pin: pin)
        pairing = machine.phase
        let client = SunlightClient(endpoint: record.endpoint, fingerprint: record.fingerprint, token: nil)
        pairingClient = client
        pairingFeatures = []
        pairingID = nil
        pairingTask = Task { @MainActor in
            do {
                // The features say whether the PIN can be withdrawn.
                let info = try await client.info()
                guard !Task.isCancelled else { return }
                self.pairingFeatures = Set(info.features ?? [])
                // Nothing pinned yet (typed address): pin the certificate
                // /v1/info vouches for.
                if record.fingerprint == nil {
                    guard let fp = normalizedFingerprint(info.fingerprint), fp == client.observedFingerprint else {
                        throw SunlightError.pinMismatch
                    }
                    client.pinnedFingerprint = fp
                    machine = SunlightPairingMachine(expectedFingerprint: fp)
                    machine.start(pin: pin)
                }
                let answer = try await client.startPairing(name: UIDevice.current.name, pin: pin)
                self.pairingID = answer.pairID
                guard !Task.isCancelled else { self.withdrawPairing(); return }
                machine.started(answer)
                self.pairing = machine.phase
                while machine.shouldPoll, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(SunlightPairingMachine.pollInterval * 1_000_000_000))
                    guard !Task.isCancelled, let id = machine.pairID else { return }
                    do {
                        machine.polled(try await client.pairStatus(id: id))
                    } catch {
                        machine.failed(error)
                    }
                    machine.tick()
                    self.pairing = machine.phase
                }
                if machine.phase.isFinished { self.pairingID = nil }
                guard !Task.isCancelled else { return }
                if case .approved(let token, let fingerprint, _) = machine.phase {
                    self.paired(hostID: hostID, token: token, fingerprint: fingerprint)
                }
            } catch {
                guard !Task.isCancelled else { return }
                machine.failed(error)
                self.pairing = machine.phase
            }
        }
    }

    func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        if pairing.pin != nil { withdrawPairing() }
        pairing = .idle
    }

    /// DELETE /v1/pair/{id}, so a PIN the user gave up on leaves the PC's
    /// pending list at once ("pair_cancel"; it expires anyway otherwise).
    private func withdrawPairing() {
        guard let id = pairingID, let client = pairingClient, pairingFeatures.contains("pair_cancel") else { return }
        pairingID = nil
        Task { try? await client.cancelPairing(id: id) }
    }

    private func paired(hostID: String, token: String, fingerprint: String?) {
        guard let record = records[hostID] else { return }
        Keychain.setToken(token, for: record.serverID)
        update(hostID) {
            $0.paired = true
            if let fingerprint { $0.fingerprint = fingerprint }
        }
        store.show("Sunlight est appairé avec \(store.hosts.first { $0.uuid == hostID }?.name ?? "le PC")")
        status = .connecting
        disconnect()
        connect()
    }

    /// Links a companion typed by hand to the selected PC, then pairs it.
    func addManually(address: String, completion: @escaping (String?) -> Void) {
        guard let host = store.selectedHost else { completion("Choisis d'abord un PC."); return }
        guard let endpoint = SunlightEndpoint(parsing: address) else { completion("Adresse invalide"); return }
        let client = SunlightClient(endpoint: endpoint, fingerprint: nil, token: nil)
        let hostID = host.uuid
        Task { @MainActor in
            do {
                let info = try await client.info()
                guard let fp = normalizedFingerprint(info.fingerprint), fp == client.observedFingerprint else {
                    throw SunlightError.pinMismatch
                }
                if let sunshineID = info.sunshineID, !sunshineID.isEmpty, sunshineID != hostID,
                   self.store.hosts.contains(where: { $0.uuid == sunshineID }) {
                    completion("Ce Sunlight tourne sur un autre de tes PC.")
                    return
                }
                if let old = self.records[hostID], old.serverID != info.id { Keychain.deleteToken(for: old.serverID) }
                self.records[hostID] = CompanionRecord(serverID: info.id, name: info.name, endpoint: endpoint, fingerprint: fp,
                                                       sunshineID: info.sunshineID, paired: false, manual: true,
                                                       version: info.version)
                self.save()
                self.status = .unpaired
                completion(nil)
                guard self.hostID == hostID else { return }
                // Typed by hand: an explicit choice, Sunshine's pairing too.
                if SunlightAuth.servesSunshineCertificate(info: info, sunshineCertificate: self.sunshineCertificate(for: hostID)) {
                    if self.sunshineOptOut.remove(info.id) != nil {
                        self.defaults.set(Array(self.sunshineOptOut), forKey: "ms.sunlight.sunshineOptOut")
                    }
                    self.pinIfUnpaired = hostID
                    self.connect()
                } else {
                    self.startPairing()
                }
            } catch {
                completion((error as? LocalizedError)?.errorDescription ?? "Sunlight introuvable à cette adresse.")
            }
        }
    }

    #if DEBUG
    /// -MoonshineClientP12 <path>: a test identity instead of Moonlight's.
    static var clientP12Override: URL?

    /// Screenshots and UI work without a PC (-MoonshineDemo -MoonshineSunlight).
    func installDemo(hostID: String, record: CompanionRecord, games: [SunlightGame], downloads: [SunlightDownload],
                     capabilities: [String: SunlightCapabilities], details: [SunlightGameKey: SunlightGame],
                     system: SunlightSystem, shortcuts: [SunlightGame]) {
        records[hostID] = record
        connectedHostID = hostID
        client = SunlightClient(endpoint: record.endpoint, fingerprint: record.fingerprint, token: nil)
        status = .connected
        info = SunlightInfo(name: record.name, id: record.serverID, version: record.version, apiVersion: 2,
                            features: ["cancel", "unpair", "activity", "marks", "libraries", "launch_options", "release_date_iso",
                                       SunlightShortcuts.feature])
        self.games = games
        self.shortcuts = shortcuts
        self.downloads = Dictionary(downloads.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
        attention.clear()
        sunshine = nil
        sunshineNotFound = false
        self.capabilities = capabilities
        providerNames = ["steam": "Steam", "lichii": "Lichii"]
        self.details = details
        self.system = system
        loadedHostID = hostID
        rebuildItems()
    }

    /// -MoonshineAttention: install.attention for a download, as received.
    func installDemoAttention(_ key: SunlightGameKey) {
        guard let download = downloads[key] else { return }
        handle(.installAttention(download))
    }

    /// -MoonshinePrompt: open prompts answered locally, nothing sent.
    private var demoPrompts = false

    func installDemoPrompts(_ list: [SunlightPrompt], later: Bool) {
        info?.features?.append(SunlightPrompts.feature)
        demoPrompts = true
        prompts.load(list)
        if later { list.forEach { prompts.later($0.id) } }
    }

    private func answerDemoPrompt(_ id: String, cancel: Bool) -> Bool {
        guard demoPrompts else { return false }
        let game = prompts.prompt(id)?.gameKey
        prompts.finish(id, error: nil)
        if let game {
            if cancel {
                downloads[game] = nil
                patch(game) { $0.state = .notInstalled }
            } else {
                downloads[game]?.promptID = nil
                downloads[game]?.state = .queued
                patch(game) { $0.state = .queued }
            }
        }
        return true
    }
    #endif

    /// Unpairs: revokes the token on the PC when the server can, forgets it.
    func forget() {
        guard let hostID, let record = records[hostID] else { return }
        let action = SunlightAuth.forgetAction(mode: authMode ?? record.auth,
                                               hasToken: Keychain.token(for: record.serverID) != nil,
                                               supportsUnpair: supports("unpair"))
        switch action {
        case .revokeToken:
            if let client { Task { try? await client.unpair() } }
        case .localOnly(let sunshine):
            // Sunshine's pairing lets this device in: DELETE /v1/pair would
            // answer 409 sunshine_paired. Stop using it here, and do not
            // let discovery bring it back through Sunshine.
            if sunshine {
                sunshineOptOut.insert(record.serverID)
                defaults.set(Array(sunshineOptOut), forKey: "ms.sunlight.sunshineOptOut")
            }
        }
        Keychain.deleteToken(for: record.serverID)
        records[hostID] = nil
        save()
        selectedHostChanged()
        if action == .localOnly(sunshine: true) {
            store.show("Sunlight n'est plus utilisé ici. Cet appareil reste appairé dans Sunshine : retire-le dans Sunshine pour lui couper l'accès.")
        } else {
            store.show("Sunlight oublié pour ce PC")
        }
    }

    /// The selected PC's companion was forgotten while Sunshine's pairing
    /// let it in: it can be used through it again.
    var canUseSunshinePairing: Bool {
        guard let hostID, let record = records[hostID] else { return false }
        return sunshineOptOut.contains(record.serverID) && sunshineCertificate(for: hostID) != nil
    }

    func useSunshinePairing() {
        guard let hostID, let record = records[hostID] else { return }
        sunshineOptOut.remove(record.serverID)
        defaults.set(Array(sunshineOptOut), forKey: "ms.sunlight.sunshineOptOut")
        disconnect()
        connect()
    }
}
