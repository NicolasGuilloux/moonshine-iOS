//
//  StreamLauncher.swift
//  Moonshine
//
//  Starts a stream with Moonlight's stream view, in landscape, and gives
//  the controllers back to the menus when it ends.
//

import UIKit

final class RootNavigationController: UINavigationController, UINavigationControllerDelegate {
    /// True while streaming: the stream view lays itself out in landscape.
    var landscapeOnly = false {
        didSet { setNeedsUpdateOfSupportedInterfaceOrientations() }
    }
    var onReturnToRoot: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if landscapeOnly { return .landscape }
        return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
    override var childForHomeIndicatorAutoHidden: UIViewController? { topViewController }
    override var childForStatusBarHidden: UIViewController? { topViewController }
    override var childForScreenEdgesDeferringSystemGestures: UIViewController? { topViewController }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        if viewController === viewControllers.first {
            onReturnToRoot?()
            onReturnToRoot = nil
        }
    }
}

final class StreamLauncher {
    weak var navigation: RootNavigationController?
    let store: HostStore
    let prefs: StreamPrefs
    let companion: CompanionStore

    init(store: HostStore, prefs: StreamPrefs, companion: CompanionStore) {
        self.store = store
        self.prefs = prefs
        self.companion = companion
    }

    private var pending: DispatchWorkItem?
    /// Bumped on cancel, so a quit that returns late does not launch.
    private var generation = 0

    /// A Sunshine app of the top bar (Desktop, Big Picture), without a
    /// Sunlight that offers them as shortcuts.
    func launch(_ app: TemporaryApp, bitrateKbps: Int? = nil) {
        launch(GameItem(app: app), bitrateKbps: bitrateKbps)
    }

    /// Big Picture or Desktop from the top bar: Sunlight's shortcut while
    /// the PC's Sunlight is connected and lists it (queued, then streamed
    /// like a Sunlight game), else Sunshine's app of the same name.
    func launchMode(_ button: ModeButton) {
        switch companion.modeTarget(button) {
        case .sunlight(let shortcut):
            guard let hostID = store.selectedHostID else { return }
            launch(GameItem(remote: shortcut, hostID: hostID))
        case .sunshine:
            if let app = button == .bigPicture ? store.bigPictureApp : store.desktopApp { launch(app) }
        case .hidden:
            break
        }
    }

    #if DEBUG
    /// -MoonshineNoStream: stops where the stream would open (live checks
    /// without a real Sunshine), saying which Sunshine app it would stream.
    static var dryRun = false
    #endif

    /// Shows the launch screen, then opens the stream. The launch screen
    /// stays a moment so it can be cancelled before anything starts.
    ///
    /// Sunshine resumes the running app instead of launching another one,
    /// with that app's resolution. So another running app is closed first:
    /// Desktop and Big Picture right away, anything else once confirmed.
    ///
    /// A game only Sunlight knows is queued on the PC first, then streamed
    /// through Sunshine's generic "Sunlight" app, which starts it.
    func launch(_ item: GameItem, bitrateKbps: Int? = nil) {
        guard let navigation, navigation.viewControllers.count == 1,
              pending == nil, store.launching == nil, store.switchRequest == nil else { return }
        guard let streamApp = streamApp(for: item), let host = streamApp.host, let streamID = streamApp.id else { return }
        let current = host.currentGame ?? "0"
        if current == "0" {
            begin(item, bitrateKbps: bitrateKbps)
            return
        }
        if current == streamID {
            // The same Sunshine app runs. For the Sunlight app, it may run
            // another game: that one must be closed first.
            guard item.app == nil, let key = item.key else {
                begin(item, bitrateKbps: bitrateKbps, resume: true)
                return
            }
            let live = companion.sessions.filter(\.isLive)
            let noSession = live.isEmpty
            if companion.session(for: key) != nil || (noSession && item.remote?.running == true) {
                begin(item, bitrateKbps: bitrateKbps, resume: true)
            } else if noSession || live.allSatisfy({ $0.key.provider == SunlightShortcuts.provider }) {
                // The Sunlight app runs without a game, or shows the desktop
                // or Big Picture (modes, closed without asking): nothing to lose.
                let closing = live.first.flatMap { companion.item(for: $0.key)?.name } ?? streamApp.name ?? CompanionStore.defaultSunshineApp
                closeThenLaunch(item, closing: closing, bitrateKbps: bitrateKbps)
            } else {
                store.switchRequest = SwitchRequest(item: item, running: companion.sessionItem, bitrateKbps: bitrateKbps)
            }
            return
        }
        let running = runningItem(on: host)
        if let app = running?.app, HostStore.isModeApp(named: app.name) {
            closeThenLaunch(item, closing: app.name ?? "", bitrateKbps: bitrateKbps)
        } else {
            store.switchRequest = SwitchRequest(item: item, running: running, bitrateKbps: bitrateKbps)
        }
    }

    /// The Sunshine app to stream: the game's own, else the Sunlight app.
    private func streamApp(for item: GameItem) -> TemporaryApp? {
        if let app = item.app { return app }
        guard item.remote != nil else { return nil }
        guard item.isInstalled else {
            store.show("\(item.name) n'est pas installé sur le PC.", error: true)
            return nil
        }
        guard let app = companion.launcherApp else {
            store.show("Ajoute l'application « \(companion.record?.sunshineApp ?? CompanionStore.defaultSunshineApp) » dans Sunshine pour lancer les jeux de Sunlight.", error: true)
            return nil
        }
        return app
    }

    /// What the PC streams now, as a library game.
    private func runningItem(on host: TemporaryHost) -> GameItem? {
        guard let app = store.runningGame(on: host) else { return nil }
        if companion.isLauncherApp(app) { return companion.sessionItem }
        return companion.items.first { $0.app === app } ?? GameItem(app: app)
    }

    /// "Fermer et lancer" in the prompt.
    func confirmSwitch() {
        guard let request = store.switchRequest else { return }
        store.switchRequest = nil
        closeThenLaunch(request.item, closing: request.running?.name ?? "l'application en cours",
                        bitrateKbps: request.bitrateKbps)
    }

    func cancelSwitch() {
        store.switchRequest = nil
    }

    func cancelLaunch() {
        generation += 1
        pending?.cancel()
        pending = nil
        store.closingName = nil
        store.queueingOnPC = false
        store.launching = nil
    }

    private func begin(_ item: GameItem, bitrateKbps: Int?, resume: Bool = false) {
        store.launching = item
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            if item.app == nil, !resume {
                self?.queueThenStream(item, bitrateKbps: bitrateKbps)
            } else {
                self?.startStream(item, bitrateKbps: bitrateKbps)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    /// POST launch on Sunlight, then the stream of the app it names.
    private func queueThenStream(_ item: GameItem, bitrateKbps: Int?) {
        let token = generation
        store.queueingOnPC = true
        companion.queueLaunch(item) { [weak self] result in
            guard let self else { return }
            guard self.generation == token, self.store.launching == item else {
                // Cancelled meanwhile: a later stream of the Sunlight app
                // must not start this game.
                if case .success = result { self.companion.cancelQueuedLaunch(item) }
                return
            }
            self.store.queueingOnPC = false
            switch result {
            case .success(let answer):
                // Sunshine runs the Sunlight app for another game: streaming
                // it would resume that game. Drop the queue and ask first.
                if let other = answer.running.first, let host = self.streamApp(for: item)?.host,
                   let current = host.currentGame, current != "0",
                   let running = self.store.runningGame(on: host), self.companion.isLauncherApp(running) {
                    self.companion.cancelQueuedLaunch(item)
                    self.store.launching = nil
                    let runningItem = self.companion.item(for: other.key) ?? self.companion.sessionItem
                    self.store.switchRequest = SwitchRequest(item: item, running: runningItem, bitrateKbps: bitrateKbps)
                    return
                }
                self.startStream(item, bitrateKbps: bitrateKbps)
            case .failure(let error):
                self.store.launching = nil
                self.store.show((error as? LocalizedError)?.errorDescription ?? "Lancement impossible", error: true)
            }
        }
    }

    /// Quits the PC's running app (the quit only needs the host), then
    /// launches `item`. The launch screen shows the closing step meanwhile.
    private func closeThenLaunch(_ item: GameItem, closing name: String, bitrateKbps: Int?) {
        let token = generation
        guard let app = streamApp(for: item) else { return }
        store.launching = item
        store.closingName = name
        store.quit(app) { [weak self] ok in
            guard let self, self.generation == token, self.store.launching == item else { return }
            self.store.closingName = nil
            guard ok else { self.store.launching = nil; return }
            self.store.launching = nil
            self.begin(item, bitrateKbps: bitrateKbps)
        }
    }

    private func startStream(_ item: GameItem, bitrateKbps: Int?) {
        guard let navigation, navigation.viewControllers.count == 1,
              let app = streamApp(for: item), let host = app.host else { store.launching = nil; return }
        #if DEBUG
        if Self.dryRun {
            store.launching = nil
            store.show("Stream de « \(app.name ?? "") » (\(item.name))")
            return
        }
        #endif
        let kbps = bitrateKbps ?? prefs.effectiveBitrate(hostID: host.uuid, appID: item.id)
        let controller = MSStreamConfigFactory.streamController(for: app, bitrateKbps: kbps)

        // Desktop and Big Picture are not games: no "last played".
        if item.remote?.isShortcut != true { store.markPlayed(item) }
        store.streamWillStart()
        companion.streamWillStart()
        Gamepad.shared.suspend()

        navigation.onReturnToRoot = { [weak self, weak navigation] in
            navigation?.landscapeOnly = false
            Gamepad.shared.resume()
            self?.store.launching = nil
            self?.store.streamDidEnd()
            self?.companion.streamDidEnd()
        }
        navigation.landscapeOnly = true

        // The stream view takes its size when it loads, so rotate first.
        let scene = navigation.view.window?.windowScene
        if scene?.interfaceOrientation.isLandscape ?? true {
            navigation.pushViewController(controller, animated: true)
        } else {
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak navigation] in
                navigation?.pushViewController(controller, animated: false)
            }
        }
        // Off screen behind the stream: clear it so it is gone on return.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.store.launching = nil }
    }
}
