//
//  Router.swift
//  Moonshine
//
//  A plain screen stack. Knowing which screen is on top lets exactly one
//  screen react to the controller.
//

import SwiftUI

enum Route: Hashable {
    case library
    case game(hostID: String, appID: String)
    case games(filter: GameFilter)
    case hosts
    case addHost
    case pairing
    case settings
    /// What the app needs when the PC only has Sunshine (SteamGridDB).
    case sunshine
    case bitrate(hostID: String?, appID: String?)
    /// Sunlight, the companion of the selected PC: status, pairing, address.
    case companion
}

final class Router: ObservableObject {
    @Published private(set) var stack: [Route] = []

    var top: Route { stack.last ?? .library }

    func push(_ route: Route) {
        guard top != route else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { stack.append(route) }
    }

    func pop() {
        guard !stack.isEmpty else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { _ = stack.removeLast() }
    }

    func popTo(_ route: Route) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            while let last = stack.last, last != route { stack.removeLast() }
        }
    }

    func reset() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { stack.removeAll() }
    }
}

/// Delivers controller events to a screen only while it is on top.
struct PadHandler: ViewModifier {
    let route: Route
    let handle: (PadButton) -> Void
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var companion: CompanionStore

    func body(content: Content) -> some View {
        content.onReceive(Gamepad.shared.events) { button in
            // The launch screen, the switch prompt and Sunlight's questions
            // take the controller.
            if router.top == route, store.launching == nil, store.switchRequest == nil,
               companion.prompts.presented == nil, store.popup == nil { handle(button) }
        }
    }
}

extension View {
    func onPad(_ route: Route, perform handle: @escaping (PadButton) -> Void) -> some View {
        modifier(PadHandler(route: route, handle: handle))
    }
}
