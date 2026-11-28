//
//  GameDetailView.swift
//  Moonshine
//
//  A game's page: hero art, play or resume, the game's own settings, and
//  the details. Genre, description, tags, size, location and play time are
//  shown greyed: Sunshine does not report them.
//

import SwiftUI

private enum GameAction: Hashable {
    case play, quit, bitrate
}

struct GameDetailView: View {
    let hostID: String
    let appID: String

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var focus = 0
    @SwiftUI.State private var confirmQuit = false
    @SwiftUI.State private var busy = false

    private var route: Route { .game(hostID: hostID, appID: appID) }
    private var app: TemporaryApp? { store.game(hostID: hostID, appID: appID) }

    private var actions: [GameAction] {
        guard let app else { return [] }
        var list: [GameAction] = [.play]
        if store.isRunning(app) { list.append(.quit) }
        list.append(.bitrate)
        return list
    }

    /// nil means "follow the default".
    private var bitrateChoices: [Int?] { [nil] + BitratePreset.all.map { $0.kbps } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.background.ignoresSafeArea()
            if let app {
                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .top) {
                            hero(app)
                            content(app)
                                .padding(.horizontal, 20)
                                .padding(.top, 230)
                                .padding(.bottom, 40)
                                .frame(maxWidth: 640)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .ignoresSafeArea(edges: .top)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
            }
            BackButton(action: router.pop)
                .padding(.leading, 16)
                .padding(.top, 6)
        }
        .onPad(route, perform: handle)
        .onChange(of: actions.count) { _, count in focus = min(focus, max(count - 1, 0)) }
    }

    // MARK: Hero

    private func hero(_ app: TemporaryApp) -> some View {
        let _ = (store.artVersion, artwork.version)
        return ZStack {
            if let image = store.backdrop(for: app, artwork: artwork) {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
            } else {
                GeneratedCover(title: "")
            }
            LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0.4),
                                   .init(color: Theme.background.opacity(0.6), location: 0.72),
                                   .init(color: Theme.background, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(height: 440)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    // MARK: Content

    private func content(_ app: TemporaryApp) -> some View {
        let running = store.isRunning(app)
        let pcName = app.host?.name ?? "le PC"
        return VStack(alignment: .leading, spacing: 10) {
            Text("Genre")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .glass(Capsule(), tint: 0.14, border: 0.22)
                .comingSoon()
            title(app)
            Text(metaLine(app))
                .font(.system(size: 13.5))
                .foregroundStyle(Color.white.opacity(0.78))

            VStack(spacing: 10) {
                if running {
                    HStack(spacing: 10) {
                        Circle().fill(Theme.online).frame(width: 10, height: 10).shadow(color: Theme.online, radius: 6)
                        Text("En cours sur \(pcName)")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Theme.online.opacity(0.22)))
                    .overlay(Capsule().strokeBorder(Theme.tealLight.opacity(0.45)))
                }
                actionView(.play, app: app, index: 0)
                if running { actionView(.quit, app: app, index: 1) }
            }
            .padding(.top, 10)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile("Emplacement", "—").comingSoon()
                tile("Taille", "—").comingSoon()
                tile("Dernière session", store.lastPlayedLabel(app))
                tile("Temps de jeu", "—").comingSoon()
            }
            .padding(.top, 4)

            Text("Réglages du jeu")
                .font(.system(size: 20, weight: .bold))
                .padding(.top, 14)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                if action == .bitrate { actionView(action, app: app, index: index) }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("À propos du jeu")
                    .font(.system(size: 20, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("La description, les genres et les infos du jeu arriveront bientôt.")
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(Color.white.opacity(0.82))
                HStack(spacing: 6) {
                    ForEach(["Genre", "Modes", "Tags"], id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
                    }
                }
                .padding(.top, 4)
            }
            .padding(.top, 14)
            .comingSoon()

            infoList(app)
                .padding(.top, 6)

            if artwork.isEnabled {
                Text("Artworks · SteamGridDB")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.top, 2)
            }
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func title(_ app: TemporaryApp) -> some View {
        if let logo = artwork.image(.logo, for: app.name ?? "") {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 300, maxHeight: 110, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityLabel(app.name ?? "")
                .accessibilityAddTraits(.isHeader)
        } else {
            Text((app.name ?? "").uppercased())
                .font(.system(size: 42, weight: .heavy))
                .lineSpacing(-4)
                .minimumScaleFactor(0.5)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func metaLine(_ app: TemporaryApp) -> String {
        var parts: [String] = []
        if let host = app.host { parts.append(host.name) }
        if app.hdrSupported { parts.append("HDR") }
        parts.append(store.isRunning(app) ? "En cours" : store.lastPlayedLabel(app))
        return parts.joined(separator: " · ")
    }

    private func tile(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(key).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.62))
            Text(value).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
    }

    private func infoList(_ app: TemporaryApp) -> some View {
        let host = app.host
        let rows: [(String, String, Bool)] = [
            ("Machine", [host?.name, host?.activeAddress].compactMap { $0 }.joined(separator: " · "), false),
            ("HDR", app.hdrSupported ? "Pris en charge" : "Non", false),
            ("Développeur", "—", true),
            ("Sortie", "—", true),
            ("Modes de jeu", "—", true),
            ("Contrôles", "—", true),
        ]
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 14) {
                    Text(row.0).foregroundStyle(Color.white.opacity(0.65))
                    Spacer(minLength: 8)
                    Text(row.1).fontWeight(.medium).multilineTextAlignment(.trailing)
                }
                .font(.system(size: 13.5))
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    if index < rows.count - 1 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                }
                .comingSoon(row.2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.08, border: 0.18)
    }

    // MARK: Actions

    @ViewBuilder
    private func actionView(_ action: GameAction, app: TemporaryApp, index: Int) -> some View {
        let focused = focus == index
        Group {
            switch action {
            case .play:
                Button { activate(.play, app: app) } label: {
                    HStack(spacing: 9) {
                        if busy { ProgressView().tint(Theme.onAccent) } else { Image(systemName: "play.fill").font(.system(size: 15, weight: .bold)) }
                        Text(store.isRunning(app) ? "Reprendre" : "Jouer")
                            .lineLimit(1)
                    }
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Color.white.opacity(0.95)))
                    .shadow(color: .black.opacity(0.35), radius: 15, y: 12)
                }
                .buttonStyle(.plain)
                .focusRing(focused, corner: 28, scale: 1.03)
            case .quit:
                Button { activate(.quit, app: app) } label: {
                    Text(confirmQuit ? "Appuie encore pour arrêter" : "Arrêter le jeu")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(confirmQuit ? Color(red: 0.996, green: 0.792, blue: 0.792) : Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .glass(Capsule(), tint: confirmQuit ? 0.06 : 0.12, border: 0.24)
                        .background(Capsule().fill(confirmQuit ? Theme.offline.opacity(0.18) : .clear))
                }
                .buttonStyle(.plain)
                .focusRing(focused, corner: 25, scale: 1.03)
            case .bitrate:
                let kbps = prefs.gameBitrate(hostID: hostID, appID: appID)
                MenuRow(symbol: "speedometer", title: "Débit pour ce jeu",
                        subtitle: kbps == nil ? "Par défaut : \(BitrateFormat.label(prefs.bitrateKbps))" : nil,
                        focused: focused) {
                    ValueStepper(value: kbps.map { BitrateFormat.mbps($0) } ?? "Défaut", focused: focused)
                }
                .onTapGesture { focus = index; activate(.bitrate, app: app) }
            }
        }
        .id(index)
    }

    private func activate(_ action: GameAction, app: TemporaryApp) {
        switch action {
        case .play:
            launcher?.launch(app)
        case .quit:
            if confirmQuit {
                confirmQuit = false
                busy = true
                store.quit(app) { _ in busy = false }
            } else {
                confirmQuit = true
            }
        case .bitrate:
            router.push(.bitrate(hostID: hostID, appID: appID))
        }
    }

    private func cycleBitrate(by delta: Int) {
        let current = prefs.gameBitrate(hostID: hostID, appID: appID)
        let index = bitrateChoices.firstIndex(of: current) ?? 0
        let next = bitrateChoices[min(max(index + delta, 0), bitrateChoices.count - 1)]
        prefs.setGameBitrate(next, hostID: hostID, appID: appID)
    }

    private func handle(_ button: PadButton) {
        guard let app else { if button == .b { router.pop() }; return }
        let list = actions
        if button != .a { confirmQuit = false }
        switch button {
        case .up: focus = step(focus, by: -1, count: list.count)
        case .down: focus = step(focus, by: 1, count: list.count)
        case .left where list[focus] == .bitrate: cycleBitrate(by: -1)
        case .right where list[focus] == .bitrate: cycleBitrate(by: 1)
        case .a: activate(list[focus], app: app)
        case .x: launcher?.launch(app)
        case .b: router.pop()
        default: break
        }
    }
}
