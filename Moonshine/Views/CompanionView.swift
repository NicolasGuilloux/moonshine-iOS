//
//  CompanionView.swift
//  Moonshine
//
//  Sunlight for the selected PC: whether it was found, pairing with a PIN
//  approved on the PC, an address typed by hand, and forgetting it.
//

import SwiftUI

private enum CompanionAction: Hashable {
    case pair, useSunshine, cancelPairing, retry, refresh, address, connectAddress, forget
}

struct CompanionView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var companion: CompanionStore

    @SwiftUI.State private var focus = 0
    @SwiftUI.State private var address = ""
    @SwiftUI.State private var connecting = false
    @SwiftUI.State private var addressError: String?
    @SwiftUI.State private var confirmForget = false
    @FocusState private var fieldFocused: Bool

    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    private var isPairing: Bool {
        switch companion.pairing {
        case .starting, .waiting: return true
        default: return false
        }
    }

    private var actions: [CompanionAction] {
        if isPairing { return [.cancelPairing] }
        var list: [CompanionAction] = []
        switch companion.pairing {
        case .expired, .denied, .failed: list.append(.pair)
        default: break
        }
        switch companion.status {
        case .none: break
        case .unpaired:
            if companion.canUseSunshinePairing { list.append(.useSunshine) }
            if !list.contains(.pair) { list.append(.pair) }
        case .connecting: break
        case .connected: list.append(.refresh)
        case .unreachable: list.append(.retry)
        }
        if companion.status != .connected { list += [.address, .connectAddress] }
        if companion.record != nil { list.append(.forget) }
        return list
    }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ScreenHeader(title: "Sunlight", subtitle: "Le compagnon de Moonshine sur \(pcName)", back: back)
                        Text("Sunlight tourne à côté de Sunshine sur le PC : il liste tous tes jeux, installés ou non, les installe sans lancer de stream et donne leurs jaquettes et leurs infos.")
                            .font(.callout)
                            .foregroundStyle(Theme.textDim)
                        statusCard
                        if isPairing { pinCard }
                        let list = actions
                        ForEach(Array(list.enumerated()), id: \.element) { index, action in
                            actionView(action, focused: focus == index)
                                .id(index)
                                .onTapGesture { focus = index; activate(action) }
                        }
                        if let fp = companion.record?.fingerprint {
                            Text("Certificat épinglé · SHA-256 \(fp.prefix(16))…")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
            }
            .safeAreaInset(edge: .bottom) {
                HStack { Spacer(); HintBar(hints: [("A", "Choisir"), ("B", isPairing ? "Annuler" : "Retour")]); Spacer() }
                    .padding(.bottom, 8)
            }
        }
        .onPad(.companion, perform: handle)
        // Leaving the screen withdraws a PIN still waiting on the PC.
        .onDisappear { if isPairing { companion.cancelPairing() } }
        .onAppear {
            if let record = companion.record, record.manual { address = record.endpoint.host }
        }
        .onChange(of: actions) { _, list in focus = min(focus, max(list.count - 1, 0)) }
        .onChange(of: companion.status) { _, status in
            if status == .connected { confirmForget = false }
        }
    }

    // MARK: Status

    private var statusCard: some View {
        let (symbol, color, title, detail) = statusContent
        return HStack(alignment: .top, spacing: 14) {
            Group {
                if companion.status == .connecting || connecting {
                    ProgressView().tint(Theme.text)
                } else {
                    Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(color)
                }
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 17, weight: .bold))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13.5)).foregroundStyle(Theme.textDim)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.text)
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.08, border: 0.2)
    }

    private var statusContent: (String, Color, String, String) {
        let record = companion.record
        let address = record.map { "\($0.endpoint.host):\($0.endpoint.port)" } ?? ""
        switch companion.pairing {
        case .expired:
            return ("clock.badge.xmark", Theme.offline, "Le code a expiré", "Il n'a pas été approuvé sur le PC à temps (5 minutes). Recommence.")
        case .denied:
            return ("hand.raised.fill", Theme.offline, "Refusé sur le PC", "L'appairage a été refusé sur \(pcName). Recommence si c'était une erreur.")
        case .failed(let message):
            return ("xmark.octagon.fill", Theme.offline, "L'appairage a échoué", message)
        default: break
        }
        switch companion.status {
        case .none:
            if let found = companion.discoveredForSelected {
                return ("antenna.radiowaves.left.and.right", Theme.tealLight, "Sunlight détecté", "\(found.name), en attente de son adresse…")
            }
            return ("questionmark.circle", Theme.textDim, "Aucun Sunlight détecté",
                    "Installe Sunlight à côté de Sunshine sur \(pcName) (github.com/NicolasGuilloux/sunlight). Moonshine le trouve sur le réseau local, ou avec son adresse ci-dessous.")
        case .unpaired:
            return ("link", Theme.accent, "Sunlight détecté · à appairer", "\(record?.name ?? pcName) · \(address)")
        case .connecting:
            return ("antenna.radiowaves.left.and.right", Theme.tealLight, "Connexion à Sunlight…", address)
        case .connected:
            let installed = companion.games.filter(\.isInstalled).count
            var parts = ["\(installed) installés sur \(companion.games.count) jeux"]
            if let version = companion.info?.version { parts.append(version.first?.isNumber == true ? "v\(version)" : version) }
            parts.append(address)
            let title = companion.authMode == .sunshine ? "Connecté via l'appairage Sunshine" : "Connecté à \(record?.name ?? "Sunlight")"
            if companion.authMode == .sunshine, let name = record?.name { parts.insert(name, at: 0) }
            return ("checkmark.circle.fill", Theme.online, title, parts.joined(separator: " · "))
        case .unreachable(let message):
            return ("wifi.exclamationmark", Theme.offline, "Sunlight injoignable", "\(message)\n\(address)")
        }
    }

    private var pinCard: some View {
        let pin = companion.pairing.pin ?? ""
        let host = companion.record?.endpoint.host ?? "le-pc"
        return VStack(spacing: 16) {
            HStack(spacing: 10) {
                ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.system(size: 42, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .frame(width: 58, height: 74)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surfaceHigh))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Code \(pin.map(String.init).joined(separator: " "))")
            VStack(spacing: 6) {
                Text("Approuve ce code sur \(pcName)")
                    .font(.system(size: 16, weight: .semibold))
                Text("Dans l'interface web de Sunlight (https://\(host):47900, page Appareils), ou dans un terminal du PC :")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.textDim)
                    .multilineTextAlignment(.center)
                Text("sunlight pair approve \(pin)")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                ProgressView().tint(Theme.textDim)
                Text(companion.pairing == .starting(pin: pin) ? "Envoi de la demande…" : "En attente de l'approbation…")
                    .font(.system(size: 13)).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), tint: 0.10, border: 0.24)
    }

    // MARK: Actions

    @ViewBuilder
    private func actionView(_ action: CompanionAction, focused: Bool) -> some View {
        switch action {
        case .pair:
            MenuRow(symbol: "link.badge.plus", title: "Appairer", subtitle: "Un code s'affiche, à approuver sur le PC", focused: focused)
        case .useSunshine:
            MenuRow(symbol: "checkmark.shield", title: "Utiliser l'appairage Sunshine",
                    subtitle: "Sans code : Sunlight reconnaît ce PC appairé dans Moonlight", focused: focused)
        case .cancelPairing:
            MenuRow(symbol: "xmark", title: "Annuler l'appairage", focused: focused)
        case .retry:
            MenuRow(symbol: "arrow.clockwise", title: "Réessayer", focused: focused)
        case .refresh:
            MenuRow(symbol: "arrow.clockwise", title: "Actualiser la bibliothèque",
                    subtitle: "Relit les jeux possédés et installés sur le PC", focused: focused)
        case .address:
            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: $address, prompt: Text("Adresse de Sunlight, ex. 192.168.1.20").foregroundStyle(Theme.textDim))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($fieldFocused)
                    .onSubmit(connectAddress)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: Theme.corner)
                        .strokeBorder(Theme.accent.opacity(fieldFocused || focused ? 1 : 0.4), lineWidth: 1.5))
                    .focusRing(focused, scale: 1.02)
                if let addressError {
                    Text(addressError).font(.footnote).foregroundStyle(Theme.offline)
                }
            }
        case .connectAddress:
            MenuRow(symbol: "network", title: connecting ? "Connexion…" : "Se connecter à cette adresse",
                    subtitle: "Port \(SunlightEndpoint.defaultPort) par défaut", focused: focused)
                .comingSoon(address.trimmingCharacters(in: .whitespaces).isEmpty || connecting)
        case .forget:
            MenuRow(symbol: "trash", title: confirmForget ? "Appuie encore pour oublier" : "Oublier ce Sunlight",
                    subtitle: companion.authMode == .sunshine
                        ? "Arrête de l'utiliser ici ; l'appairage se retire dans Sunshine"
                        : "Révoque cet appareil sur le PC quand Sunlight le permet",
                    focused: focused, destructive: true)
        }
    }

    private func activate(_ action: CompanionAction) {
        if action != .forget { confirmForget = false }
        switch action {
        case .pair: companion.startPairing()
        case .useSunshine: companion.useSunshinePairing()
        case .cancelPairing: companion.cancelPairing()
        case .retry: companion.connect()
        case .refresh:
            companion.refresh(rescan: true)
            store.show("Actualisation de la bibliothèque de \(pcName)")
        case .address: fieldFocused = true
        case .connectAddress: connectAddress()
        case .forget:
            if confirmForget {
                confirmForget = false
                companion.forget()
            } else {
                confirmForget = true
            }
        }
    }

    private func connectAddress() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !connecting else { return }
        fieldFocused = false
        connecting = true
        addressError = nil
        companion.addManually(address: text) { error in
            connecting = false
            addressError = error
        }
    }

    private func back() {
        if isPairing { companion.cancelPairing() }
        router.pop()
    }

    private func handle(_ button: PadButton) {
        let list = actions
        if button != .a { confirmForget = false }
        switch button {
        case .up: focus = step(focus, by: -1, count: list.count)
        case .down: focus = step(focus, by: 1, count: list.count)
        case .a: if list.indices.contains(focus) { activate(list[focus]) }
        case .b:
            if fieldFocused { fieldFocused = false } else if isPairing { companion.cancelPairing() } else { router.pop() }
        default: break
        }
    }
}
