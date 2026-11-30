//
//  GameDetailView.swift
//  Moonshine
//
//  A game's page: hero art, play or resume, the game's own settings, and
//  the details. With Sunlight: install, cancel, pause and uninstall
//  without a stream, the download's progress, and the game's description,
//  genres, screenshots, size, location and play time. Without it, those
//  details stay greyed: Sunshine does not report them.
//

import SwiftUI

private enum GameAction: Hashable {
    case play, quit, install, cancel, pause, resume, update, bitrate, uninstall
    /// A question of the provider waits ("prompts"): "Choisir l'emplacement".
    case prompt

    /// Rows of the "Réglages du jeu" section.
    var isSetting: Bool { [.bitrate, .uninstall].contains(self) }
}

struct GameDetailView: View {
    let hostID: String
    let appID: String

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore
    @AppStorage(LibraryHero.styleKey) private var heroStyle = LibraryHero.Style.smart.rawValue
    /// The screen is taller than wide ("Jaquette sans logo" applies there only).
    @SwiftUI.State private var portrait = true
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var focus = 0
    @SwiftUI.State private var confirm: GameAction?
    @SwiftUI.State private var busy = false
    @SwiftUI.State private var expanded = false

    private var route: Route { .game(hostID: hostID, appID: appID) }
    private var item: GameItem? { companion.item(hostID: hostID, id: appID) }
    private var details: SunlightDetails? { item?.key.flatMap { companion.details[$0]?.details } }
    private var caps: SunlightCapabilities? { item.flatMap { companion.capabilities(for: $0) } }

    private var actions: [GameAction] {
        guard let item else { return [] }
        let remote = item.remote != nil
        let state = item.state
        var list: [GameAction] = []
        if companion.prompt(for: item) != nil { list.append(.prompt) }
        if item.isInstalled && !(state == .uninstalling) { list.append(.play) }
        if companion.isRunning(item), canStop(item) { list.append(.quit) }
        if remote {
            switch state {
            case .notInstalled, .cancelled, .other:
                if caps?.install == true { list.append(.install) }
            case .installRequested, .queued, .downloading:
                if state == .downloading || state == .queued, caps?.pause == true { list.append(.pause) }
                if caps?.cancel == true { list.append(.cancel) }
            case .paused:
                if caps?.pause == true { list.append(.resume) }
                if caps?.cancel == true { list.append(.cancel) }
            case .updateRequired:
                if caps?.update == true { list.append(.update) }
            case .installed, .uninstalling:
                break
            }
        }
        if item.isInstalled { list.append(.bitrate) }
        if remote, item.isInstalled, state != .uninstalling, caps?.install == true { list.append(.uninstall) }
        return list
    }

    /// nil means "follow the default".
    private var bitrateChoices: [Int?] { [nil] + BitratePreset.all.map { $0.kbps } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.background.ignoresSafeArea()
            if let item {
                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .top) {
                            hero(item)
                            content(item)
                                .padding(.horizontal, 20)
                                .padding(.top, 230)
                                .padding(.bottom, 40)
                                .frame(maxWidth: 640)
                        }
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .bottom) { Color.clear.frame(height: 1).id(Self.pageEnd) }
                    }
                    .scrollIndicators(.hidden)
                    .ignoresSafeArea(edges: .top)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                    .onChange(of: showsPageEnd) { _, end in
                        withAnimation { end ? proxy.scrollTo(Self.pageEnd, anchor: .bottom) : proxy.scrollTo(focus, anchor: .center) }
                    }
                }
            }
            BackButton(action: router.pop)
                .padding(.leading, 16)
                .padding(.top, 6)
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < $0.size.height }) { portrait = $0 }
        .onPad(route, perform: handle)
        .onAppear { if let key = item?.key { companion.loadDetails(key) } }
        .onChange(of: actions) { old, new in
            // Keep the focus on the same action when the list changes
            // (install -> cancel -> play...), else on the first one. A
            // question that just came up takes the focus: A answers it, and
            // never arms "Annuler l'installation" by surprise.
            if !old.contains(.prompt), let i = new.firstIndex(of: .prompt) {
                focus = i
            } else if old.indices.contains(focus), let i = new.firstIndex(of: old[focus]) {
                focus = i
            } else {
                focus = 0
            }
            confirm = nil
        }
    }

    // MARK: Hero

    private func hero(_ item: GameItem) -> some View {
        let _ = (store.artVersion, artwork.version)
        // Options, "Image des jeux" set to "Jaquette sans logo": in
        // portrait, the cover without its logo here too, when the game has
        // one. In landscape the hero stays (a cover would be cut to a band).
        let clean = portrait && LibraryHero.style(stored: heroStyle) == .cover
            ? artwork.logoFreeCover(for: item, companion: companion).flatMap { $0.source == .clean ? $0.image : nil }
            : nil
        return ZStack {
            // The logo (or name) sits over the art: without a hero, the
            // cover without its logo.
            if let image = clean ?? store.backdrop(for: item, artwork: artwork, companion: companion, logoFree: true) {
                FocusedFill(image: image)
                    .saturation(item.isInstalled || item.state.isActive ? 1 : 0.4)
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

    private func content(_ item: GameItem) -> some View {
        let running = companion.isRunning(item)
        let pcName = store.hosts.first { $0.uuid == hostID }?.name ?? "le PC"
        let genres = item.remote?.categories ?? details?.genres ?? []
        let list = actions
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if genres.isEmpty {
                    genreChip("Genre").comingSoon()
                } else {
                    ForEach(genres.prefix(3), id: \.self) { genreChip($0) }
                }
            }
            title(item)
            Text(metaLine(item))
                .font(.system(size: 13.5))
                .foregroundStyle(Color.white.opacity(0.78))

            VStack(spacing: 10) {
                if running {
                    HStack(spacing: 10) {
                        Circle().fill(Theme.online).frame(width: 10, height: 10).shadow(color: Theme.online, radius: 6)
                        Text("En cours")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Theme.online.opacity(0.22)))
                    .overlay(Capsule().strokeBorder(Theme.tealLight.opacity(0.45)))
                }
                if item.state.isActive {
                    downloadCard(item, pcName: pcName)
                } else if let notice = companion.notice(for: item) {
                    // A question about a game not downloading (yet).
                    NoticeBanner(notices: [notice]) { _ = companion.act(on: $0) }
                }
                ForEach(Array(list.enumerated()), id: \.element) { index, action in
                    if !action.isSetting { actionView(action, item: item, index: index) }
                }
                unsupportedActions(item)
                if item.remote != nil, !item.isInstalled, !item.state.isActive, caps?.install != true {
                    Text("Les jeux de ce fournisseur ne s'installent pas à distance.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textDim)
                }
            }
            .padding(.top, 10)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile("Emplacement", libraryLabel(item))
                tile("Taille", sizeLabel(item))
                tile("Dernière session", lastSessionLabel(item))
                tile("Temps de jeu", playtimeLabel(item))
            }
            .padding(.top, 4)

            if list.contains(where: \.isSetting) {
                Text("Réglages du jeu")
                    .font(.system(size: 20, weight: .bold))
                    .padding(.top, 14)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(list.enumerated()), id: \.element) { index, action in
                    if action.isSetting { actionView(action, item: item, index: index) }
                }
            }

            about(item)
                .padding(.top, 14)

            if let shots = details?.screenshots, !shots.isEmpty {
                screenshots(shots)
                    .padding(.top, 6)
            }

            infoList(item)
                .padding(.top, 6)
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func genreChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .glass(Capsule(), tint: 0.14, border: 0.22)
    }

    @ViewBuilder
    private func title(_ item: GameItem) -> some View {
        if let logo = artwork.image(.logo, for: item, companion: companion) {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 300, maxHeight: 110, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(item.name.uppercased())
                .font(.system(size: 42, weight: .heavy))
                .lineSpacing(-4)
                .minimumScaleFactor(0.5)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func metaLine(_ item: GameItem) -> String {
        var parts: [String] = []
        if let year = details?.year { parts.append(String(year)) }
        if item.app?.hdrSupported == true { parts.append("HDR") }
        if let rating = details?.metacritic?.score, rating > 0 { parts.append("Metacritic \(rating)") }
        parts.append(companion.lastPlayedLabel(item))
        return parts.joined(separator: " · ")
    }

    /// The library folder's name ("SteamLibrary"), or the provider.
    private func libraryLabel(_ item: GameItem) -> String? {
        guard let remote = item.remote else { return nil }
        if let library = remote.library, !library.isEmpty {
            return library.split(separator: "/").last.map(String.init) ?? library
        }
        if !remote.isInstalled { return nil }
        return remote.platform?.uppercased() ?? companion.providerName(remote.provider)
    }

    private func sizeLabel(_ item: GameItem) -> String? {
        guard let remote = item.remote else { return nil }
        if let size = remote.sizeOnDisk, size > 0 { return SunlightFormat.bytes(size) }
        let progress = companion.download(for: item)?.progress ?? remote.progress
        if let total = progress?.bytesTotal, total > 0 { return SunlightFormat.bytes(total) }
        return nil
    }

    /// "Hier · 1 h 30" with the length Sunlight measured.
    private func lastSessionLabel(_ item: GameItem) -> String {
        let label = companion.lastSessionLabel(item)
        guard !companion.isRunning(item), let seconds = item.remote?.activity?.lastSessionSeconds, seconds > 0,
              store.lastPlayed(item) > 0 else { return label }
        return "\(label) · \(SunlightFormat.duration(seconds))"
    }

    /// The provider's play time, else Sunlight's history; with the number
    /// of sessions Sunlight counted.
    private func playtimeLabel(_ item: GameItem) -> String? {
        guard let remote = item.remote else { return nil }
        var minutes = remote.playtimeMinutes ?? 0
        if minutes <= 0, let seconds = remote.activity?.totalSeconds { minutes = seconds / 60 }
        guard minutes > 0 else { return nil }
        return SunlightFormat.playtime(minutes: minutes)
    }

    /// Download actions the provider cannot do, greyed (Steam: pause and
    /// update are done by the Steam client itself).
    @ViewBuilder
    private func unsupportedActions(_ item: GameItem) -> some View {
        if item.remote != nil, companion.isConnected {
            let state = item.state
            if (state == .downloading || state == .queued) && caps?.pause != true {
                secondaryButton("Mettre en pause", focused: false) {}.comingSoon()
            }
            if state == .updateRequired && caps?.update != true {
                secondaryButton("Mettre à jour (automatique sur le PC)", focused: false) {}.comingSoon()
            }
            if state.isActive && state != .uninstalling && caps?.cancel != true {
                secondaryButton("Annuler l'installation", focused: false) {}.comingSoon()
            }
        }
    }

    private func tile(_ key: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(key).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.62))
            Text(value ?? "—").font(.system(size: 14.5, weight: .semibold)).lineLimit(1).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .comingSoon(value == nil && !companion.isConnected)
    }

    // MARK: Download

    private func downloadCard(_ item: GameItem, pcName: String) -> some View {
        let download = companion.download(for: item)
        let progress = download?.progress ?? item.remote?.progress
        let state = item.state
        let title: String = {
            switch state {
            case .installRequested: return "Installation demandée"
            case .queued: return "En file d'attente"
            case .downloading: return "Téléchargement"
            case .paused: return "En pause"
            case .uninstalling: return SunlightDownloads.removalWord(installed: item.key.flatMap { companion.installed($0) })
            default: return companion.badge(for: item).text
            }
        }()
        let attention = item.key.map { companion.attention.needsAttention($0) } ?? false
        let waits = attention || state == .installRequested || state == .uninstalling
        return VStack(alignment: .leading, spacing: 10) {
            if attention, let notice = companion.notice(for: item) {
                // install.attention: the PC waits for a click, in any state.
                NoticeRow(notice: notice, chevron: false)
            }
            HStack {
                Text(title).font(.system(size: 15, weight: .bold))
                Spacer()
                if let fraction = progress?.fraction, state == .downloading || state == .paused {
                    Text(SunlightFormat.percent(fraction)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                }
            }
            if let fraction = progress?.fraction, state == .downloading || state == .paused {
                ProgressBar(fraction: fraction, dimmed: state == .paused, height: 7)
            } else {
                TimelineView(.animation(minimumInterval: 0.05)) { context in
                    IndeterminateBar(phase: context.date.timeIntervalSinceReferenceDate)
                }
            }
            if let line = SunlightFormat.progressLine(progress), state == .downloading || state == .paused {
                Text(line).font(.system(size: 13)).foregroundStyle(Theme.textDim).monospacedDigit()
            }
            if let prompt = companion.prompt(for: item) {
                Button { companion.reopenPrompt(prompt.id) } label: {
                    Label(companion.promptText.waitingForAnswer, systemImage: "questionmark.bubble.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.85, blue: 0.5))
                }
                .buttonStyle(.plain)
            } else if !attention, let hint = SunlightDownloads.hint(download) {
                // The server's words: what to confirm, or why it waits
                // (Steam removes a game once no stream runs).
                Label(hint, systemImage: waits ? "exclamationmark.bubble.fill" : "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(waits ? Theme.attention : Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !attention, state == .uninstalling {
                Label("\(pcName) supprime les fichiers du jeu…", systemImage: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textDim)
            } else if state == .installRequested {
                Label("En attente de Steam sur \(pcName)…", systemImage: "hourglass")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textDim)
            }
            ForEach(companion.dependencies(for: item), id: \.id) { dependency in
                Label(SunlightDownloads.dependencyLine(dependency), systemImage: "shippingbox")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textDim)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.08, border: 0.2)
    }

    // MARK: About

    @ViewBuilder
    private func about(_ item: GameItem) -> some View {
        let text = details?.description ?? details?.shortDescription
        let labels = Array(((item.remote?.tags ?? []) + (details?.features ?? [])).uniqued().prefix(10))
        VStack(alignment: .leading, spacing: 8) {
            Text("À propos du jeu")
                .font(.system(size: 20, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if let text, !text.isEmpty {
                Text(text)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .lineLimit(expanded ? nil : 6)
                    .foregroundStyle(Color.white.opacity(0.82))
                    .onTapGesture { withAnimation { expanded.toggle() } }
            } else if item.remote != nil {
                Text(companion.isConnected ? "Pas encore de description pour ce jeu." : "Description indisponible hors connexion.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textDim)
            } else {
                Text("Pas de description pour ce jeu.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textDim)
            }
            FlowChips(labels: labels.isEmpty && item.remote == nil ? ["Genre", "Modes", "Tags"] : labels)
                .padding(.top, 4)
                .comingSoon(item.remote == nil)
        }
    }

    private func screenshots(_ shots: [SunlightMedia]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(shots.prefix(12).enumerated()), id: \.offset) { _, shot in
                    RemoteImage(value: shot.thumbnail ?? shot.full)
                        .frame(width: 240, height: 135)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("Captures d'écran")
    }

    private func infoList(_ item: GameItem) -> some View {
        let modes = (details?.features ?? item.remote?.tags ?? [])
            .filter { ["solo", "single", "multi", "coop", "co-op", "coopération", "joueur", "player", "pvp", "online"]
                .contains(where: $0.lowercased().contains) }
        var rows: [(String, String?)] = []
        if let app = item.app { rows.append(("HDR", app.hdrSupported ? "Pris en charge" : "Non")) }
        rows += [
            ("Développeur", details?.developers?.joined(separator: ", ").nonEmpty),
            ("Éditeur", details?.publishers?.joined(separator: ", ").nonEmpty),
            ("Sortie", details?.releaseDate?.nonEmpty ?? details?.year.map(String.init)),
            ("Modes de jeu", modes.prefix(4).joined(separator: ", ").nonEmpty),
            ("Contrôles", controllerLabel(details?.controllerSupport)),
        ]
        if let remote = item.remote { rows.append(("Fournisseur", companion.providerName(remote.provider))) }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 14) {
                    Text(row.0).foregroundStyle(Color.white.opacity(0.65))
                    Spacer(minLength: 8)
                    Text(row.1 ?? "—").fontWeight(.medium).multilineTextAlignment(.trailing)
                }
                .font(.system(size: 13.5))
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    if index < rows.count - 1 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                }
                .comingSoon(row.1 == nil && item.remote == nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.08, border: 0.18)
    }

    private func controllerLabel(_ value: String?) -> String? {
        switch value {
        case "full": return "Manette entièrement prise en charge"
        case "partial": return "Manette partiellement prise en charge"
        case .some(let v) where !v.isEmpty: return v
        default: return nil
        }
    }

    // MARK: Actions

    @ViewBuilder
    private func actionView(_ action: GameAction, item: GameItem, index: Int) -> some View {
        let focused = focus == index
        let working = item.key.map { companion.busy.contains($0) } ?? false
        Group {
            switch action {
            case .play:
                primaryButton(symbol: "play.fill", title: companion.isRunning(item) ? "Reprendre" : "Jouer",
                              spinning: busy, focused: focused) { activate(.play, item: item) }
            case .prompt:
                let prompt = companion.prompt(for: item)
                primaryButton(symbol: "externaldrive.fill.badge.questionmark",
                              title: prompt.map { companion.promptButtonTitle($0) } ?? companion.promptText.chooseLocation,
                              spinning: false, focused: focused) { activate(.prompt, item: item) }
            case .install:
                primaryButton(symbol: "arrow.down.circle.fill", title: "Installer sur le PC",
                              spinning: working, focused: focused) { activate(.install, item: item) }
            case .update:
                primaryButton(symbol: "arrow.triangle.2.circlepath", title: "Mettre à jour",
                              spinning: working, focused: focused) { activate(.update, item: item) }
            case .quit:
                secondaryButton(confirm == .quit ? "Appuie encore pour arrêter" : "Arrêter le jeu",
                                danger: confirm == .quit, focused: focused) { activate(.quit, item: item) }
            case .cancel:
                secondaryButton(confirm == .cancel ? "Appuie encore pour annuler" : "Annuler l'installation",
                                danger: confirm == .cancel, focused: focused, spinning: working) { activate(.cancel, item: item) }
            case .pause:
                secondaryButton("Mettre en pause", focused: focused, spinning: working) { activate(.pause, item: item) }
            case .resume:
                secondaryButton("Reprendre le téléchargement", focused: focused, spinning: working) { activate(.resume, item: item) }
            case .uninstall:
                MenuRow(symbol: "trash", title: confirm == .uninstall ? "Appuie encore pour désinstaller" : "Désinstaller du PC",
                        subtitle: sizeLabel(item).map { "Libère \($0) sur \(libraryLabel(item) ?? "le PC")" },
                        focused: focused, destructive: true) {
                    if working { ProgressView().tint(Theme.offline) }
                }
                .onTapGesture { focus = index; activate(.uninstall, item: item) }
            case .bitrate:
                let kbps = prefs.gameBitrate(hostID: hostID, appID: appID)
                MenuRow(symbol: "speedometer", title: "Débit pour ce jeu",
                        subtitle: kbps == nil ? "Par défaut : \(BitrateFormat.label(prefs.bitrateKbps))" : nil,
                        focused: focused) {
                    ValueStepper(value: kbps.map { BitrateFormat.mbps($0) } ?? "Défaut", focused: focused)
                }
                .onTapGesture { focus = index; activate(.bitrate, item: item) }
            }
        }
        .id(index)
    }

    private func primaryButton(symbol: String, title: String, spinning: Bool, focused: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if spinning { ProgressView().tint(Theme.onAccent) } else { Image(systemName: symbol).font(.system(size: 15, weight: .bold)) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Capsule().fill(Color.white.opacity(0.95)))
            .shadow(color: .black.opacity(0.35), radius: 15, y: 12)
        }
        .buttonStyle(.plain)
        .focusRing(focused, corner: 28, scale: 1.03)
    }

    private func secondaryButton(_ title: String, danger: Bool = false, focused: Bool, spinning: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if spinning { ProgressView().tint(Theme.text) }
                Text(title)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(danger ? Color(red: 0.996, green: 0.792, blue: 0.792) : Theme.text)
            .frame(maxWidth: .infinity, minHeight: 50)
            .glass(Capsule(), tint: danger ? 0.06 : 0.12, border: 0.24)
            .background(Capsule().fill(danger ? Theme.offline.opacity(0.18) : .clear))
        }
        .buttonStyle(.plain)
        .focusRing(focused, corner: 25, scale: 1.03)
    }

    /// Stopping works through Sunshine (its app streams the game) or
    /// through Sunlight (it started the game).
    private func canStop(_ item: GameItem) -> Bool {
        if streamedApp(item) != nil { return true }
        return item.key != nil && caps?.stop == true
    }

    /// The Sunshine app that streams `item` now, if any.
    private func streamedApp(_ item: GameItem) -> TemporaryApp? {
        if let app = item.app, store.isRunning(app) { return app }
        if let launcher = companion.launcherApp, store.isRunning(launcher), let key = item.key,
           companion.session(for: key) != nil { return launcher }
        return nil
    }

    private func activate(_ action: GameAction, item: GameItem) {
        let confirmFirst: Set<GameAction> = [.quit, .cancel, .uninstall]
        if confirmFirst.contains(action), confirm != action {
            confirm = action
            return
        }
        confirm = nil
        switch action {
        case .play:
            launcher?.launch(item)
        case .quit:
            busy = true
            if let app = streamedApp(item) {
                store.quit(app) { _ in busy = false }
            } else {
                companion.stop(item) { _ in busy = false }
            }
        case .prompt: if let prompt = companion.prompt(for: item) { companion.reopenPrompt(prompt.id) }
        case .install: companion.install(item)
        case .cancel: companion.cancel(item)
        case .pause: companion.pause(item)
        case .resume: companion.resume(item)
        case .update: companion.update(item)
        case .uninstall: companion.uninstall(item)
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

    private static let pageEnd = "pageEnd"
    /// Down past the last action: the page scrolls to its end (details,
    /// screenshots), which a controller could not reach otherwise.
    @SwiftUI.State private var showsPageEnd = false

    private func handle(_ button: PadButton) {
        guard let item else { if button == .b { router.pop() }; return }
        let list = actions
        if button != .a { confirm = nil }
        guard !list.isEmpty else { if button == .b { router.pop() }; return }
        let focus = min(self.focus, list.count - 1)
        switch button {
        case .up:
            if showsPageEnd { showsPageEnd = false } else { self.focus = step(focus, by: -1, count: list.count) }
        case .down:
            if focus == list.count - 1 { showsPageEnd = true } else { self.focus = step(focus, by: 1, count: list.count) }
        case .left where list[focus] == .bitrate: cycleBitrate(by: -1)
        case .right where list[focus] == .bitrate: cycleBitrate(by: 1)
        case .a: activate(list[focus], item: item)
        case .x: if item.isInstalled { launcher?.launch(item) }
        case .b: router.pop()
        default: break
        }
    }
}

/// Chips that wrap onto several lines.
struct FlowChips: View {
    let labels: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(labels, id: \.self) { tag in
                Text(tag)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
            }
        }
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// An image from Sunlight (a URL, or a path on the server).
struct RemoteImage: View {
    let value: String?
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore

    var body: some View {
        let _ = artwork.version
        if let source = companion.artworkSource(value), let image = artwork.image(at: source.url, fetch: source.fetch) {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
        } else {
            Color.white.opacity(0.06)
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension Array where Element: Hashable {
    /// The elements in order, without repeats.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
