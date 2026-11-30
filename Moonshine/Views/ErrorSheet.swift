//
//  ErrorSheet.swift
//  Moonshine
//
//  The error popup: what failed (the action, the PC), why, what to do,
//  the technical details on request, and the actions that may help:
//  Réessayer, Redémarrer Sunshine (when the PC's Sunlight can,
//  "sunshine_restart"), Relancer the game once Sunshine is back, OK. Also
//  Sunshine's restart asked from the host's menu (no error). Fully usable
//  with a controller: up/down, A to choose, B for OK, Y for the details.
//

import SwiftUI

struct ErrorSheet: View {
    let popup: ErrorPopup
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var companion: CompanionStore
    @Environment(\.launcher) private var launcher
    @ObservedObject private var pad = Gamepad.shared
    @SwiftUI.State private var focus = 0
    @SwiftUI.State private var showDetails = false
    /// Up on the first button: the card's top (its title) in view.
    @SwiftUI.State private var showsTop = 0

    private enum Choice: Hashable {
        case retry, restart, confirmRestart, cancelRestart, relaunch, details, ok
    }

    private var alert: MoonshineAlert? { popup.alert }
    private var flow: SunshineRestartFlow { companion.restartFlow }
    private var pcName: String {
        popup.hostID.flatMap { id in store.hosts.first { $0.uuid == id }?.name } ?? alert?.host ?? "le PC"
    }

    /// Sunshine's own trouble, on the PC whose Sunlight is connected.
    private var offersRestart: Bool {
        guard companion.canRestartSunshine, popup.hostID == nil || popup.hostID == store.selectedHostID else { return false }
        guard let issue = alert?.issue else { return true }
        switch issue {
        case .invalidResponse, .sunshineStatus, .notStarted, .timeout, .unreachable, .streamFailed: return true
        default: return false
        }
    }

    private var choices: [Choice] {
        var list: [Choice] = []
        switch flow.phase {
        case .confirming where offersRestart:
            list = [.confirmRestart, .cancelRestart]
        case .restarting where offersRestart:
            list = [.ok]
        case .succeeded where offersRestart:
            if popup.relaunch != nil { list.append(.relaunch) }
            list.append(.ok)
        default:
            if popup.retry != nil { list.append(.retry) }
            if offersRestart { list.append(.restart) }
            list.append(.ok)
        }
        if alert != nil { list.append(.details) }
        return list
    }

    private var focused: Choice? { choices.indices.contains(focus) ? choices[focus] : choices.first }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                    .onTapGesture { if !flow.isBusy { close() } }
                ScrollViewReader { proxy in
                    ScrollView {
                        card
                            .frame(maxWidth: 460)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 24)
                            .frame(minHeight: geo.size.height)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    // The card can be taller than the screen (landscape, the
                    // details): the controller's focus scrolls into view.
                    .onChange(of: focus) { reveal(proxy) }
                    .onChange(of: showDetails) { reveal(proxy) }
                    .onChange(of: showsTop) {
                        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(Self.cardTop, anchor: .top) }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onReceive(Gamepad.shared.events, perform: handle)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-MoonshineErrorDetails") { showDetails = true }
            #endif
            if alert == nil { companion.askRestart() } else if offersRestart { companion.refreshSunshine() }
        }
        .onChange(of: choices) { _, list in focus = min(focus, max(list.count - 1, 0)) }
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            header.id(Self.cardTop)
            if offersRestart { restartSection }
            if showDetails, let alert { detailsBox(alert.details) }
            buttons
        }
        .foregroundStyle(Theme.text)
        .padding(20)
        .glass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: 0.12, border: 0.26)
        .shadow(color: .black.opacity(0.55), radius: 45, y: 30)
    }

    private static let cardTop = "cardTop"

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: alert == nil ? "arrow.clockwise.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(alert == nil ? Theme.text : Theme.attention)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.surfaceHigh))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let context = alert?.context ?? (alert == nil ? pcName : nil) {
                    Text(context)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textDim)
                }
                Text(alert?.title ?? "Redémarrer Sunshine")
                    .font(.system(size: 20, weight: .bold)).tracking(-0.3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(alert?.message ?? sunshineLine)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Sunshine's state, for the host's menu.
    private var sunshineLine: String {
        guard let status = companion.sunshine else { return "État de Sunshine inconnu." }
        return "Sunshine : \(status.label.lowercased())" + (status.reason.map { ". \($0)" } ?? ".")
    }

    @ViewBuilder
    private var restartSection: some View {
        switch flow.phase {
        case .confirming:
            infoLine("arrow.clockwise", "Redémarrer Sunshine sur \(pcName) ? Aucun stream n'est en cours : rien ne sera interrompu.",
                     color: Theme.text)
        case .restarting:
            HStack(spacing: 10) {
                ProgressView().tint(Theme.text)
                Text("Redémarrage de Sunshine sur \(pcName)…").font(.system(size: 14, weight: .semibold))
            }
        case .succeeded:
            infoLine("checkmark.circle.fill", "Sunshine a redémarré.", color: Theme.online)
        case .failed(let message):
            infoLine("xmark.octagon.fill", message, color: Theme.offline)
        case .idle:
            if let blocker = companion.restartBlocker {
                infoLine("hand.raised.fill", "Redémarrage impossible : \(blocker)", color: Theme.textDim)
            }
        }
    }

    private func infoLine(_ symbol: String, _ text: String, color: Color) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.system(size: 14))
    }

    private func detailsBox(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(Theme.text.opacity(0.85))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.35)))
    }

    // MARK: Buttons

    private var buttons: some View {
        VStack(spacing: 10) {
            ForEach(Array(choices.enumerated()), id: \.element) { index, choice in
                button(choice, focused: pad.isConnected && focused == choice)
                    .id(choice)
                    .onTapGesture { focus = index; activate(choice) }
            }
        }
    }

    /// The focused button in view, scrolling no more than needed.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard pad.isConnected, let focused else { return }
        // After the details' layout (they open animated).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(focused) }
        }
    }

    private func title(_ choice: Choice) -> String {
        switch choice {
        case .retry: return "Réessayer"
        case .restart: return "Redémarrer Sunshine"
        case .confirmRestart: return "Redémarrer"
        case .cancelRestart: return "Annuler"
        case .relaunch: return "Relancer \(popup.relaunch?.name ?? "le jeu")"
        case .details: return showDetails ? "Masquer les détails" : "Détails"
        case .ok: return "OK"
        }
    }

    private func enabled(_ choice: Choice) -> Bool {
        switch choice {
        case .restart, .confirmRestart: return companion.restartBlocker == nil
        default: return true
        }
    }

    private func isPrimary(_ choice: Choice) -> Bool {
        choice == choices.first && choice != .details && choice != .cancelRestart
    }

    @ViewBuilder
    private func button(_ choice: Choice, focused: Bool) -> some View {
        let primary = isPrimary(choice)
        HStack(spacing: 8) {
            if pad.isConnected {
                if focused { PadGlyph(label: "A") }
                else if choice == .ok || choice == .cancelRestart { PadGlyph(label: "B") }
                else if choice == .details { PadGlyph(label: "Y") }
            }
            if choice == .details {
                Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .bold))
            }
            Text(title(choice))
        }
        .font(.system(size: choice == .details ? 14 : 16, weight: primary ? .bold : .semibold))
        .foregroundStyle(primary ? Theme.onAccent : Theme.text)
        .frame(maxWidth: .infinity, minHeight: choice == .details ? 40 : 50)
        .background { if primary { Capsule().fill(Theme.accent) } }
        .glass(Capsule(), tint: primary ? 0 : 0.14, border: primary ? 0 : 0.26)
        .overlay(Capsule().strokeBorder(Color.white, lineWidth: focused && !primary ? 2 : 0))
        .scaleEffect(focused ? 1.03 : 1)
        .opacity(enabled(choice) ? 1 : 0.4)
        .animation(Theme.focusSpring, value: focused)
        .contentShape(Capsule())
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Actions

    private func activate(_ choice: Choice) {
        guard enabled(choice) else { return }
        switch choice {
        case .retry:
            let retry = popup.retry
            close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { retry?() }
        case .restart: companion.askRestart()
        case .confirmRestart: companion.confirmRestart()
        case .cancelRestart:
            companion.dismissRestart()
            if alert == nil { close() }
        case .relaunch:
            let item = popup.relaunch
            close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if let item { launcher?.launch(item) } }
        case .details: withAnimation(.easeInOut(duration: 0.2)) { showDetails.toggle() }
        case .ok: close()
        }
    }

    private func close() {
        companion.dismissRestart()
        store.dismissPopup()
    }

    private func handle(_ button: PadButton) {
        // After this event reached every screen: the one under the popup
        // must not take an A or B that closed it.
        DispatchQueue.main.async { self.apply(button) }
    }

    private func apply(_ button: PadButton) {
        let list = choices
        switch button {
        case .up, .left:
            if focus == 0, button == .up { showsTop += 1 }
            focus = max(min(focus, list.count - 1) - 1, 0)
        case .down, .right: focus = min(focus + 1, list.count - 1)
        case .a: if let focused { activate(focused) }
        case .b:
            if flow.phase == .confirming && offersRestart { activate(.cancelRestart) } else { close() }
        case .y: if alert != nil { activate(.details) }
        default: break
        }
    }
}
