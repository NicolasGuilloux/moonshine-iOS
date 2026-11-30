//
//  MoonshineRoot.swift
//  Moonshine
//
//  Entry point called by AppDelegate.
//

import SwiftUI

@objc final class MoonshineRoot: NSObject {
    @objc static func makeRootViewController() -> UIViewController {
        let store = HostStore()
        let prefs = StreamPrefs()
        let router = Router()
        let artwork = ArtworkStore()
        let companion = CompanionStore(store: store)
        let launcher = StreamLauncher(store: store, prefs: prefs, companion: companion)

        let root = RootView()
            .environmentObject(store)
            .environmentObject(prefs)
            .environmentObject(router)
            .environmentObject(artwork)
            .environmentObject(companion)
            .environment(\.launcher, launcher)
        let hosting = UIHostingController(rootView: root)
        hosting.view.backgroundColor = UIColor(Theme.background)

        let navigation = RootNavigationController(rootViewController: hosting)
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.interactivePopGestureRecognizer?.isEnabled = false
        navigation.overrideUserInterfaceStyle = .dark
        launcher.navigation = navigation

        // The launch screen, above the menus and the stream view.
        let curtain = LaunchCurtain()
        launcher.curtain = curtain
        curtain.install(LaunchScreen()
                            .environmentObject(store)
                            .environmentObject(artwork)
                            .environmentObject(companion)
                            .environmentObject(curtain)
                            .environment(\.launcher, launcher),
                        in: navigation.view, following: store)

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-MoonshineQA") {
            QAHarness.install(store: store, companion: companion, router: router, navigation: navigation)
        }
        if arguments.contains("-MoonshineLandscape") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                navigation.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
        }
        if arguments.contains("-MoonshineRotate") {
            // Landscape, then back to portrait: checks the layout after a rotation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                navigation.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                navigation.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
        if arguments.contains("-MoonshinePortrait") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                navigation.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
        if arguments.contains("-MoonshineDemo") {
            DemoData.install(in: store)
            if arguments.contains("-MoonshineSunlight") { DemoData.installSunlight(in: companion) }
            DemoData.openRoute(from: arguments, in: router)
            DemoData.showErrors(from: arguments, store: store, companion: companion)
            // Demo PCs with a real Sunlight (discovery, pairing, library):
            // run it with a sunshine_state.json whose uniqueid is "demo-1".
            if arguments.contains("-MoonshineSunlightLive") {
                // Sunshine's pairing with test files: the certificate the demo
                // PC "pinned" (DER) and the client identity (PKCS#12).
                if let i = arguments.firstIndex(of: "-MoonshineSunshineCert"), i + 1 < arguments.count {
                    store.hosts.first { $0.uuid == "demo-1" }?.serverCert = FileManager.default.contents(atPath: arguments[i + 1])
                }
                // -MoonshineHostAddresses active,local: where the demo PC is
                // (finding Sunlight by probing its addresses).
                if let i = arguments.firstIndex(of: "-MoonshineHostAddresses"), i + 1 < arguments.count,
                   let pc = store.hosts.first(where: { $0.uuid == "demo-1" }) {
                    let parts = arguments[i + 1].split(separator: ",").map(String.init)
                    pc.activeAddress = parts.first
                    pc.localAddress = parts.count > 1 ? parts[1] : nil
                    pc.address = pc.localAddress ?? pc.activeAddress
                }
                if let i = arguments.firstIndex(of: "-MoonshineClientP12"), i + 1 < arguments.count {
                    CompanionStore.clientP12Override = URL(fileURLWithPath: arguments[i + 1])
                }
                // The generic Sunshine app that streams Sunlight's games.
                if let pc = store.hosts.first(where: { $0.uuid == "demo-1" }),
                   !pc.appList.contains(where: { ($0 as? TemporaryApp)?.name == CompanionStore.defaultSunshineApp }) {
                    let app = TemporaryApp()
                    app.id = "99"
                    app.name = CompanionStore.defaultSunshineApp
                    app.host = pc
                    pc.appList = pc.appList.union([app])
                }
                // Nothing runs on a live test PC (the demo's Elden Ring would
                // ask to be closed first).
                store.hosts.first { $0.uuid == "demo-1" }?.currentGame = "0"
                StreamLauncher.dryRun = arguments.contains("-MoonshineNoStream")
                // -MoonshineLaunchMode desktop|bigPicture: presses that top-bar
                // button once the library is there (with -MoonshineNoStream).
                if let i = arguments.firstIndex(of: "-MoonshineLaunchMode"), i + 1 < arguments.count {
                    let button: ModeButton = arguments[i + 1] == "desktop" ? .desktop : .bigPicture
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { launcher.launchMode(button) }
                }
                companion.start()
                // -MoonshineInstall provider/id: presses Install once the
                // game is listed (a live prompt test without touches).
                if let i = arguments.firstIndex(of: "-MoonshineInstall"), i + 1 < arguments.count {
                    let parts = arguments[i + 1].split(separator: "/", maxSplits: 1).map(String.init)
                    if parts.count == 2 {
                        installWhenListed(SunlightGameKey(provider: parts[0], id: parts[1]), companion: companion, attempts: 60)
                    }
                }
                // -MoonshinePad "SECONDS:down,a": controller presses after a delay.
                if let i = arguments.firstIndex(of: "-MoonshinePad"), i + 1 < arguments.count {
                    let spec = arguments[i + 1].split(separator: ":", maxSplits: 1).map(String.init)
                    let delay = Double(spec.first ?? "") ?? 8
                    let names: [String: PadButton] = ["up": .up, "down": .down, "left": .left, "right": .right,
                                                      "a": .a, "b": .b, "x": .x, "y": .y]
                    let buttons = (spec.count > 1 ? spec[1] : "").split(separator: ",").compactMap { names[String($0)] }
                    for (n, button) in buttons.enumerated() {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay + Double(n) * 0.5) { Gamepad.shared.events.send(button) }
                    }
                }
                // -MoonshineAutoPair: show a PIN as soon as it is found.
                // -MoonshineAutoPairCancel: and give up 5 s later (withdraws the PIN).
                if arguments.contains("-MoonshineAutoPair") || arguments.contains("-MoonshineAutoPairCancel") {
                    autoPair(companion: companion, attempts: 40, cancelAfter: arguments.contains("-MoonshineAutoPairCancel") ? 5 : nil)
                }
            }
            return navigation
        }
        // -MoonshineRoute also works with real PCs, to review a screen with
        // real data; "game" opens the first game once the list has loaded,
        // "game:steam/736260" that game.
        if let i = arguments.firstIndex(of: "-MoonshineRoute"), i + 1 < arguments.count {
            if arguments[i + 1] == "game" || arguments[i + 1].hasPrefix("game:") {
                let id = arguments[i + 1].hasPrefix("game:") ? "sunlight:" + arguments[i + 1].dropFirst(5) : nil
                openFirstGame(companion: companion, router: router, id: id, attempts: 20)
            } else {
                DemoData.openRoute(from: arguments, in: router)
            }
        }
        #endif
        store.start()
        companion.start()
        return navigation
    }
}

#if DEBUG
extension MoonshineRoot {
    fileprivate static func autoPair(companion: CompanionStore, attempts: Int, cancelAfter: TimeInterval?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if companion.status == .unpaired {
                companion.startPairing()
                if let cancelAfter {
                    DispatchQueue.main.asyncAfter(deadline: .now() + cancelAfter) { companion.cancelPairing() }
                }
            } else if attempts > 0 {
                autoPair(companion: companion, attempts: attempts - 1, cancelAfter: cancelAfter)
            }
        }
    }

    fileprivate static func installWhenListed(_ key: SunlightGameKey, companion: CompanionStore, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if companion.status == .connected, let item = companion.item(for: key) {
                companion.install(item)
            } else if attempts > 0 {
                installWhenListed(key, companion: companion, attempts: attempts - 1)
            }
        }
    }

    fileprivate static func openFirstGame(companion: CompanionStore, router: Router, id: String?, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let item = companion.items.first(where: { id == nil || $0.id == id }) {
                router.push(.game(hostID: item.hostID, appID: item.id))
            } else if attempts > 0 {
                openFirstGame(companion: companion, router: router, id: id, attempts: attempts - 1)
            }
        }
    }
}
#endif

private struct LauncherKey: EnvironmentKey {
    static let defaultValue: StreamLauncher? = nil
}

extension EnvironmentValues {
    var launcher: StreamLauncher? {
        get { self[LauncherKey.self] }
        set { self[LauncherKey.self] = newValue }
    }
}
