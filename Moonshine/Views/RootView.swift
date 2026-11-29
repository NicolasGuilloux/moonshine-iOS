//
//  RootView.swift
//  Moonshine
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var companion: CompanionStore
    @EnvironmentObject private var router: Router

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            LibraryView()
            ForEach(Array(router.stack.enumerated()), id: \.offset) { index, route in
                screen(route)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
                    .zIndex(Double(index + 1))
            }
        }
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(toast.isError ? 5 : 3))
                        withAnimation { if store.toast?.id == toast.id { store.toast = nil } }
                    }
            }
        }
        .overlay {
            if let item = store.launching {
                LaunchOverlay(item: item)
                    .transition(.opacity)
                    .zIndex(50)
            }
        }
        .overlay {
            if let request = store.switchRequest {
                SwitchPrompt(request: request)
                    .transition(.opacity)
                    .zIndex(60)
            }
        }
        .overlay {
            // A question of the PC's provider ("prompts"); one at a time.
            if let prompt = companion.prompts.presented, store.launching == nil, store.switchRequest == nil {
                PromptSheet(prompt: prompt)
                    .id(prompt.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(70)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: companion.prompts.presented?.id)
        .animation(.easeInOut(duration: 0.25), value: store.launching?.id)
        .animation(.easeInOut(duration: 0.2), value: store.switchRequest?.item.id)
        .preferredColorScheme(.dark)
        .onChange(of: store.pairing) { _, state in
            if state != .idle, router.top != .pairing { router.push(.pairing) }
            if state == .idle, router.top == .pairing { router.pop() }
        }
    }

    @ViewBuilder
    private func screen(_ route: Route) -> some View {
        switch route {
        case .library: LibraryView()
        case .game(let hostID, let appID): GameDetailView(hostID: hostID, appID: appID)
        case .games(let filter): GamesView(initialFilter: filter)
        case .hosts: HostsView()
        case .addHost: AddHostView()
        case .pairing: PairingView()
        case .settings: SettingsView()
        case .sunshine: SunshineSettingsView()
        case .bitrate(let hostID, let appID): BitrateView(hostID: hostID, appID: appID)
        case .companion: CompanionView()
        }
    }
}

/// "Lancement sur <PC>": shown from the tap on Play until the stream view
/// takes over. Moonlight reports the connection stages inside the stream
/// view, so only the first step is live here; the next ones stay pending.
struct LaunchOverlay: View {
    let item: GameItem
    @EnvironmentObject private var store: HostStore
    @Environment(\.launcher) private var launcher
    @SwiftUI.State private var start = Date()

    var body: some View {
        let host = store.hosts.first { $0.uuid == item.hostID }
        let pcName = host?.name ?? "le PC"
        ZStack {
            Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).ignoresSafeArea()
            Color(red: 0.02, green: 0.02, blue: 0.04).opacity(0.45).ignoresSafeArea()
            TimelineView(.periodic(from: start, by: 0.1)) { context in
                let elapsed = context.date.timeIntervalSince(start)
                VStack(spacing: 18) {
                    // The name is right under it: the cover without its logo.
                    CoverArt(item: item, logoFree: true)
                        .frame(width: 130, height: 195)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 18)
                    VStack(spacing: 4) {
                        Text("Lancement sur \(pcName) · 0:\(String(format: "%02d", Int(elapsed)))")
                            .font(.system(size: 13)).foregroundStyle(Theme.textDim).monospacedDigit()
                        Text(item.name)
                            .font(.system(size: 24, weight: .bold)).tracking(-0.3)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        if let closing = store.closingName {
                            step("Fermeture de \(closing)", active: true, spin: elapsed)
                        }
                        if item.app == nil {
                            step("Préparation de \(item.name) sur \(pcName)", active: store.closingName == nil && store.queueingOnPC, spin: elapsed)
                        }
                        step("Connexion à \(pcName)\(host?.activeAddress.map { " (\($0))" } ?? "")",
                             active: store.closingName == nil && !store.queueingOnPC, spin: elapsed)
                        step("Démarrage de \(item.name)", active: false, spin: elapsed)
                        step("En attente de la fenêtre du jeu", active: false, spin: elapsed)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    IndeterminateBar(phase: elapsed)
                    Button { launcher?.cancelLaunch() } label: {
                        Text("Annuler")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .glass(Capsule(), tint: 0.14, border: 0.26)
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Theme.text)
                .padding(.top, 26).padding(.horizontal, 22).padding(.bottom, 22)
                .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), tint: 0.10, border: 0.26)
                .shadow(color: .black.opacity(0.55), radius: 45, y: 40)
                .frame(maxWidth: 420)
                .padding(.horizontal, 20)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lancement de \(item.name)")
        .onReceive(Gamepad.shared.events) { button in
            // Next turn: screens skip pad events while this is up, and
            // closing it now would let them handle this B as well.
            if button == .b { DispatchQueue.main.async { launcher?.cancelLaunch() } }
        }
    }

    private func step(_ title: String, active: Bool, spin: Double) -> some View {
        HStack(spacing: 10) {
            if active {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.4)
                    Circle().trim(from: 0, to: 0.25).stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(spin * 300))
                }
                .frame(width: 16, height: 16)
            } else {
                Circle().stroke(Color.white.opacity(0.3), lineWidth: 2).frame(width: 16, height: 16)
            }
            Text(title).font(.system(size: 14)).lineLimit(1)
                .foregroundStyle(active ? Theme.text : Theme.text.opacity(0.5))
        }
    }
}

/// Asks to close the app running on the PC before launching another one.
struct SwitchPrompt: View {
    let request: SwitchRequest
    @EnvironmentObject private var store: HostStore
    @Environment(\.launcher) private var launcher
    @ObservedObject private var pad = Gamepad.shared

    var body: some View {
        let pcName = store.hosts.first { $0.uuid == request.item.hostID }?.name ?? "le PC"
        let runningName = request.running?.name ?? "Une autre application"
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { launcher?.cancelSwitch() }
            VStack(spacing: 18) {
                HStack(spacing: -28) {
                    if let running = request.running { cover(running).rotationEffect(.degrees(-6)) }
                    cover(request.item).rotationEffect(.degrees(request.running == nil ? 0 : 6))
                }
                VStack(spacing: 6) {
                    Text("\(runningName) est en cours")
                        .font(.system(size: 21, weight: .bold)).tracking(-0.3)
                    Text("Ferme-le sur \(pcName) pour lancer \(request.item.name). Une partie non sauvegardée sera perdue.")
                        .font(.system(size: 14)).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button { launcher?.confirmSwitch() } label: {
                        HStack(spacing: 8) {
                            if pad.isConnected { PadGlyph(label: "A") }
                            Text("Fermer et lancer")
                        }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Capsule().fill(Theme.accent))
                    }
                    Button { launcher?.cancelSwitch() } label: {
                        HStack(spacing: 8) {
                            if pad.isConnected { PadGlyph(label: "B") }
                            Text("Annuler")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .glass(Capsule(), tint: 0.14, border: 0.26)
                    }
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Theme.text)
            .padding(.top, 26).padding(.horizontal, 22).padding(.bottom, 22)
            .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), tint: 0.10, border: 0.26)
            .shadow(color: .black.opacity(0.55), radius: 45, y: 40)
            .frame(maxWidth: 420)
            .padding(.horizontal, 20)
        }
        .accessibilityElement(children: .contain)
        .onReceive(Gamepad.shared.events) { button in
            switch button {
            case .a: launcher?.confirmSwitch()
            case .b: DispatchQueue.main.async { launcher?.cancelSwitch() }
            default: break
            }
        }
    }

    private func cover(_ item: GameItem) -> some View {
        CoverArt(item: item)
            .frame(width: 96, height: 144)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
            .shadow(color: .black.opacity(0.5), radius: 16, y: 12)
    }
}

/// A light sweeping along a track, for waits of unknown length.
struct IndeterminateBar: View {
    let phase: Double
    var body: some View {
        GeometryReader { geo in
            let t = phase.truncatingRemainder(dividingBy: 1.6) / 1.6
            let w = geo.size.width
            Capsule().fill(Color.white.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0), .white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * 0.35)
                        .offset(x: CGFloat(t) * w * 1.35 - w * 0.35)
                }
                .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
