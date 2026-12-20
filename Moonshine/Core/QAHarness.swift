//
//  QAHarness.swift
//  Moonshine
//
//  Debug builds, with -MoonshineQA: drives the app from the Mac while it
//  runs in the Simulator, without touches. Each Darwin notification is a
//  command:
//
//    xcrun simctl spawn booted notifyutil -p moonshine.qa.pad.a
//
//  pad.up|down|left|right|a|b|x|y|l1|r1|menu|options: a controller press
//  (a virtual controller counts as connected, so the focus shows);
//  back: the edge swipe back; landscape, portrait: rotates; dump: the
//  state in the console (screen, launch, popup, sessions, downloads, the
//  PC's running app, games); stopall: stops every Sunlight session (the
//  fallback that leaves the PC clean); stream.tap: a tap in the stream at
//  the place written as "x y" (0...1 of the picture) in Documents/qa-tap.txt
//  (as a touch does: the mouse there, then a click); stream.enter,
//  stream.tab: those keys in the stream; stream.pad: a controller (Xbox)
//  arrives in the stream, so Sunshine creates its virtual pad; stream.guide:
//  that pad's Guide button, pressed and released; addhost: adds the PC whose
//  address is in Documents/qa-host.txt (when discovery does not find it);
//  route.companion: opens the Sunlight screen; sunlight.pair: starts its PIN pairing.
//  The PINs to approve on the PC (Sunshine's and Sunlight's) are written to
//  the console as "pin sunshine <host> <PIN>" and "pin sunlight <PIN>". Read
//  the console with
//  `xcrun simctl spawn booted log stream --predicate 'eventMessage CONTAINS "Moonshine QA"'`.
//

#if DEBUG
import Combine
import UIKit

final class QAHarness {
    static var current: QAHarness?

    private let store: HostStore
    private let companion: CompanionStore
    private let router: Router
    private weak var navigation: UINavigationController?
    private var subscriptions: Set<AnyCancellable> = []

    private static let pad: [String: PadButton] = [
        "up": .up, "down": .down, "left": .left, "right": .right,
        "a": .a, "b": .b, "x": .x, "y": .y, "l1": .l1, "r1": .r1, "menu": .menu, "options": .options,
    ]

    init(store: HostStore, companion: CompanionStore, router: Router, navigation: UINavigationController) {
        self.store = store
        self.companion = companion
        self.router = router
        self.navigation = navigation
    }

    static func install(store: HostStore, companion: CompanionStore, router: Router, navigation: UINavigationController) {
        let harness = QAHarness(store: store, companion: companion, router: router, navigation: navigation)
        current = harness
        Gamepad.shared.simulateConnected()
        var commands = pad.keys.map { "pad." + $0 }
        commands += ["back", "landscape", "portrait", "dump", "stopall", "stream.tap", "stream.enter", "stream.tab", "stream.pad", "stream.guide", "addhost", "route.companion", "sunlight.pair"]
        for command in commands {
            harness.observe("moonshine.qa." + command) { harness.run(command) }
        }
        harness.logPINs()
        log("ready: \(commands.sorted().joined(separator: " "))")
    }

    /// The PIN of each pairing, once, for the script that approves it on the PC.
    private func logPINs() {
        store.$pairing.removeDuplicates().sink { state in
            if case .showPIN(let pin, let host) = state { Self.log("pin sunshine \(host) \(pin)") }
        }.store(in: &subscriptions)
        companion.$pairing.removeDuplicates().sink { phase in
            if case .waiting(let pin, _, _) = phase { Self.log("pin sunlight \(pin)") }
        }.store(in: &subscriptions)
    }

    static func log(_ text: String) { NSLog("Moonshine QA: %@", text) }

    private var handlers: [String: () -> Void] = [:]

    private func observe(_ name: String, _ handler: @escaping () -> Void) {
        handlers[name] = handler
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, Unmanaged.passUnretained(self).toOpaque(), { _, observer, name, _, _ in
            guard let observer, let name = name?.rawValue as String? else { return }
            let harness = Unmanaged<QAHarness>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { harness.handlers[name]?() }
        }, name as CFString, nil, .deliverImmediately)
    }

    private func run(_ command: String) {
        Self.log("command \(command)")
        if command.hasPrefix("pad."), let button = Self.pad[String(command.dropFirst(4))] {
            Gamepad.shared.events.send(button)
            return
        }
        switch command {
        case "back":
            // The stream: disconnects as the edge swipe does (the game keeps
            // running on the PC). Else the menus' back.
            if let navigation, navigation.viewControllers.count > 1, let top = navigation.topViewController {
                Self.log("back: ends the stream (\(type(of: top)))")
                MSStreamConfigFactory.endStream(top)
            } else {
                Self.log("back: menus (\(navigation?.viewControllers.count ?? -1) controllers)")
                router.pop()
            }
        case "landscape", "portrait":
            navigation?.view.window?.windowScene?.requestGeometryUpdate(
                .iOS(interfaceOrientations: command == "landscape" ? .landscapeRight : .portrait))
        case "dump": dump()
        case "stopall": stopAll()
        case "addhost": addHost()
        case "route.companion": router.push(.companion)
        case "sunlight.pair": companion.startPairing()
        case "stream.tap": streamTap()
        case "stream.enter": streamKey(0x0D)
        case "stream.tab": streamKey(0x09)
        case "stream.pad": streamPadArrives()
        case "stream.guide": streamPadButton(Int32(SPECIAL_FLAG))
        default: break
        }
    }

    private func dump() {
        let host = store.selectedHost
        Self.log("screen: \(router.stack) · launching: \(store.launching?.name ?? "-") · popup: \(store.popup?.alert?.title ?? (store.popup == nil ? "-" : "restart"))")
        Self.log("pc: \(host?.name ?? "-") state \(host.map { "\($0.state)" } ?? "-") currentGame \(host?.currentGame ?? "-") · sunlight \(companion.status)")
        Self.log("pairing: sunshine \(store.pairing) · sunlight \(companion.pairing)")
        Self.log("sessions: " + (companion.sessions.isEmpty ? "none" : companion.sessions.map {
            "\($0.name ?? $0.gameID) [\($0.provider)/\($0.gameID)] \($0.state ?? "?") ready=\($0.ready ?? false)"
        }.joined(separator: "; ")))
        Self.log("downloads: " + (companion.downloads.isEmpty ? "none" : companion.downloads.values.map {
            "\($0.name ?? $0.id) \($0.state.map { "\($0)" } ?? "?") \($0.progress.map { "\($0)" } ?? "-") hint=\($0.hint ?? "-")"
        }.joined(separator: "; ")))
        for game in companion.games.sorted(by: { $0.name < $1.name }) {
            let size = game.sizeOnDisk.map { String(format: "%.0f MB", Double($0) / 1_000_000) } ?? "-"
            Self.log("game: \(game.provider)/\(game.id) \(game.name) · installed=\(game.installed ?? false) state=\(game.state.map { "\($0)" } ?? "-") running=\(game.running ?? false) size=\(size) kind=\(game.kind ?? "-")")
        }
    }

    private func addHost() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let text = try? String(contentsOf: docs.appendingPathComponent("qa-host.txt"), encoding: .utf8) else {
            Self.log("addhost: no Documents/qa-host.txt"); return
        }
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        store.addHost(address: address) { ok in Self.log("addhost \(address): \(ok ? "added" : "not found")") }
    }

    /// As a touch on the stream: the mouse at the place, then a click.
    private func streamTap() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let text = try? String(contentsOf: docs.appendingPathComponent("qa-tap.txt"), encoding: .utf8) else {
            Self.log("stream.tap: no Documents/qa-tap.txt"); return
        }
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).compactMap { Double($0) }
        guard parts.count >= 2 else { Self.log("stream.tap: want \"x y\" in 0...1"); return }
        let ref: Int16 = 4096
        let x = Int16(min(max(parts[0], 0), 1) * Double(ref)), y = Int16(min(max(parts[1], 0), 1) * Double(ref))
        LiSendMousePositionEvent(x, y, ref, ref)
        // Steam's dialogs missed a click 0.1 s after the move (the hover came first).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
                Self.log("stream.tap at \(parts[0]) \(parts[1])")
            }
        }
    }

    /// A key (Windows virtual key code) pressed and released in the stream.
    private func streamKey(_ code: Int16) {
        LiSendKeyboardEvent(code, CChar(KEY_ACTION_DOWN), 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            LiSendKeyboardEvent(code, CChar(KEY_ACTION_UP), 0)
            Self.log("stream key \(code)")
        }
    }

    /// Controller 0 arrives in the stream (as a real pad does at connection).
    private func streamPadArrives() {
        let buttons: UInt32 = 0xFFFF | UInt32(PADDLE1_FLAG | PADDLE2_FLAG | PADDLE3_FLAG | PADDLE4_FLAG | MISC_FLAG)
        let result = LiSendControllerArrivalEvent(0, 1, UInt8(LI_CTYPE_XBOX), buttons, UInt16(LI_CCAP_ANALOG_TRIGGERS))
        Self.log("stream pad arrived (\(result))")
    }

    /// A button of controller 0, pressed and released.
    private func streamPadButton(_ flag: Int32) {
        LiSendMultiControllerEvent(0, 1, flag, 0, 0, 0, 0, 0, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            LiSendMultiControllerEvent(0, 1, 0, 0, 0, 0, 0, 0, 0)
            Self.log("stream pad button \(flag)")
        }
    }

    private func stopAll() {
        let running = companion.sessions
        guard !running.isEmpty else { Self.log("stopall: no session"); return }
        for session in running {
            guard let item = companion.item(for: session.key) else { Self.log("stopall: no item for \(session.key)"); continue }
            companion.stop(item) { ok in Self.log("stopall: \(session.name ?? session.gameID) stopped=\(ok)") }
        }
    }
}
#endif
