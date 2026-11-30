//
//  HostsView.swift
//  Moonshine
//

import SwiftUI

struct HostsView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var companion: CompanionStore

    @SwiftUI.State private var focus = 0
    @SwiftUI.State private var confirmRemove: String?

    /// Hosts, "Redémarrer Sunshine" (when the PC's Sunlight can), then "add".
    private var count: Int { store.hosts.count + (showsRestart ? 1 : 0) + 1 }
    private var showsRestart: Bool { companion.canRestartSunshine && store.selectedHost != nil }
    private var restartIndex: Int? { showsRestart ? store.hosts.count : nil }
    private var addIndex: Int { store.hosts.count + (showsRestart ? 1 : 0) }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "PC", subtitle: "Tes machines avec Sunshine", back: router.pop)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(Array(store.hosts.enumerated()), id: \.element.uuid) { index, host in
                                hostRow(host, focused: focus == index)
                                    .id(index)
                                    .onTapGesture { focus = index; choose(host) }
                            }
                            if let index = restartIndex { restartRow(focused: focus == index).id(index) }
                            MenuRow(symbol: "plus.circle.fill", title: "Ajouter un PC",
                                    subtitle: "Avec son adresse IP ou son nom", focused: focus == addIndex)
                                .id(addIndex)
                                .onTapGesture { router.push(.addHost) }
                        }
                        // Room for the focused row's glow (and its scale)
                        // inside the scroll view, which clips…
                        .padding(.vertical, 40)
                        .padding(.horizontal, 48)
                    }
                    // …while the rows stay where they were.
                    .padding(.horizontal, -44)
                    .padding(.vertical, -34)
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onPad(.hosts, perform: handle)
    }

    private func hostRow(_ host: TemporaryHost, focused: Bool) -> some View {
        let selected = host.uuid == store.selectedHostID
        return MenuRow(symbol: host.state == .online ? "desktopcomputer" : "moon.zzz.fill",
                       title: confirmRemove == host.uuid ? "Appuie encore sur Y pour supprimer" : host.name,
                       subtitle: status(host), focused: focused, destructive: confirmRemove == host.uuid) {
            HStack(spacing: 10) {
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent).font(.body.weight(.bold)) }
                Circle().fill(color(host)).frame(width: 10, height: 10)
            }
        }
    }

    /// Sunshine's state on the selected PC, as its Sunlight reports it.
    private func restartRow(focused: Bool) -> some View {
        let pc = store.selectedHost?.name ?? "le PC"
        let status = companion.sunshine
        var subtitle = "Sunshine : " + (status?.label.lowercased() ?? "état inconnu")
        if let reason = status?.reason, status?.state != .ok { subtitle += " · \(reason)" }
        let trouble = status?.isTrouble == true || store.selectedHostIssue != nil
        return MenuRow(symbol: "arrow.clockwise.circle.fill", title: "Redémarrer Sunshine sur \(pc)",
                       subtitle: subtitle, focused: focused) {
            Circle().fill(status?.state == .restarting ? Theme.textDim : trouble ? Theme.attention : Theme.online)
                .frame(width: 10, height: 10)
        }
        .onTapGesture { restart() }
    }

    private func restart() {
        guard let id = store.selectedHostID else { return }
        store.presentRestart(hostID: id)
    }

    private func status(_ host: TemporaryHost) -> String {
        var parts: [String] = []
        switch host.state {
        case .online: parts.append("En ligne")
        case .offline: parts.append("Hors ligne")
        default: parts.append("Connexion…")
        }
        if host.state == .online {
            parts.append(host.pairState == .paired ? "appairé" : "non appairé")
        }
        if let address = host.activeAddress { parts.append(address) }
        // Paired with a PIN (a token), or connected through Sunshine's
        // pairing (no token: auth stays set until Sunlight refuses it).
        if let record = companion.records[host.uuid] {
            parts.append(record.paired || record.auth != nil ? "Sunlight" : "Sunlight à appairer")
        }
        if let game = store.runningGame(on: host)?.name { parts.append("joue à \(game)") }
        if let issue = store.hostIssues[host.uuid] { parts.append(issue.title) }
        return parts.joined(separator: " · ")
    }

    private func color(_ host: TemporaryHost) -> Color {
        switch host.state {
        case .online: return host.pairState == .paired ? Theme.online : Theme.accent
        case .offline: return Theme.offline
        default: return Theme.textDim
        }
    }

    private func choose(_ host: TemporaryHost) {
        store.select(host)
        if host.state == .online && host.pairState != .paired { return } // pairing screen opens
        router.pop()
    }

    private func handle(_ button: PadButton) {
        if button != .y { confirmRemove = nil }
        switch button {
        case .up: focus = step(focus, by: -1, count: count)
        case .down: focus = step(focus, by: 1, count: count)
        case .b: router.pop()
        case .a:
            if focus < store.hosts.count { choose(store.hosts[focus]) }
            else if focus == restartIndex { restart() }
            else { router.push(.addHost) }
        case .x:
            if focus < store.hosts.count { store.wake(store.hosts[focus]) }
        case .y:
            guard focus < store.hosts.count else { return }
            let host = store.hosts[focus]
            if confirmRemove == host.uuid {
                confirmRemove = nil
                store.remove(host)
                focus = step(focus, by: 0, count: count)
            } else {
                confirmRemove = host.uuid
            }
        default: break
        }
    }
}

struct PairingView: View {
    @EnvironmentObject private var store: HostStore

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(spacing: 22) {
                switch store.pairing {
                case .contacting(let name):
                    ProgressView().tint(Theme.accent).scaleEffect(1.5)
                    Text("Connexion à \(name)…").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                case .showPIN(let pin, let host):
                    Image(systemName: "link.circle.fill").font(.system(size: 52)).foregroundStyle(Theme.accent)
                    Text("Appairer \(host)").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
                    HStack(spacing: 12) {
                        ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                            Text(String(digit))
                                .font(.system(size: 46, weight: .heavy, design: .rounded))
                                .foregroundStyle(Theme.text)
                                .frame(width: 62, height: 78)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surfaceHigh))
                        }
                    }
                    Text("Ouvre l'interface web de Sunshine sur le PC (onglet PIN, https://localhost:47990) et saisis ce code.")
                        .font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                case .failed(let message):
                    Image(systemName: "xmark.octagon.fill").font(.system(size: 52)).foregroundStyle(Theme.offline)
                    Text("L'appairage a échoué").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
                    Text(message).font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                case .idle:
                    EmptyView()
                }
                Button(action: store.cancelPairing) {
                    Text(isFailed ? "Fermer" : "Annuler")
                        .font(.headline)
                        .foregroundStyle(Theme.background)
                        .padding(.horizontal, 28).padding(.vertical, 12)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
            }
            .padding(24)
        }
        .onPad(.pairing) { button in
            if button == .b || (button == .a && isFailed) { store.cancelPairing() }
        }
    }

    private var isFailed: Bool {
        if case .failed = store.pairing { return true }
        return false
    }
}
