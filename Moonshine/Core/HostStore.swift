//
//  HostStore.swift
//  Moonshine
//
//  The bridge to Moonlight's engine: saved PCs, discovery, pairing, the
//  game list and box art. Ported from MainFrameViewController, without UI.
//

import SwiftUI

enum PairingState: Equatable {
    case idle
    case contacting(String)
    case showPIN(String, host: String)
    case failed(String)
}

/// An error popup (one per user action), or Sunshine's restart asked
/// from the host's menu (`alert` nil).
struct ErrorPopup: Identifiable {
    let id = UUID()
    var alert: MoonshineAlert?
    /// The PC it is about: its Sunlight may restart Sunshine.
    var hostID: String?
    /// "Réessayer": the same action again.
    var retry: (() -> Void)?
    /// After Sunshine restarted: "Relancer <jeu>".
    var relaunch: GameItem?
}

extension SunshineReply {
    /// What Moonlight's HttpResponse (or AppListResponse) holds.
    init(_ response: Response) {
        let http = response.httpStatusCode ?? 0
        self.init(statusCode: response.statusCode, statusMessage: response.statusMessage, httpStatus: http, body: response.data)
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var isError = false
}

final class HostStore: NSObject, ObservableObject {
    @Published private(set) var hosts: [TemporaryHost] = []
    @Published private(set) var selectedHostID: String?
    @Published private(set) var games: [TemporaryApp] = []
    @Published private(set) var isLoadingGames = false
    @Published private(set) var artVersion = 0
    @Published var pairing: PairingState = .idle
    @Published var toast: Toast?
    /// The error popup shown now (ErrorSheet); one at a time.
    @Published var popup: ErrorPopup?
    /// Trouble seen by background refreshes (serverinfo, game list), per
    /// host: a banner, never a popup. Cleared when the host answers again.
    @Published private(set) var hostIssues: [String: MoonshineAlert] = [:]
    /// When the game list last came back from the PC.
    @Published private(set) var lastSync: Date?
    /// The game being launched, shown over the interface until the stream
    /// view takes over.
    @Published var launching: GameItem?
    /// Set while Sunlight queues the game on the PC, before the stream.
    @Published var queueingOnPC = false
    /// Set while the launch closes the app already running on the PC.
    @Published var closingName: String?
    /// A launch waiting for the user to close the app running on the PC.
    @Published var switchRequest: SwitchRequest?

    private var discovery: DiscoveryManager?
    private var assets: AppAssetManager?
    private var clientCert: Data?
    private let opQueue = OperationQueue()
    private var hostSet: [String: TemporaryHost] = [:]
    private var started = false
    private var pairingHost: TemporaryHost?
    private let defaults = UserDefaults.standard

    var selectedHost: TemporaryHost? {
        guard let id = selectedHostID else { return nil }
        return hosts.first { $0.uuid == id }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        CryptoManager.generateKeyPairUsingSSL()
        _ = IdManager.getUniqueId()
        clientCert = CryptoManager.readCertFromFile()
        assets = AppAssetManager(callback: self)

        for case let host as TemporaryHost in DataManager().getHosts() {
            if host.activeAddress == nil {
                host.activeAddress = host.localAddress ?? host.externalAddress ?? host.address ?? host.ipv6Address
            }
            hostSet[host.uuid] = host
        }
        publishHosts()
        discovery = DiscoveryManager(hosts: Array(hostSet.values), andCallback: self)
        selectedHostID = defaults.string(forKey: "ms.selectedHost")
        if selectedHostID == nil || selectedHost == nil { selectedHostID = hosts.first?.uuid }
        if let host = selectedHost { loadCachedGames(for: host) }
        discovery?.startDiscovery()
        if let host = selectedHost { refresh(host, userInitiated: false) }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(enteredForeground),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(enteredBackground),
                           name: UIApplication.willResignActiveNotification, object: nil)
    }

    private(set) var isStreaming = false

    @objc private func enteredForeground() {
        guard started, !isStreaming else { return }
        discovery?.resetDiscoveryState()
        discovery?.startDiscovery()
        if let host = selectedHost, host.pairState == .paired { refresh(host, userInitiated: false) }
    }

    @objc private func enteredBackground() {
        guard !isStreaming else { return }
        // Cancelled requests close their connection on URLSession's threads:
        // keep the app running until they are done, else a TLS connection to
        // Sunshine may stay open, never read, while the app is suspended.
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let endTask = {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "Stop requests", expirationHandler: endTask)
        let stopped = BlockOperation(block: endTask)
        let cancelled: [Operation] = (assets?.stopRetrieving() ?? []) + (discovery?.stopDiscovery() ?? [])
        for operation in cancelled {
            stopped.addDependency(operation)
        }
        OperationQueue.main.addOperation(stopped)
    }

    func streamWillStart() {
        isStreaming = true
        assets?.stopRetrieving()
        discovery?.stopDiscovery()
    }

    func streamDidEnd() {
        isStreaming = false
        discovery?.startDiscovery()
        // Server info tells which game is still running.
        if let host = selectedHost { refresh(host, userInitiated: false) }
    }

    // MARK: Hosts

    private func publishHosts() {
        hosts = hostSet.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func select(_ host: TemporaryHost) {
        selectedHostID = host.uuid
        defaults.set(host.uuid, forKey: "ms.selectedHost")
        loadCachedGames(for: host)
        refresh(host, userInitiated: true)
    }

    func cycleHost(by step: Int) {
        guard hosts.count > 1 else { return }
        let index = hosts.firstIndex { $0.uuid == selectedHostID } ?? 0
        select(hosts[(index + step + hosts.count) % hosts.count])
    }

    func addHost(address: String, completion: @escaping (Bool) -> Void) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, let discovery else { completion(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            discovery.discoverHost(address) { host, error in
                DispatchQueue.main.async {
                    if let host {
                        self.hostSet[host.uuid] = host
                        self.publishHosts()
                        self.select(host)
                        completion(true)
                    } else {
                        self.show(error ?? "PC introuvable à cette adresse.", error: true)
                        completion(false)
                    }
                }
            }
        }
    }

    func remove(_ host: TemporaryHost) {
        discovery?.removeHost(fromDiscovery: host)
        DataManager().remove(host)
        hostSet[host.uuid] = nil
        publishHosts()
        if selectedHostID == host.uuid {
            selectedHostID = hosts.first?.uuid
            games = []
            if let next = selectedHost { select(next) }
        }
    }

    func wake(_ host: TemporaryHost) {
        WakeOnLanManager.wake(host)
        show("Signal de réveil envoyé à \(host.name)")
    }

    // MARK: Server info, pairing, game list

    /// Port of hostClicked: fetch server info, then pair or load the games.
    /// `force`: asks the PC even when discovery marked it offline (after a
    /// bad reply, which marks it so, or Sunshine's restart).
    func refresh(_ host: TemporaryHost, userInitiated: Bool, force: Bool = false) {
        if host.state == .online, host.pairState == .paired, !host.appList.isEmpty, userInitiated {
            fetchGames(for: host, userInitiated: true)
            return
        }
        if userInitiated { isLoadingGames = true }
        DispatchQueue.global(qos: .userInitiated).async {
            var waited = 0
            while host.state == .unknown && waited < 8 {
                sleep(1)
                waited += 1
            }
            guard host.state == .online || (force && host.activeAddress != nil) else {
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    self.objectWillChange.send()
                }
                return
            }
            let http = HttpManager(host: host)!
            let info = ServerInfoResponse()
            self.discovery?.pauseDiscovery(for: host)
            http.executeRequestSynchronously(HttpRequest(for: info, with: http.newServerInfoRequest(false),
                                                         fallbackError: 401, fallbackRequest: http.newHttpServerInfoRequest()))
            self.discovery?.resumeDiscovery(for: host)
            guard info.isStatusOk() else {
                let reply = SunshineReply(info)
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    host.state = .offline
                    self.objectWillChange.send()
                    self.failed(reply, request: "serverinfo", action: "Connexion à \(host.name)", host: host,
                                userInitiated: userInitiated) { self.refresh(host, userInitiated: true, force: true) }
                }
                return
            }
            info.populateHost(host)
            DispatchQueue.main.async { self.recovered(host) }
            if host.pairState == .paired {
                self.fetchGames(for: host, userInitiated: userInitiated)
            } else if userInitiated {
                self.pair(host, http: http)
            } else {
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    self.objectWillChange.send()
                }
            }
        }
    }

    private func pair(_ host: TemporaryHost, http: HttpManager) {
        DispatchQueue.main.async {
            self.isLoadingGames = false
            self.pairingHost = host
            self.pairing = .contacting(host.name)
        }
        discovery?.stopDiscoveryBlocking()
        opQueue.addOperation(PairManager(manager: http, clientCert: clientCert, callback: self))
    }

    /// The selected PC again (after Sunshine restarted, "Réessayer").
    func refreshSelected(userInitiated: Bool = false) {
        guard let host = selectedHost else { return }
        refresh(host, userInitiated: userInitiated, force: true)
    }

    func startPairing(_ host: TemporaryHost) {
        refresh(host, userInitiated: true)
    }

    func cancelPairing() {
        pairing = .idle
        pairingHost = nil
        opQueue.cancelAllOperations()
        discovery?.startDiscovery()
    }

    private func loadCachedGames(for host: TemporaryHost) {
        games = sortedGames(host)
    }

    /// `userInitiated`: a failure is a popup, else a banner on the host.
    private func fetchGames(for host: TemporaryHost, userInitiated: Bool = false) {
        DispatchQueue.main.async {
            if host.uuid == self.selectedHostID {
                self.loadCachedGames(for: host)
                self.isLoadingGames = self.games.isEmpty
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            self.discovery?.pauseDiscovery(for: host)
            let response = ConnectionHelper.getAppList(for: host)
            self.discovery?.resumeDiscovery(for: host)
            DispatchQueue.main.async {
                self.isLoadingGames = false
                guard let response, response.isStatusOk(), let list = response.getAppList() else {
                    let reply = response.map { SunshineReply($0) } ?? SunshineReply(statusCode: 0)
                    self.failed(reply, request: "applist", action: "Liste des jeux", host: host,
                                userInitiated: userInitiated) { self.fetchGames(for: host, userInitiated: true) }
                    return
                }
                self.recovered(host)
                self.merge(list, into: host)
                self.lastSync = Date()
                if host.uuid == self.selectedHostID {
                    self.loadCachedGames(for: host)
                    self.assets?.stopRetrieving()
                    // In the background, the download could be suspended
                    // midway; coming back refreshes the list and the art.
                    if UIApplication.shared.applicationState == .active {
                        self.assets?.retrieveAssets(from: host)
                    }
                }
            }
        }
    }

    /// Port of updateApplist:forHost:.
    private func merge(_ newList: Set<AnyHashable>, into host: TemporaryHost) {
        let database = DataManager()
        let incoming = newList.compactMap { $0 as? TemporaryApp }
        var current = host.appList.compactMap { $0 as? TemporaryApp }
        for app in incoming {
            if let saved = current.first(where: { $0.id == app.id }) {
                saved.name = app.name
                saved.hdrSupported = app.hdrSupported
            } else {
                app.host = host
                current.append(app)
            }
        }
        let incomingIDs = Set(incoming.compactMap { $0.id })
        for app in current where !incomingIDs.contains(app.id ?? "") {
            database.remove(app)
        }
        current.removeAll { !incomingIDs.contains($0.id ?? "") }
        host.appList = Set(current)
        database.updateApps(forExisting: host)
    }

    private func sortedGames(_ host: TemporaryHost) -> [TemporaryApp] {
        let apps = host.appList.compactMap { $0 as? TemporaryApp }.filter { !$0.hidden }
        return apps.sorted { a, b in
            let pa = lastPlayed(a), pb = lastPlayed(b)
            if pa != pb { return pa > pb }
            return (a.name ?? "").localizedCaseInsensitiveCompare(b.name ?? "") == .orderedAscending
        }
    }

    func setHidden(_ app: TemporaryApp, hidden: Bool) {
        guard let host = app.host else { return }
        app.hidden = hidden
        DataManager().updateApps(forExisting: host)
        if host.uuid == selectedHostID { loadCachedGames(for: host) }
    }

    // MARK: Games

    func game(hostID: String, appID: String) -> TemporaryApp? {
        hosts.first { $0.uuid == hostID }?.appList.compactMap { $0 as? TemporaryApp }.first { $0.id == appID }
    }

    func runningGame(on host: TemporaryHost) -> TemporaryApp? {
        host.appList.compactMap { $0 as? TemporaryApp }.first { $0.id == host.currentGame }
    }

    /// Desktop and Steam Big Picture: modes, closed without asking.
    static func isModeApp(named name: String?) -> Bool {
        SunlightShortcuts.isModeName(name)
    }

    func isRunning(_ app: TemporaryApp) -> Bool {
        guard let host = app.host, let id = app.id else { return false }
        return host.currentGame == id
    }

    func lastPlayed(_ app: TemporaryApp) -> Double {
        defaults.double(forKey: "ms.played.\(app.host?.uuid ?? "").\(app.id ?? "")")
    }

    /// The last session started from Moonshine, or the one Sunlight
    /// reports (Steam knows games played from elsewhere), whichever is later.
    func lastPlayed(_ item: GameItem) -> Double {
        let local = defaults.double(forKey: "ms.played.\(item.hostID).\(item.id)")
        let remote = SunlightJSON.valid(item.remote?.lastPlayed)?.timeIntervalSince1970 ?? 0
        return max(local, remote)
    }

    func markPlayed(_ item: GameItem) {
        defaults.set(Date().timeIntervalSince1970, forKey: "ms.played.\(item.hostID).\(item.id)")
        objectWillChange.send()   // the home sorts by last played
    }

    func boxArt(for app: TemporaryApp) -> UIImage? {
        BoxArtCache.shared.image(for: app)
    }

    /// Port of the quit action. Calls back on the main thread. A failure
    /// shows a popup; `retry` is its "Réessayer" (default: quit again).
    func quit(_ app: TemporaryApp, action: String = "Quitter le jeu", retry: (() -> Void)? = nil,
              completion: @escaping (Bool) -> Void) {
        guard let host = app.host else { completion(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let http = HttpManager(host: host)!
            let quit = HttpResponse()
            self.discovery?.pauseDiscovery(for: host)
            http.executeRequestSynchronously(HttpRequest(for: quit, with: http.newQuitAppRequest()))
            var ok = quit.statusCode == 200
            var failure: (reply: SunshineReply, request: String)?
            if !ok { failure = (SunshineReply(quit), "cancel") }
            if ok {
                let info = ServerInfoResponse()
                http.executeRequestSynchronously(HttpRequest(for: info, with: http.newServerInfoRequest(false),
                                                             fallbackError: 401, fallbackRequest: http.newHttpServerInfoRequest()))
                if !info.isStatusOk() {
                    ok = false
                    failure = (SunshineReply(info), "serverinfo")
                } else if (info.getStringTag("state") ?? "").hasSuffix("_SERVER_BUSY") {
                    ok = false
                } else {
                    info.populateHost(host)
                }
            }
            self.discovery?.resumeDiscovery(for: host)
            DispatchQueue.main.async {
                if ok {
                    host.currentGame = "0"
                    self.objectWillChange.send()
                } else if let failure, MoonshineErrors.classify(failure.reply) != nil {
                    // A reply Sunshine should not give (empty, broken, an
                    // error status) or no answer at all.
                    self.failed(failure.reply, request: failure.request, action: action, host: host, userInitiated: true,
                                retry: retry ?? { self.quit(app, action: action) { _ in } })
                } else {
                    self.show("Impossible de quitter le jeu. S'il a été lancé depuis un autre appareil, quitte-le depuis celui-ci.", error: true)
                }
                completion(ok)
            }
        }
    }

    #if DEBUG
    /// Screenshots and UI work without a PC (launch argument -MoonshineDemo).
    /// -MoonshineError banner: a background refresh that went wrong.
    func installDemoIssue(_ alert: MoonshineAlert, hostID: String) {
        hostIssues[hostID] = alert
    }

    func installDemo(_ demoHosts: [TemporaryHost], selected: TemporaryHost) {
        started = true
        hostSet = Dictionary(demoHosts.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        publishHosts()
        selectedHostID = selected.uuid
        loadCachedGames(for: selected)
    }
    #endif

    // MARK: Errors

    /// A failed Sunshine request: a popup when the user asked for it,
    /// else a banner on the host until it answers again.
    func failed(_ reply: SunshineReply, request: String, action: String, host: TemporaryHost,
                userInitiated: Bool, retry: (() -> Void)?) {
        guard let issue = MoonshineErrors.classify(reply) else { return }
        let alert = MoonshineErrors.alert(issue, action: action, host: host.name,
                                          details: MoonshineErrors.details(request: request, reply: reply))
        if userInitiated {
            present(alert, hostID: host.uuid, retry: retry)
        } else if case .unreachable = issue {
            // An unreachable PC shows as offline already.
        } else {
            hostIssues[host.uuid] = alert
        }
    }

    /// The host answered: its banner goes.
    func recovered(_ host: TemporaryHost) {
        if hostIssues[host.uuid] != nil { hostIssues[host.uuid] = nil }
    }

    /// Shows the popup, unless one is up already (one per action).
    func present(_ alert: MoonshineAlert, hostID: String?, retry: (() -> Void)? = nil, relaunch: GameItem? = nil) {
        guard popup == nil else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            popup = ErrorPopup(alert: alert, hostID: hostID, retry: canRetry(alert) ? retry : nil, relaunch: relaunch)
        }
    }

    private func canRetry(_ alert: MoonshineAlert) -> Bool { alert.canRetry }

    /// "Redémarrer Sunshine" from the host's menu.
    func presentRestart(hostID: String) {
        guard popup == nil else { return }
        withAnimation(.easeInOut(duration: 0.2)) { popup = ErrorPopup(alert: nil, hostID: hostID) }
    }

    func dismissPopup() {
        withAnimation(.easeInOut(duration: 0.2)) { popup = nil }
    }

    /// The selected host's background trouble, for the banner.
    var selectedHostIssue: MoonshineAlert? { selectedHostID.flatMap { hostIssues[$0] } }

    func show(_ text: String, error: Bool = false) {
        withAnimation { toast = Toast(text: text, isError: error) }
    }
}

// MARK: - Moonlight callbacks

extension HostStore: DiscoveryCallback {
    func updateAllHosts(_ hosts: [Any]!) {
        let list = (hosts ?? []).compactMap { $0 as? TemporaryHost }
        DispatchQueue.main.async {
            let wasEmpty = self.selectedHost == nil
            self.hostSet = Dictionary(list.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
            self.publishHosts()
            if wasEmpty, let first = self.hosts.first {
                self.select(first)
            } else if let host = self.selectedHost, host.state == .online, host.pairState == .paired,
                      self.games.isEmpty, !self.isLoadingGames, self.pairing == .idle {
                self.fetchGames(for: host)
            }
        }
    }
}

extension HostStore: PairCallback {
    func startPairing(_ PIN: String!) {
        // Must be synchronous: a failure callback can follow right away.
        DispatchQueue.main.sync {
            self.pairing = .showPIN(PIN ?? "", host: self.pairingHost?.name ?? "")
        }
    }

    func pairSuccessful(_ serverCert: Data!) {
        DispatchQueue.main.async {
            guard let host = self.pairingHost else { return }
            host.serverCert = serverCert
            host.pairState = .paired
            DataManager().update(host)
            self.pairing = .idle
            self.pairingHost = nil
            self.discovery?.startDiscovery()
            self.show("\(host.name) est appairé")
            self.fetchGames(for: host, userInitiated: true)
        }
    }

    func pairFailed(_ message: String!) {
        DispatchQueue.main.async {
            self.pairing = .failed(message ?? "L'appairage a échoué")
            self.pairingHost = nil
            self.discovery?.startDiscovery()
        }
    }

    func alreadyPaired() {
        DispatchQueue.main.async {
            guard let host = self.pairingHost else { return }
            self.pairing = .idle
            self.pairingHost = nil
            self.discovery?.startDiscovery()
            self.fetchGames(for: host, userInitiated: true)
        }
    }
}

extension HostStore: AppAssetCallback {
    func receivedAsset(for app: TemporaryApp!) {
        if let app { BoxArtCache.shared.invalidate(app) }
        DispatchQueue.main.async { self.artVersion += 1 }
    }
}

/// Decoded box art, read from the files AppAssetManager saves.
final class BoxArtCache {
    static let shared = BoxArtCache()
    private let cache = NSCache<NSString, UIImage>()
    private var missing = Set<String>()
    private let lock = NSLock()

    func image(for app: TemporaryApp) -> UIImage? {
        guard let path = AppAssetManager.boxArtPath(for: app) else { return nil }
        if let image = cache.object(forKey: path as NSString) { return image }
        lock.lock(); defer { lock.unlock() }
        if missing.contains(path) { return nil }
        guard let image = UIImage(contentsOfFile: path) else {
            missing.insert(path)
            return nil
        }
        cache.setObject(image, forKey: path as NSString)
        return image
    }

    func invalidate(_ app: TemporaryApp) {
        guard let path = AppAssetManager.boxArtPath(for: app) else { return }
        lock.lock(); missing.remove(path); lock.unlock()
        cache.removeObject(forKey: path as NSString)
    }
}

/// "Fermer <running> pour lancer <item> ?"
struct SwitchRequest {
    let item: GameItem
    /// The running game, or nil when the PC runs an app it does not list.
    let running: GameItem?
    let bitrateKbps: Int?
}
