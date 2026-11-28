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
        if ProcessInfo.processInfo.arguments.contains("-MoonshineDemo") {
            DemoData.install(in: store)
            DemoData.openRoute(from: ProcessInfo.processInfo.arguments, in: router)
            if ProcessInfo.processInfo.arguments.contains("-MoonshineLandscape") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    navigation.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                }
            }
            return navigation
        }
        #endif
        store.start()
        return navigation
    }
}

private struct LauncherKey: EnvironmentKey {
    static let defaultValue: StreamLauncher? = nil
}

extension EnvironmentValues {
    var launcher: StreamLauncher? {
        get { self[LauncherKey.self] }
        set { self[LauncherKey.self] = newValue }
    }
}
