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

    init(store: HostStore, prefs: StreamPrefs) {
        self.store = store
        self.prefs = prefs
    }

    private var pending: DispatchWorkItem?
    /// Bumped on cancel, so a quit that returns late does not launch.
    private var generation = 0

    /// Shows the launch screen, then opens the stream. The launch screen
    /// stays a moment so it can be cancelled before anything starts.
    ///
    /// Sunshine resumes the running app instead of launching another one,
    /// with that app's resolution. So another running app is closed first:
    /// Desktop and Big Picture right away, anything else once confirmed.
    func launch(_ app: TemporaryApp, bitrateKbps: Int? = nil) {
        guard let navigation, navigation.viewControllers.count == 1,
              let host = app.host, app.id != nil, pending == nil,
              store.launching == nil, store.switchRequest == nil else { return }
        let current = host.currentGame ?? "0"
        guard current != "0", current != app.id else {
            begin(app, bitrateKbps: bitrateKbps)
            return
        }
        let running = store.runningGame(on: host)
        if let running, HostStore.isModeApp(named: running.name) {
            closeThenLaunch(app, closing: running.name ?? "", bitrateKbps: bitrateKbps)
        } else {
            store.switchRequest = SwitchRequest(app: app, running: running, bitrateKbps: bitrateKbps)
        }
    }

    /// "Fermer et lancer" in the prompt.
    func confirmSwitch() {
        guard let request = store.switchRequest else { return }
        store.switchRequest = nil
        closeThenLaunch(request.app, closing: request.running?.name ?? "l'application en cours",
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
        store.launching = nil
    }

    private func begin(_ app: TemporaryApp, bitrateKbps: Int?) {
        store.launching = app
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.startStream(app, bitrateKbps: bitrateKbps)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    /// Quits the PC's running app (the quit only needs the host), then
    /// launches `app`. The launch screen shows the closing step meanwhile.
    private func closeThenLaunch(_ app: TemporaryApp, closing name: String, bitrateKbps: Int?) {
        let token = generation
        store.launching = app
        store.closingName = name
        store.quit(app) { [weak self] ok in
            guard let self, self.generation == token, self.store.launching === app else { return }
            self.store.closingName = nil
            guard ok else { self.store.launching = nil; return }
            self.store.launching = nil
            self.begin(app, bitrateKbps: bitrateKbps)
        }
    }

    private func startStream(_ app: TemporaryApp, bitrateKbps: Int?) {
        guard let navigation, navigation.viewControllers.count == 1,
              let host = app.host, let appID = app.id else { store.launching = nil; return }
        let kbps = bitrateKbps ?? prefs.effectiveBitrate(hostID: host.uuid, appID: appID)
        let controller = MSStreamConfigFactory.streamController(for: app, bitrateKbps: kbps)

        store.markPlayed(app)
        store.streamWillStart()
        Gamepad.shared.suspend()

        navigation.onReturnToRoot = { [weak self, weak navigation] in
            navigation?.landscapeOnly = false
            Gamepad.shared.resume()
            self?.store.launching = nil
            self?.store.streamDidEnd()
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
