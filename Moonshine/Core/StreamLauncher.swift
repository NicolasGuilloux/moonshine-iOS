//
//  StreamLauncher.swift
//  Moonshine
//
//  Starts a stream with Moonlight's stream view, in landscape, under the
//  launch screen, reveals it once the game is ready (StreamReveal), and
//  gives the controllers back to the menus when it ends.
//

import Combine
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
    /// The launch screen, above the stream until it is revealed.
    var curtain: LaunchCurtain?

    init(store: HostStore, prefs: StreamPrefs, companion: CompanionStore) {
        self.store = store
        self.prefs = prefs
        self.companion = companion
    }

    private var pending: DispatchWorkItem?
    /// Bumped on cancel, so a quit that returns late does not launch.
    private var generation = 0

    /// The stream view while it runs (under the launch screen, then shown).
    private weak var streamController: UIViewController?
    /// While the launch screen covers the stream: when to lift it.
    private var reveal: StreamReveal?
    private var revealTimer: Timer?
    private var revealSignals: AnyCancellable?
    private var lastSessionPoll = Date.distantPast
    private var pollingSession = false
    private var revealStart = Date()
    /// The launch the launch screen waits on: what Réessayer launches again.
    private var revealLaunch: (item: GameItem, bitrateKbps: Int?, host: String?)?
    /// After the stream ended under the launch screen: a game.stopped that
    /// comes a moment later still says why (StreamReveal.Timing.lateStop).
    private var lateStopWatch: AnyCancellable?
    /// After "Afficher le stream" before the game was detected: the launch
    /// can still fail behind the stream (ShownLaunch).
    private var shown: ShownLaunch?
    private var shownSignals: AnyCancellable?
    private var shownTimer: Timer?
    /// A failure seen while the stream stays shown: the popup waits for the
    /// user to leave the stream.
    private var deferredStop = DeferredLaunchStop()
    private var deferredLaunch: (item: GameItem, bitrateKbps: Int?, host: String?)?

    /// The reveal's timeline in the console (debug builds).
    private func trace(_ step: String) {
        #if DEBUG
        NSLog("Moonshine launch: %@ at +%.1f s", step, Date().timeIntervalSince(revealStart))
        #endif
    }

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

    /// Annuler (or B) on the launch screen. Before the stream: nothing
    /// starts. While the stream runs under the launch screen: disconnects,
    /// as the edge swipe does (the game keeps running on the PC).
    func cancelLaunch() {
        generation += 1
        pending?.cancel()
        pending = nil
        store.closingName = nil
        store.queueingOnPC = false
        if let controller = streamController, controller.parent != nil {
            stopRevealWatch()
            MSStreamConfigFactory.endStream(controller)
        }
        store.launching = nil
    }

    private func begin(_ item: GameItem, bitrateKbps: Int?, resume: Bool = false) {
        lateStopWatch = nil
        stopShownWatch()
        deferredStop = DeferredLaunchStop()
        deferredLaunch = nil
        store.launching = item
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            if item.app == nil, !resume {
                self?.queueThenStream(item, bitrateKbps: bitrateKbps)
            } else {
                self?.startStream(item, bitrateKbps: bitrateKbps, resume: resume)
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
                self.startStream(item, bitrateKbps: bitrateKbps, resume: false)
            case .failure(let error):
                self.store.launching = nil
                if case .unauthorized? = error as? SunlightError { return } // back to pairing
                let request = item.key.map { "POST " + CompanionStore.path($0, "launch") } ?? "POST launch"
                self.store.present(self.companion.alert(for: error, action: "Lancement de \(item.name)", request: request),
                                   hostID: item.hostID, retry: { [weak self] in self?.launch(item, bitrateKbps: bitrateKbps) },
                                   relaunch: item)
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
        store.quit(app, action: "Fermeture de \(name)",
                   retry: { [weak self] in self?.launch(item, bitrateKbps: bitrateKbps) }) { [weak self] ok in
            guard let self, self.generation == token, self.store.launching == item else { return }
            self.store.closingName = nil
            guard ok else { self.store.launching = nil; return }
            self.store.launching = nil
            self.begin(item, bitrateKbps: bitrateKbps)
        }
    }

    /// Pushes the stream view under the launch screen. It connects and
    /// decodes right away; the launch screen stays until `revealStream()`.
    private func startStream(_ item: GameItem, bitrateKbps: Int?, resume: Bool) {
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
        let token = generation
        revealLaunch = (item, bitrateKbps, host.name)
        watchReveal(item, controller: controller, resume: resume, token: token)
        MSStreamConfigFactory.observeFailure(controller) { [weak self] failure in
            self?.streamFailed(item, StreamFailure(objc: failure), host: host, bitrateKbps: bitrateKbps, token: token)
        }

        navigation.onReturnToRoot = { [weak self] in self?.streamEnded() }
        navigation.landscapeOnly = true

        let push: (Bool) -> Void = { [weak self, weak navigation] animated in
            guard let self, let navigation else { return }
            guard self.generation == token else {
                // Cancelled while rotating: nothing was pushed.
                navigation.onReturnToRoot = nil
                self.streamEnded()
                return
            }
            navigation.pushViewController(controller, animated: animated)
            self.curtain?.bringToFront()
        }
        // The stream view takes its size when it loads, so rotate first. The
        // launch screen fills the screen through the rotation.
        let scene = navigation.view.window?.windowScene
        if scene?.interfaceOrientation.isLandscape ?? true {
            push(true)
        } else {
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { push(false) }
        }
    }

    /// Sunshine refused the launch or resume (or answered nothing usable),
    /// or the connection failed: the launch screen leaves, a popup says
    /// why. Never a launch screen that waits forever.
    private func streamFailed(_ item: GameItem, _ failure: StreamFailure, host: TemporaryHost, bitrateKbps: Int?, token: Int) {
        guard generation == token else { return }
        trace("failed: \(failure.step) \(failure.reason)")
        generation += 1
        stopRevealWatch()
        leaveLaunch(MoonshineErrors.alert(failure, game: item.name, host: host.name), item: item, bitrateKbps: bitrateKbps)
    }

    /// The game ended on the PC before it was shown (game.stopped, or its
    /// session gone): Steam never took the launch, the game crashed or
    /// timed out. The launch screen leaves and the popup says why, instead
    /// of waiting for a game that will not come.
    private func launchStopped(_ stop: LaunchStop) {
        guard let launch = revealLaunch else { return }
        trace("game ended before it was shown: \(stop.kind) \(stop.errorCode ?? stop.endReason ?? "")")
        generation += 1
        stopRevealWatch()
        leaveLaunch(MoonshineErrors.alert(stop, game: launch.item.name, host: launch.host),
                    item: launch.item, bitrateKbps: launch.bitrateKbps)
    }

    /// Ends the stream under the launch screen, then shows `alert`.
    private func leaveLaunch(_ alert: MoonshineAlert, item: GameItem, bitrateKbps: Int?) {
        if let controller = streamController, controller.parent != nil {
            let end = { MSStreamConfigFactory.endStream(controller) }
            // Popping during the push animation would be lost.
            if let coordinator = navigation?.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in end() }
            } else {
                end()
            }
        } else {
            // Not pushed yet (rotating): the push sees the new generation.
            store.launching = nil
        }
        store.present(alert, hostID: item.hostID, retry: { [weak self] in self?.launch(item, bitrateKbps: bitrateKbps) },
                      relaunch: item)
    }

    /// Back to the menus: the stream ended, failed, or was cancelled.
    private func streamEnded() {
        // Sunshine closes the stream once Sunlight's launch command exits,
        // which can come before game.stopped: still waiting for the game,
        // listen a moment for why it ended.
        if let reveal, reveal.waitsForGame, reveal.stop == nil, let launch = revealLaunch, let key = launch.item.key {
            watchLateStop(key, launch: launch)
        } else if let shown, shown.watching, let launch = revealLaunch, let key = launch.item.key {
            // Shown on request, the game not seen yet: the same, by its rules.
            watchLateStop(key, launch: launch, shown: shown)
        }
        stopRevealWatch()
        stopShownWatch()
        streamController = nil
        navigation?.landscapeOnly = false
        Gamepad.shared.resume()
        store.launching = nil
        store.streamDidEnd()
        companion.streamDidEnd()
        // The launch failed while the stream was shown: say why now.
        if let stop = deferredStop.streamClosed(), let launch = deferredLaunch {
            deferredLaunch = nil
            trace("stream left: tells the failure (\(stop.kind))")
            store.present(MoonshineErrors.alert(stop, game: launch.item.name, host: launch.host), hostID: launch.item.hostID,
                          retry: { [weak self] in self?.launch(launch.item, bitrateKbps: launch.bitrateKbps) },
                          relaunch: launch.item)
        }
    }

    // MARK: Reveal

    /// Follows the stream view (connected, first frame) and Sunlight's
    /// signals for `item` (game.started, game.ready, polled sessions) until
    /// StreamReveal says the game is ready. Meanwhile the stream gets no
    /// input: the controller drives the launch screen (B cancels).
    private func watchReveal(_ item: GameItem, controller: UIViewController, resume: Bool, token: Int) {
        stopRevealWatch()
        let desktop = item.remote?.isShortcut == true && item.key?.id == ModeButton.desktop.shortcutID
        var reveal = StreamReveal(mode: StreamReveal.mode(sunlightGame: item.app == nil, desktop: desktop, resume: resume,
                                                          serverHasGameReady: companion.supports(StreamReveal.gameReadyFeature)))
        if reveal.waitsForGame, let key = item.key, let session = companion.session(for: key) {
            // Already reported before the stream view runs.
            if session.ready == true { reveal.gameReady(at: Date(), reason: session.readyReason, detection: session.detection) }
            else if session.state == "running" { reveal.gameStarted(at: Date()) }
            else { reveal.attentionChanged(session) }
        }
        self.reveal = reveal
        revealStart = Date()
        trace("stream view (\(reveal.mode))")
        streamController = controller
        curtain?.phase = reveal.phase
        lastSessionPoll = .distantPast

        MSStreamConfigFactory.setInputSuppressed(true, onStream: controller)
        MSStreamConfigFactory.observeStream(controller, connected: { [weak self] in
            guard let self, self.generation == token else { return }
            self.reveal?.connected(at: Date())
            self.trace("connected")
            self.checkReveal()
        }, firstFrame: { [weak self] in
            guard let self, self.generation == token else { return }
            self.reveal?.firstFrame(at: Date())
            self.trace("first frame")
            self.checkReveal()
        })

        if let key = item.key, reveal.waitsForGame {
            revealSignals = companion.sessionSignals
                .receive(on: DispatchQueue.main)
                .sink { [weak self] signal in
                    guard let self, self.generation == token else { return }
                    let now = Date()
                    switch signal {
                    case .started(let k) where k == key: self.reveal?.gameStarted(at: now)
                    case .ready(let k, let reason, let detection) where k == key:
                        self.reveal?.gameReady(at: now, reason: reason, detection: detection)
                    case .stopped(let session) where session.key == key: self.reveal?.gameEnded(session, at: now)
                    case .attention(let session) where session.key == key: self.reveal?.attentionChanged(session)
                    default: return
                    }
                    self.trace("\(signal)")
                    self.checkReveal()
                }
        }
        revealTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.generation == token else { return }
            self.checkReveal()
            if let key = item.key { self.pollSessionIfDue(key, token: token) }
        }
    }

    /// GET /v1/sessions every few seconds while waiting for the game: a
    /// backstop for an event that does not come.
    private func pollSessionIfDue(_ key: SunlightGameKey, token: Int) {
        guard let reveal, reveal.waitsForGame, reveal.connectedAt != nil, !pollingSession,
              Date().timeIntervalSince(lastSessionPoll) >= StreamReveal.Timing.pollInterval else { return }
        pollingSession = true
        lastSessionPoll = Date()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let list = await self.companion.fetchSessions()
            self.pollingSession = false
            guard self.generation == token, self.reveal != nil else { return }
            self.reveal?.polled(list, key: key, at: Date())
            guard let session = list?.last(where: { $0.key == key && $0.isLive }) else { self.checkReveal(); return }
            if self.reveal?.attention != LaunchAttention(session: session) {
                self.trace("polled: attention \(session.attentionCode ?? "cleared") \(session.attentionDetail ?? "")")
                self.reveal?.attentionChanged(session)
            }
            if session.ready == true {
                if self.reveal?.readyAt == nil { self.trace("polled: ready (\(session.readyReason ?? "?"))") }
                self.reveal?.gameReady(at: Date(), reason: session.readyReason, detection: session.detection)
            } else if session.state == "running" {
                if self.reveal?.gameStartedAt == nil { self.trace("polled: running") }
                self.reveal?.gameStarted(at: Date())
            }
            self.checkReveal()
        }
    }

    private func checkReveal() {
        guard let reveal, let curtain else { return }
        if let stop = reveal.stop { launchStopped(stop); return }
        let now = Date()
        if curtain.phase != reveal.phase { curtain.phase = reveal.phase }
        let offer = reveal.offer(at: now)
        if curtain.offer != offer { curtain.offer = offer; if let offer { trace("offers the stream (\(offer))") } }
        if curtain.readyReason != reveal.readyReason { curtain.readyReason = reveal.readyReason }
        if curtain.detection != reveal.detection { curtain.detection = reveal.detection }
        if curtain.detected != reveal.detected { curtain.detected = reveal.detected }
        if curtain.attention != reveal.attention { curtain.attention = reveal.attention }
        if reveal.shouldReveal(at: now) { revealStream() }
    }

    /// "Afficher le stream" (or A) on the launch screen: offered when
    /// Sunlight cannot tell that the game is on screen.
    func showStreamNow() {
        guard let controller = streamController, controller.parent != nil, let reveal, reveal.firstFrameAt != nil else { return }
        trace("shown on request")
        let token = generation
        revealStream()
        // Sunlight has not seen the game: its launch can still fail.
        if reveal.waitsForGame, !reveal.detected, let key = revealLaunch?.item.key {
            watchShownLaunch(ShownLaunch(reveal, at: Date()), key: key, token: token)
        }
    }

    /// The game is ready: input goes to the stream, the controllers leave
    /// the menus, and the launch screen fades out.
    private func revealStream() {
        guard let controller = streamController else { return }
        trace("revealed")
        stopRevealWatch()
        MSStreamConfigFactory.setInputSuppressed(false, onStream: controller)
        Gamepad.shared.suspend()
        companion.streamRevealed()
        store.launching = nil
    }

    private func stopRevealWatch() {
        revealTimer?.invalidate()
        revealTimer = nil
        revealSignals = nil
        reveal = nil
    }

    // MARK: Shown on request

    /// Follows a launch shown on request (game.ready, game.stopped, polled
    /// sessions) until the game is detected or ends. A failed launch keeps
    /// the stream open with a hint; the usual popup comes once it is left.
    private func watchShownLaunch(_ watch: ShownLaunch, key: SunlightGameKey, token: Int) {
        stopShownWatch()
        shown = watch
        lastSessionPoll = Date()
        shownSignals = companion.sessionSignals
            .receive(on: DispatchQueue.main)
            .sink { [weak self] signal in
                guard let self, self.generation == token, self.shown != nil else { return }
                switch signal {
                case .ready(let k, let reason, _) where k == key: self.shown?.gameReady(reason: reason)
                case .stopped(let session) where session.key == key: self.shown?.gameEnded(session, at: Date())
                default: return
                }
                self.trace("shown: \(signal)")
                self.checkShown()
            }
        shownTimer = Timer.scheduledTimer(withTimeInterval: StreamReveal.Timing.pollInterval, repeats: true) { [weak self] _ in
            guard let self, self.generation == token, self.shown != nil, !self.pollingSession else { return }
            self.pollingSession = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let list = await self.companion.fetchSessions()
                self.pollingSession = false
                guard self.generation == token, self.shown != nil else { return }
                self.shown?.polled(list, key: key, at: Date())
                self.checkShown()
            }
        }
    }

    private func checkShown() {
        guard let shown else { return }
        if let stop = shown.stop, let launch = revealLaunch {
            // The stream stays: the user may be looking at the PC. A hint
            // now, the popup once the stream is left.
            trace("game ended after it was shown on request: \(stop.kind) \(stop.errorCode ?? stop.endReason ?? ""); popup when the stream is left")
            stopShownWatch()
            deferredStop.failed(stop)
            deferredLaunch = launch
            if let hint = deferredStop.hint, let view = streamController?.view { StreamHint.show(hint.title, detail: hint.detail, in: view) }
        } else if !shown.watching {
            trace(shown.detected ? "shown: detected" : "shown: ended normally")
            stopShownWatch()
        }
    }

    private func stopShownWatch() {
        shownTimer?.invalidate()
        shownTimer = nil
        shownSignals = nil
        shown = nil
    }

    /// The stream ended before the game was shown: a game.stopped for it
    /// within `lateStop` seconds opens the popup (the menus are back). With
    /// `shown` (shown on request), ShownLaunch decides what is a failure.
    private func watchLateStop(_ key: SunlightGameKey, launch: (item: GameItem, bitrateKbps: Int?, host: String?), shown: ShownLaunch? = nil) {
        let until = Date().addingTimeInterval(StreamReveal.Timing.lateStop)
        let token = generation
        lateStopWatch = companion.sessionSignals
            .receive(on: DispatchQueue.main)
            .sink { [weak self] signal in
                guard let self, Date() < until else { self?.lateStopWatch = nil; return }
                guard self.generation == token, self.store.launching == nil,
                      case .stopped(let session) = signal, session.key == key, let stop = LaunchStop(session: session) else { return }
                if var shown {
                    shown.gameEnded(session, at: Date())
                    guard shown.stop != nil else { self.lateStopWatch = nil; return }
                } else {
                    // Not "stopped": the stream's end (the user leaving) may be why.
                    guard stop.kind == .failed || stop.kind == .exited else { return }
                }
                self.lateStopWatch = nil
                self.trace("game ended after the stream: \(stop.kind)")
                self.store.present(MoonshineErrors.alert(stop, game: launch.item.name, host: launch.host), hostID: launch.item.hostID,
                                   retry: { [weak self] in self?.launch(launch.item, bitrateKbps: launch.bitrateKbps) },
                                   relaunch: launch.item)
            }
        DispatchQueue.main.asyncAfter(deadline: .now() + StreamReveal.Timing.lateStop) { [weak self] in
            if self?.generation == token { self?.lateStopWatch = nil }
        }
    }
}

/// A discreet banner over the stream (no input taken), gone after a while.
enum StreamHint {
    static func show(_ title: String, detail: String, in view: UIView, for seconds: TimeInterval = 8) {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        blur.isUserInteractionEnabled = false
        blur.layer.cornerRadius = 14
        blur.clipsToBounds = true
        blur.alpha = 0
        blur.accessibilityIdentifier = "stream-hint"

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .white
        let detailLabel = UILabel()
        detailLabel.text = detail
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.circle.fill"))
        icon.tintColor = .systemYellow
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let texts = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, texts])
        row.spacing = 10
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(row)
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blur)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -10),
            blur.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            blur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            blur.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
        ])
        UIView.animate(withDuration: 0.25) { blur.alpha = 1 }
        UIView.animate(withDuration: 0.4, delay: seconds, options: []) { blur.alpha = 0 } completion: { _ in blur.removeFromSuperview() }
    }
}
