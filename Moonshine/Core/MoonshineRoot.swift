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
        let launcher = StreamLauncher(store: store, prefs: prefs)

        let root = RootView()
            .environmentObject(store)
            .environmentObject(prefs)
            .environmentObject(router)
            .environmentObject(artwork)
            .environment(\.launcher, launcher)
        let hosting = UIHostingController(rootView: root)
        hosting.view.backgroundColor = UIColor(Theme.background)

        let navigation = RootNavigationController(rootViewController: hosting)
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.interactivePopGestureRecognizer?.isEnabled = false
        navigation.overrideUserInterfaceStyle = .dark
        launcher.navigation = navigation

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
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
            DemoData.openRoute(from: arguments, in: router)
            return navigation
        }
        // -MoonshineRoute also works with real PCs, to review a screen with
        // real data; "game" opens the first game once the list has loaded.
        if let i = arguments.firstIndex(of: "-MoonshineRoute"), i + 1 < arguments.count {
            if arguments[i + 1] == "game" {
                openFirstGame(store: store, router: router, attempts: 20)
            } else {
                DemoData.openRoute(from: arguments, in: router)
            }
        }
        #endif
        store.start()
        return navigation
    }
}

#if DEBUG
extension MoonshineRoot {
    fileprivate static func openFirstGame(store: HostStore, router: Router, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let app = store.games.first, let host = app.host, let id = app.id {
                router.push(.game(hostID: host.uuid, appID: id))
            } else if attempts > 0 {
                openFirstGame(store: store, router: router, attempts: attempts - 1)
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
