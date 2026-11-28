//
//  LibraryView.swift
//  Moonshine
//
//  The home screen: the PC and its modes at the top, the Library and
//  Options tabs, search, and the floating tab bar. Downloads and "À
//  installer" are shown greyed: installing games needs a companion on the
//  PC that does not exist yet.
//

import SwiftUI

enum HomeTab: CaseIterable {
    case library, downloads, options

    /// Tabs that work today; Downloads is shown greyed.
    static let available: [HomeTab] = [.library, .options]
}

private enum HomeFocus: Hashable {
    case host, bigPicture, desktop
    case featured
    case installedHeader
    case game(Int)
    case empty
    case option(Int)
    case refresh
    case result(Int)

    var isTopBar: Bool { self == .host || self == .bigPicture || self == .desktop }
}

/// One row of the Options tab.
private struct OptionRow {
    let title: String
    let value: String
    var action: (() -> Void)?
    var soon = false
}

struct LibraryView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var tab: HomeTab = .library
    @SwiftUI.State private var focus: HomeFocus = .featured
    @SwiftUI.State private var searchOpen = false
    /// The game shown in the hero: the last cover picked, else the featured one.
    @SwiftUI.State private var heroID: String?
    @SwiftUI.State private var query = ""
    @FocusState private var searchFieldFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Landscape on a phone: little height, so the floating UI shrinks.
    private var compactHeight: Bool { verticalSizeClass == .compact }

    /// Games of the selected PC, without the Desktop and Big Picture entries
    /// that the top bar launches.
    private var shelf: [TemporaryApp] { store.games.filter { !store.isModeApp($0) } }

    private var featured: TemporaryApp? { shelf.first { store.isRunning($0) } ?? shelf.first }

    private var heroGame: TemporaryApp? { shelf.first { $0.id == heroID } ?? featured }

    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    private var ambientGame: TemporaryApp? {
        tab == .library ? heroGame : nil
    }

    var body: some View {
        ZStack {
            Backdrop(image: store.backdrop(for: ambientGame, artwork: artwork))
            switch tab {
            case .library: libraryTab
            case .options: optionsTab
            case .downloads: EmptyView()
            }
            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                Spacer(minLength: 0)
            }
            if searchOpen { searchResults.transition(.opacity) }
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                bottomBar
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: searchOpen)
        .onPad(.library, perform: handle)
        .onAppear {
            focus = defaultFocus(for: tab)
            #if DEBUG
            // Review aids: -MoonshineTab options, -MoonshineSearch, -MoonshineLaunch, -MoonshineSwitch.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-MoonshineTab"), i + 1 < args.count, args[i + 1] == "options" { select(.options) }
            if args.contains("-MoonshineSearch") { openSearch() }
            if args.contains("-MoonshineLaunch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { store.launching = heroGame }
            }
            if let i = args.firstIndex(of: "-MoonshinePick"), i + 1 < args.count, let n = Int(args[i + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if shelf.indices.contains(n) { pick(shelf[n], at: n) }
                }
            }
            if args.contains("-MoonshineSwitch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard let app = shelf.first else { return }
                    store.switchRequest = SwitchRequest(app: app, running: shelf.dropFirst().first, bitrateKbps: nil)
                }
            }
            #endif
        }
        .onChange(of: shelf.count) { _, count in
            if case .game(let i) = focus, i >= count { focus = count > 0 ? .game(count - 1) : defaultFocus(for: tab) }
            if focus == .empty, count > 0 { focus = .featured }
            if focus == .featured, count == 0 { focus = .empty }
        }
        .onChange(of: store.selectedHostID) { _, _ in heroID = nil; focus = defaultFocus(for: tab) }
        // With a controller, the hero follows the focused cover.
        .onChange(of: focus) { _, new in
            if case .game(let i) = new, shelf.indices.contains(i) { heroID = shelf[i].id }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            Button { router.push(.hosts) } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(hostColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: hostColor, radius: 5)
                        .padding(3)
                        .background(Circle().fill(hostColor.opacity(0.22)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.selectedHost?.name ?? "Aucun PC")
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(hostSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.7))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .opacity(0.7)
                }
                .foregroundStyle(Theme.text)
                .padding(.leading, 9)
                .padding(.trailing, 14)
                .frame(height: 46)
                .glass(Capsule(), tint: focus == .host ? 0.24 : 0.10, border: 0.22)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            }
            .buttonStyle(.plain)
            .focusRing(focus == .host, corner: 23, scale: 1.04)
            .accessibilityLabel("Machine distante : \(store.selectedHost?.name ?? "aucune"), \(hostSubtitle)")

            Spacer(minLength: 12)

            HStack(spacing: 2) {
                modeButton(app: store.bigPictureApp, symbol: "gamecontroller", label: "Lancer le mode Big Picture", focused: focus == .bigPicture)
                modeButton(app: store.desktopApp, symbol: "desktopcomputer", label: "Lancer le mode Desktop", focused: focus == .desktop)
            }
            .padding(3)
            .glass(Capsule(), tint: 0.10, border: 0.22)
            .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        }
    }

    private var hostColor: Color {
        guard let host = store.selectedHost else { return Theme.textDim }
        switch host.state {
        case .online: return Theme.online
        case .offline: return Theme.offline
        default: return Theme.textDim
        }
    }

    private var hostSubtitle: String {
        guard let host = store.selectedHost else { return "Ajouter un PC" }
        switch host.state {
        case .online: return host.activeAddress ?? "En ligne"
        case .offline: return "Hors ligne"
        default: return "Connexion…"
        }
    }

    /// Big Picture and Desktop launch the Sunshine apps of the same name;
    /// greyed when the PC has no such app.
    private func modeButton(app: TemporaryApp?, symbol: String, label: String, focused: Bool) -> some View {
        Button { if let app { launcher?.launch(app) } } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(focused ? Theme.onAccent : Theme.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(focused ? Theme.accent : .clear))
                .animation(Theme.focusSpring, value: focused)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .comingSoon(app == nil)
    }

    // MARK: Library tab

    private var libraryTab: some View {
        GeometryReader { geo in
            let heroHeight = compactHeight ? geo.size.height + geo.safeAreaInsets.top
                                           : min(max(geo.size.height * 0.62, 420), 640)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if shelf.isEmpty {
                            emptyState
                                .frame(maxWidth: .infinity)
                                .padding(.top, geo.safeAreaInsets.top + 160)
                        } else {
                            if let game = heroGame {
                                LibraryHero(app: game, running: store.isRunning(game),
                                            lastLabel: store.lastPlayedLabel(game), pcName: pcName,
                                            playFocused: focus == .featured, height: heroHeight,
                                            // Portrait: a squarer crop of the wide (about 3:1) art,
                                            // so it is not zoomed into a blur; the details sit below.
                                            artHeight: compactHeight ? heroHeight
                                                                     : min(heroHeight, geo.size.width * 0.95 + geo.safeAreaInsets.top),
                                            // Full screen in landscape: keep Play above the tab bar.
                                            insets: EdgeInsets(top: 0, leading: geo.safeAreaInsets.leading,
                                                               bottom: compactHeight ? 84 : 12,
                                                               trailing: geo.safeAreaInsets.trailing),
                                            open: { open(game) }, play: { launcher?.launch(game) })
                                    .id("hero")
                            }
                            Group {
                            SectionHeader(title: "Installés", detail: "\(shelf.count) jeux",
                                          focused: focus == .installedHeader) {
                                router.push(.games(filter: .installed))
                            }
                            .padding(.top, 10)
                            .id("installedHeader")
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(Array(shelf.enumerated()), id: \.element.id) { index, app in
                                        ShelfCover(app: app, running: store.isRunning(app),
                                                   label: store.lastPlayedLabel(app),
                                                   focused: focus == .game(index),
                                                   selected: app.id == heroGame?.id)
                                            .id(index)
                                            .onTapGesture { pick(app, at: index) }
                                    }
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                            }
                            .scrollIndicators(.hidden)

                            SectionHeader(title: "À installer", detail: "Bientôt")
                                .padding(.top, 22)
                                .comingSoon()
                            InstallPlaceholder(pcName: pcName)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .comingSoon()
                            }
                            .padding(.leading, geo.safeAreaInsets.leading)
                            .padding(.trailing, geo.safeAreaInsets.trailing)
                        }
                    }
                    .padding(.bottom, 130)
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: [.top, .horizontal])
                .onChange(of: focus) { _, new in
                    withAnimation(.easeOut(duration: 0.25)) {
                        switch new {
                        case .game(let i): proxy.scrollTo(i, anchor: .center)
                        case .featured: proxy.scrollTo("hero", anchor: .top)
                        case .installedHeader: proxy.scrollTo("installedHeader", anchor: .center)
                        default: break
                        }
                    }
                }
            }
        }
    }

    /// A tap on a cover shows it in the hero; a tap on the cover already
    /// shown opens its page, like a double click on the Mac.
    private func pick(_ app: TemporaryApp, at index: Int) {
        focus = .game(index)
        if heroGame?.id == app.id {
            open(app)
        } else {
            withAnimation(.easeOut(duration: 0.25)) { heroID = app.id }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let (symbol, title, detail, action) = emptyContent
        VStack(spacing: 16) {
            if store.isLoadingGames {
                ProgressView().tint(Theme.text).scaleEffect(1.4)
            } else {
                Image(systemName: symbol).font(.system(size: 50)).foregroundStyle(Theme.tealLight)
            }
            Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            if let action, !store.isLoadingGames {
                Button(action: runEmptyAction) {
                    Text(action)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 26)
                        .frame(height: 50)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .focusRing(focus == .empty, corner: 25, scale: 1.05)
                .padding(.top, 6)
            }
        }
    }

    private var emptyContent: (String, String, String, String?) {
        guard let host = store.selectedHost else {
            return ("wifi", "Recherche de PC…",
                    "Lance Sunshine sur ton PC, sur le même réseau. S'il n'apparaît pas, ajoute-le avec son adresse IP.",
                    "Ajouter un PC")
        }
        if store.isLoadingGames { return ("", "Chargement des jeux…", host.name, nil) }
        switch host.state {
        case .offline:
            return ("moon.zzz.fill", "\(host.name) est hors ligne",
                    "Allume le PC, ou réveille-le à distance s'il a le Wake-on-LAN.", "Réveiller le PC")
        case .unknown:
            return ("antenna.radiowaves.left.and.right", "Connexion à \(host.name)…", "", nil)
        default:
            if host.pairState != .paired {
                return ("link", "Appaire \(host.name)",
                        "Un code PIN va s'afficher : saisis-le dans l'interface web de Sunshine.", "Appairer")
            }
            return ("square.grid.2x2", "Aucun jeu", "Ajoute des applications dans Sunshine.", "Actualiser")
        }
    }

    private func runEmptyAction() {
        guard let host = store.selectedHost else { router.push(.addHost); return }
        switch host.state {
        case .offline: store.wake(host)
        default:
            if host.pairState != .paired { store.startPairing(host) } else { store.refresh(host, userInitiated: true) }
        }
    }

    // MARK: Options tab

    private var optionRows: [OptionRow] {
        let host = store.selectedHost
        let key = artwork.apiKey
        return [
            OptionRow(title: "Machine par défaut",
                      value: host.map { [$0.name, $0.activeAddress].compactMap { $0 }.joined(separator: " · ") } ?? "Aucune",
                      action: { router.push(.hosts) }),
            OptionRow(title: "Débit par défaut", value: BitrateFormat.label(prefs.bitrateKbps),
                      action: { router.push(.bitrate(hostID: nil, appID: nil)) }),
            OptionRow(title: "Qualité du stream", value: "\(prefs.resolutionLabel) · \(prefs.framerate) i/s",
                      action: { router.push(.settings) }),
            OptionRow(title: "Clé API SteamGridDB", value: key.isEmpty ? "Non configurée" : "•••• \(key.suffix(4))",
                      action: { router.push(.artwork) }),
            OptionRow(title: "Artworks", value: artwork.isEnabled ? "Grilles, héros, logos" : "Désactivés"),
            OptionRow(title: "Actualisation", value: "Toutes les 5 min", soon: true),
            OptionRow(title: "Wake-on-LAN", value: "Activé", soon: true),
        ]
    }

    private var focusableOptions: [Int] { optionRows.indices.filter { optionRows[$0].action != nil } }

    private var optionsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LargeTitle("Options")
                let rows = optionRows
                GlassList {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GlassListRow(title: row.title, value: row.value, chevron: row.action != nil,
                                     focused: focus == .option(index), last: index == rows.count - 1)
                            .onTapGesture { focus = .option(index); row.action?() }
                            .comingSoon(row.soon)
                    }
                }
                .padding(.top, 18)

                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Button(action: refreshGames) {
                        Text("Actualiser la liste des jeux · \(syncLabel)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .glass(Capsule(), tint: focus == .refresh ? 0.24 : 0.12, border: 0.22)
                    }
                    .buttonStyle(.plain)
                    .focusRing(focus == .refresh, corner: 25, scale: 1.03)
                }
                .padding(.top, 16)
                .comingSoon(store.selectedHost == nil)

                Text("Moonshine · basé sur Moonlight (GPLv3), compatible Sunshine.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textDim)
                    .padding(.top, 16)
            }
            .padding(.horizontal, 20)
            .padding(.top, 70)
            .padding(.bottom, 130)
        }
        .scrollIndicators(.hidden)
    }

    private var syncLabel: String {
        guard let date = store.lastSync else { return "jamais" }
        if Date().timeIntervalSince(date) < 60 { return "à l'instant" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        return f.localizedString(for: date, relativeTo: Date())
    }

    private func refreshGames() {
        guard let host = store.selectedHost else { return }
        store.refresh(host, userInitiated: true)
        store.show("Actualisation de la liste des jeux de \(host.name)")
    }

    // MARK: Search

    private var results: [TemporaryApp] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.games
            .filter { q.isEmpty || ($0.name ?? "").lowercased().contains(q) }
            .prefix(30)
            .map { $0 }
    }

    private var searchResults: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).ignoresSafeArea()
            Theme.background.opacity(0.55).ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        LargeTitle("Recherche").padding(.horizontal, 4).padding(.bottom, 12)
                        let list = results
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, app in
                            Button { open(app) } label: { resultRow(app, focused: focus == .result(index)) }
                                .buttonStyle(.plain)
                                .id(index)
                        }
                        if list.isEmpty {
                            Text("Aucun jeu ne correspond sur \(pcName).")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textDim)
                                .padding(.horizontal, 8)
                                .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 70)
                    .padding(.bottom, 130)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focus) { _, new in
                    if case .result(let i) = new { withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
            }
        }
    }

    private func resultRow(_ app: TemporaryApp, focused: Bool) -> some View {
        let running = store.isRunning(app)
        return HStack(spacing: 12) {
            CoverArt(app: app)
                .frame(width: 36, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(store.lastPlayedLabel(app)).font(.system(size: 12.5)).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 8)
            Text(running ? "En cours" : "Installé")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.tealLight)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.online.opacity(0.2)))
        }
        .foregroundStyle(Theme.text)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(focused ? Color.white.opacity(0.14) : .clear))
        .contentShape(Rectangle())
    }

    private func openSearch() {
        searchOpen = true
        query = ""
        focus = .result(0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searchFieldFocused = true }
    }

    private func closeSearch() {
        searchFieldFocused = false
        searchOpen = false
        focus = defaultFocus(for: tab)
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if searchOpen {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .semibold))
                        .opacity(0.75)
                    TextField("", text: $query, prompt: Text("Rechercher un jeu…").foregroundStyle(Theme.textDim))
                        .font(.system(size: 16))
                        .focused($searchFieldFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { if let first = results.first { open(first) } }
                        .accessibilityLabel("Rechercher un jeu")
                }
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 18)
                .frame(height: 62)
                .glass(Capsule(), tint: 0.12, border: 0.24)
                circleButton(symbol: "xmark", label: "Fermer la recherche", action: closeSearch)
            } else {
                HStack(spacing: 0) {
                    tabButton(.library, title: "Bibliothèque", symbol: "square.grid.2x2")
                    tabButton(.downloads, title: "Téléchargements", symbol: "arrow.down.to.line")
                        .comingSoon()
                    tabButton(.options, title: "Options", symbol: "slider.horizontal.3")
                }
                .padding(4)
                .frame(height: 62)
                .glass(Capsule(), tint: 0.12, border: 0.24)
                circleButton(symbol: "magnifyingglass", label: "Rechercher un jeu", action: openSearch)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 17, y: 14)
    }

    private func tabButton(_ id: HomeTab, title: String, symbol: String) -> some View {
        let selected = tab == id
        return Button { select(id) } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? Theme.text : Color.white.opacity(0.72))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(selected ? Color.white.opacity(0.22) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func circleButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 62, height: 62)
                .glass(Circle(), tint: 0.12, border: 0.24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func select(_ id: HomeTab) {
        guard HomeTab.available.contains(id) else { return }
        if searchOpen { closeSearch() }
        tab = id
        focus = defaultFocus(for: id)
    }

    // MARK: Controller

    private func defaultFocus(for tab: HomeTab) -> HomeFocus {
        switch tab {
        case .library: return shelf.isEmpty ? .empty : .featured
        case .options: return focusableOptions.first.map { .option($0) } ?? .refresh
        case .downloads: return .host
        }
    }

    private func open(_ app: TemporaryApp) {
        guard let host = app.host, let id = app.id else { return }
        if searchOpen { closeSearch() }
        router.push(.game(hostID: host.uuid, appID: id))
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .l1, .r1:
            let tabs = HomeTab.available
            let i = tabs.firstIndex(of: tab) ?? 0
            select(tabs[min(max(i + (button == .l1 ? -1 : 1), 0), tabs.count - 1)])
            return
        case .menu: select(.options); return
        case .y: searchOpen ? closeSearch() : openSearch(); return
        case .options: router.push(.bitrate(hostID: nil, appID: nil)); return
        default: break
        }
        if searchOpen { handleSearch(button); return }
        if focus.isTopBar { handleTopBar(button); return }
        switch tab {
        case .library: handleLibrary(button)
        case .options: handleOptions(button)
        case .downloads: break
        }
    }

    private func handleTopBar(_ button: PadButton) {
        let order: [HomeFocus] = [.host] + (store.bigPictureApp != nil ? [.bigPicture] : []) + (store.desktopApp != nil ? [.desktop] : [])
        let i = order.firstIndex(of: focus) ?? 0
        switch button {
        case .left: focus = order[max(i - 1, 0)]
        case .right: focus = order[min(i + 1, order.count - 1)]
        case .down: focus = defaultFocus(for: tab)
        case .a:
            switch focus {
            case .bigPicture: if let app = store.bigPictureApp { launcher?.launch(app) }
            case .desktop: if let app = store.desktopApp { launcher?.launch(app) }
            default: router.push(.hosts)
            }
        default: break
        }
    }

    private func handleLibrary(_ button: PadButton) {
        switch focus {
        case .empty:
            if button == .up { focus = .host }
            if button == .a { runEmptyAction() }
        case .featured:
            switch button {
            case .up: focus = .host
            case .down: if !shelf.isEmpty { focus = .installedHeader }
            case .a, .x: if let game = heroGame { launcher?.launch(game) }
            default: break
            }
        case .installedHeader:
            switch button {
            case .up: focus = .featured
            case .down: if !shelf.isEmpty { focus = .game(0) }
            case .a: router.push(.games(filter: .installed))
            default: break
            }
        case .game(let i):
            switch button {
            case .left: focus = .game(max(i - 1, 0))
            case .right: focus = .game(min(i + 1, shelf.count - 1))
            case .up: focus = .installedHeader
            case .a: if shelf.indices.contains(i) { open(shelf[i]) }
            case .x: if shelf.indices.contains(i) { launcher?.launch(shelf[i]) }
            default: break
            }
        default:
            focus = defaultFocus(for: .library)
        }
    }

    private func handleOptions(_ button: PadButton) {
        let order: [HomeFocus] = focusableOptions.map { .option($0) } + (store.selectedHost != nil ? [.refresh] : [])
        guard let i = order.firstIndex(of: focus) else { focus = defaultFocus(for: .options); return }
        switch button {
        case .up: focus = i == 0 ? .host : order[i - 1]
        case .down: focus = order[min(i + 1, order.count - 1)]
        case .a:
            if case .option(let row) = focus { optionRows[row].action?() } else { refreshGames() }
        default: break
        }
    }

    private func handleSearch(_ button: PadButton) {
        let count = results.count
        guard case .result(let i) = focus else { focus = .result(0); return }
        switch button {
        case .up: focus = .result(max(i - 1, 0))
        case .down: focus = .result(min(i + 1, max(count - 1, 0)))
        case .a: if results.indices.contains(i) { open(results[i]) }
        case .b: closeSearch()
        default: break
        }
    }
}

// MARK: - Pieces

/// The 34 pt bold title at the top of a tab.
struct LargeTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 34, weight: .bold))
            .tracking(-0.5)
            .foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A section title; with an action, the whole header opens the full list.
struct SectionHeader: View {
    let title: String
    let detail: String
    var focused = false
    var action: (() -> Void)? = nil

    var body: some View {
        if let action {
            Button(action: action) { content(chevron: true) }
                .buttonStyle(.plain)
                .accessibilityHint("Affiche tous les jeux")
        } else {
            content(chevron: false)
        }
    }

    private func content(chevron: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.62))
            }
            Spacer()
            Text(detail).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.62))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(focused ? Color.white.opacity(0.14) : .clear))
        .focusRing(focused, corner: 14, scale: 1.02)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}

/// The selected game over its full-bleed artwork, like the Mac launcher:
/// SteamGridDB hero (else the cover, blurred), logo, last session, Play.
struct LibraryHero: View {
    let app: TemporaryApp
    let running: Bool
    let lastLabel: String
    let pcName: String
    let playFocused: Bool
    let height: CGFloat
    /// Height of the art, from the top; the rest is the screen's backdrop.
    var artHeight: CGFloat? = nil
    /// Room kept clear around the details: side safe areas, tab bar.
    var insets = EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0)
    let open: () -> Void
    let play: () -> Void

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore

    private var neverPlayed: Bool { store.lastPlayed(app) <= 0 }

    var body: some View {
        let _ = (store.artVersion, artwork.version)
        let hero = artwork.image(.hero, for: app.name ?? "")
        ZStack(alignment: .bottomLeading) {
            VStack(spacing: 0) {
                art(hero: hero)
                    .frame(height: artHeight ?? height)
                    .id(app.id)
                    .transition(.opacity)
                    // The art fades out into the screen's blurred backdrop.
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: open)
                Spacer(minLength: 0)
            }
            // Dark under the status bar and the top bar.
            LinearGradient(colors: [Theme.background.opacity(0.75), Theme.background.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 150)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            // Dark under the details, on the left; faded at every edge so it
            // leaves no line where the hero ends.
            LinearGradient(stops: [.init(color: Theme.background.opacity(0.6), location: 0),
                                   .init(color: Theme.background.opacity(0), location: 0.65)],
                           startPoint: .leading, endPoint: .trailing)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.3),
                                             .init(color: .black, location: 0.7),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)

            details
                .id("details-\(app.id ?? "")")
                .transition(.opacity)
                .padding(.horizontal, 20)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.leading, insets.leading)
                .padding(.bottom, insets.bottom)

            if hero != nil {
                Text("Artwork · SteamGridDB")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .padding(.trailing, 14 + insets.trailing)
                    .padding(.bottom, 14 + max(insets.bottom - 12, 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: app.id)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func art(hero: UIImage?) -> some View {
        if let hero {
            Color.clear.overlay { Image(uiImage: hero).resizable().scaledToFill() }.clipped()
        } else if let cover = store.backdrop(for: app, artwork: artwork) {
            Color.clear
                .overlay {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .blur(radius: 40, opaque: true)
                        .saturation(1.3)
                        .overlay(Color.black.opacity(0.25))
                }
                .clipped()
        } else {
            GeneratedCover(title: "")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            logo
            if running || !neverPlayed {
                HStack(spacing: 7) {
                    if running {
                        Circle().fill(Theme.online).frame(width: 8, height: 8).shadow(color: Theme.online, radius: 5)
                    }
                    Text(running ? "En cours sur \(pcName)" : "Dernière session · \(lastLabel)")
                }
                .font(.system(size: 13))
                .foregroundStyle(running ? Theme.tealLight : Color.white.opacity(0.82))
                .padding(.top, 12)
            }
            HStack(spacing: 10) {
                Button(action: play) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .bold))
                        Text(running ? "Reprendre" : "Jouer")
                    }
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 26)
                    .frame(height: 48)
                    .background(Capsule().fill(Theme.accent))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
                }
                .buttonStyle(.plain)
                .focusRing(playFocused, corner: 24, scale: 1.05)
                Button(action: open) {
                    Image(systemName: "info")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 48, height: 48)
                        .glass(Circle(), tint: 0.14, border: 0.26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Détails du jeu")
            }
            .padding(.top, 16)
        }
        .foregroundStyle(Theme.text)
    }

    @ViewBuilder
    private var logo: some View {
        if let logo = artwork.image(.logo, for: app.name ?? "") {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 260, maxHeight: 96, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityLabel(app.name ?? "")
                .accessibilityAddTraits(.isHeader)
        } else {
            Text((app.name ?? "").uppercased())
                .font(.system(size: 36, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A 2:3 cover in the "Installés" row, with the last session under it.
struct ShelfCover: View {
    let app: TemporaryApp
    let running: Bool
    let label: String
    let focused: Bool
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CoverArt(app: app)
                .frame(width: 120, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
                .overlay(alignment: .topTrailing) {
                    if running {
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(7)
                            .background(Circle().fill(Theme.online))
                            .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(Color.white.opacity(selected && !focused ? 0.9 : 0), lineWidth: 2)
                        .padding(-4)
                )
                .focusRing(focused, corner: 16, scale: 1.06)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(running ? Theme.tealLight : Color.white.opacity(0.68))
                .lineLimit(1)
        }
        .frame(width: 120)
        .zIndex(focused ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(app.name ?? ""), \(label)")
        .accessibilityAddTraits(.isButton)
    }
}

/// The greyed "À installer" card: installing a game needs a companion on
/// the PC, which does not exist yet.
struct InstallPlaceholder: View {
    let pcName: String
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.3), Color(red: 0.05, green: 0.06, blue: 0.1)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            VStack(alignment: .leading, spacing: 3) {
                Text("INSTALLER UN JEU").font(.system(size: 17, weight: .heavy))
                Text("Bientôt : installe tes jeux sur \(pcName) depuis l'app")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(2)
            }
            .padding(.leading, 12)
            .padding(.bottom, 11)
            .padding(.trailing, 64)
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 17, weight: .bold))
                .frame(width: 44, height: 44)
                .glass(Circle(), tint: 0.16, border: 0.3)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .foregroundStyle(Theme.text)
        .frame(width: 230, height: 130)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14)))
    }
}

extension HostStore {
    /// "Hier", "Il y a 3 jours", "Jamais lancé", or "En cours".
    func lastPlayedLabel(_ app: TemporaryApp) -> String {
        if isRunning(app) { return "En cours" }
        let t = lastPlayed(app)
        guard t > 0 else { return "Jamais lancé" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateTimeStyle = .named
        let text = f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Sunshine's "Steam Big Picture" app, launched from the top bar.
    var bigPictureApp: TemporaryApp? {
        games.first { ($0.name ?? "").lowercased().contains("big picture") }
    }

    /// Sunshine's "Desktop" app, launched from the top bar.
    var desktopApp: TemporaryApp? {
        games.first { ["desktop", "bureau"].contains(($0.name ?? "").lowercased()) }
    }

    func isModeApp(_ app: TemporaryApp) -> Bool {
        app === bigPictureApp || app === desktopApp
    }
}
