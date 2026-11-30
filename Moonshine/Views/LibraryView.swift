//
//  LibraryView.swift
//  Moonshine
//
//  The home screen: the Home, Library, Downloads and Options tabs, search,
//  and the floating tab bar. Home shows the pinned games in a row, then
//  every installed game in a grid. The PC, its address, Desktop and Big
//  Picture are in Options. Downloads needs Sunlight, the companion on the
//  PC: greyed without it.
//

import SwiftUI

enum HomeTab: CaseIterable {
    /// The hero, the pinned games, then the installed games.
    case home
    /// Every game in a grid, with filters.
    case library
    /// Installs in progress on the PC (Sunlight).
    case downloads
    case options

    /// Tabs that work: Downloads only with a paired companion.
    static func available(companion: Bool) -> [HomeTab] {
        companion ? [.home, .library, .downloads, .options] : [.home, .library, .options]
    }
}

private enum HomeFocus: Hashable {
    /// The PC and its modes, at the top of Options.
    case host, bigPicture, desktop
    case featured
    /// A cover in the pinned row.
    case pinned(Int)
    /// A cover in the installed grid.
    case installed(Int)
    case empty
    case option(Int)
    case refresh
    case result(Int)
    /// In the Library tab's grid, which handles the controller itself.
    case grid

    var isTopBar: Bool { self == .host || self == .bigPicture || self == .desktop }
}

/// One row of the Options tab.
private struct OptionRow {
    let title: String
    let value: String
    var action: (() -> Void)?
    var soon = false
    /// False for a row that switches its value in place.
    var chevron = true
}

struct LibraryView: View {
    #if DEBUG
    /// -MoonshinePlay already launched its game in this run.
    private static var reviewPlayDone = false
    #endif
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore
    @AppStorage(LibraryHero.styleKey) private var heroStyle = LibraryHero.Style.smart.rawValue
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var tab: HomeTab = .home
    @SwiftUI.State private var focus: HomeFocus = .featured
    @SwiftUI.State private var searchOpen = false
    /// The game shown in the hero: the last cover picked, else the featured one.
    @SwiftUI.State private var heroID: String?
    @SwiftUI.State private var query = ""
    /// Columns of the installed grid, for the controller.
    @SwiftUI.State private var columns = 3
    @FocusState private var searchFieldFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Landscape on a phone: little height, so the floating UI shrinks.
    private var compactHeight: Bool { verticalSizeClass == .compact }

    private var tabs: [HomeTab] { HomeTab.available(companion: companion.isConnected) }

    /// Installed games of the selected PC, most recently played first (then
    /// by name), without the Desktop and Big Picture entries that Options
    /// launches.
    private var shelf: [GameItem] {
        recentFirst(companion.items.filter { $0.isInstalled && $0.remote?.hidden != true && !store.isModeApp($0.app) })
    }

    /// Pinned games (Sunlight's favorites), installed or not, most recently
    /// played first.
    private var pinned: [GameItem] {
        recentFirst(companion.items.filter { $0.remote?.favorite == true && $0.remote?.hidden != true && !store.isModeApp($0.app) })
    }

    private func recentFirst(_ items: [GameItem]) -> [GameItem] {
        items.enumerated().sorted { a, b in
            let pa = store.lastPlayed(a.element), pb = store.lastPlayed(b.element)
            return pa != pb ? pa > pb : a.offset < b.offset
        }.map(\.element)
    }

    private var featured: GameItem? { shelf.first { companion.isRunning($0) } ?? shelf.first }

    /// The game picked last (pinned or installed), else the featured one.
    private var heroGame: GameItem? { (shelf + pinned).first { $0.id == heroID } ?? featured }

    /// The hero's main button: Play for an installed game, Install for one
    /// Sunlight can install, else its page (download in progress...).
    private func heroButton(_ game: GameItem) -> (symbol: String, title: String, action: () -> Void) {
        if game.isInstalled {
            return ("play.fill", companion.isRunning(game) ? "Reprendre" : "Jouer", { launcher?.launch(game) })
        }
        if !game.state.isActive, companion.capabilities(for: game)?.install == true {
            return ("arrow.down.circle.fill", "Installer", { companion.install(game) })
        }
        return ("arrow.right", "Voir le jeu", { open(game) })
    }

    /// The game under the controller's focus on Home.
    private var focusedGame: GameItem? {
        switch focus {
        case .pinned(let i): return pinned.indices.contains(i) ? pinned[i] : nil
        case .installed(let i): return shelf.indices.contains(i) ? shelf[i] : nil
        default: return nil
        }
    }

    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    private var ambientGame: GameItem? {
        tab == .home ? heroGame : nil
    }

    var body: some View {
        ZStack {
            Backdrop(image: store.backdrop(for: ambientGame, artwork: artwork, companion: companion))
            switch tab {
            case .home: homeTab
            case .library:
                GamesView(initialFilter: .all, embedded: true,
                          hasFocus: focus == .grid && !searchOpen)
            case .options: optionsTab
            case .downloads:
                DownloadsView(hasFocus: focus == .grid && !searchOpen)
            }
            if searchOpen { searchResults.transition(.opacity) }
            if tab == .home && !searchOpen { homeNotices }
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
            // Review aids: -MoonshineTab options|library, -MoonshineSearch, -MoonshineLaunch, -MoonshineSwitch.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-MoonshineTab"), i + 1 < args.count, args[i + 1] == "options" { select(.options) }
            if let i = args.firstIndex(of: "-MoonshineTab"), i + 1 < args.count, args[i + 1] == "library" { select(.library) }
            if let i = args.firstIndex(of: "-MoonshineTab"), i + 1 < args.count, args[i + 1] == "downloads" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { select(.downloads) }
            }
            if args.contains("-MoonshineSearch") { openSearch() }
            // -MoonshineHero steam/736260: that game in the hero (before
            // -MoonshineLaunch, which shows the hero's launch screen).
            if let i = args.firstIndex(of: "-MoonshineHero"), i + 1 < args.count {
                let id = "sunlight:" + args[i + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { heroID = id }
            }
            if args.contains("-MoonshineLaunch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { store.launching = heroGame }
                // -MoonshineOffer notDetected|noAnswer|noDetection|gameStopped|detected:<probe>:
                // the launch screen in that state (nothing is launched).
                if let i = args.firstIndex(of: "-MoonshineOffer"), i + 1 < args.count {
                    let value = args[i + 1]
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                        guard let curtain = launcher?.curtain else { return }
                        curtain.phase = .finishing
                        if value.hasPrefix("detected:") {
                            let probe = String(value.dropFirst("detected:".count))
                            curtain.readyReason = probe
                            curtain.detection = SunlightReadyDetection(match: "any", elapsedMs: 39000, probes: [
                                .init(type: probe, matched: true, score: 0.987, bestScore: 0.987, threshold: 0.9)])
                            curtain.detected = true
                            return
                        }
                        switch value {
                        case "notDetected":
                            curtain.readyReason = StreamReveal.timeoutReason
                            curtain.detection = SunlightReadyDetection(match: "any", elapsedMs: 45000, probes: [
                                .init(type: "fullscreen", matched: false, state: "none"),
                                .init(type: "image", matched: false, bestScore: 0.62, threshold: 0.9)])
                            curtain.offer = .notDetected
                        case "noAnswer": curtain.offer = .noAnswer
                        case "gameStopped": curtain.offer = .gameStopped
                        default: curtain.offer = .noDetection
                        }
                    }
                }
            }
            // -MoonshinePlay: really launches the hero's game (or, with
            // `desktop`, the Desktop button), to review the launch screen
            // and the stream's reveal live.
            // Once per run: the library appears again when the stream ends,
            // and must not launch the game a second time.
            if let i = args.firstIndex(of: "-MoonshinePlay"), !Self.reviewPlayDone {
                Self.reviewPlayDone = true
                let desktop = i + 1 < args.count && args[i + 1] == "desktop"
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    if desktop { launcher?.launchMode(.desktop) } else if let game = heroGame { launcher?.launch(game) }
                }
            }
            if let i = args.firstIndex(of: "-MoonshinePick"), i + 1 < args.count, let n = Int(args[i + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if shelf.indices.contains(n) { focus = .installed(n) }
                }
            }
            if let i = args.firstIndex(of: "-MoonshinePickPinned"), i + 1 < args.count, let n = Int(args[i + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if pinned.indices.contains(n) { pick(pinned[n], at: n) }
                }
            }
            if args.contains("-MoonshineSwitch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard let app = shelf.first else { return }
                    store.switchRequest = SwitchRequest(item: app, running: shelf.dropFirst().first, bitrateKbps: nil)
                }
            }
            #endif
        }
        .onChange(of: shelf.count) { _, count in
            if case .installed(let i) = focus, i >= count { focus = count > 0 ? .installed(count - 1) : defaultFocus(for: tab) }
            if focus == .empty, count > 0 { focus = .featured }
            if focus == .featured, count == 0 { focus = defaultFocus(for: tab) }
        }
        .onChange(of: pinned.count) { _, count in
            if case .pinned(let i) = focus, i >= count { focus = count > 0 ? .pinned(count - 1) : defaultFocus(for: tab) }
            if focus == .empty, count > 0 { focus = defaultFocus(for: tab) }
        }
        .onChange(of: store.selectedHostID) { _, _ in heroID = nil; focus = defaultFocus(for: tab) }
        // The companion went away: leave its tab.
        .onChange(of: companion.isConnected) { _, connected in if !connected, tab == .downloads { select(.home) } }
        // With a controller, the hero follows the focused cover.
        .onChange(of: focus) { _, _ in
            if let game = focusedGame { heroID = game.id }
        }
    }

    // MARK: Home tab

    /// The PC waits on something (a click for Steam, a question, a removal
    /// held until the stream ends): floats over the hero until it moves on.
    private var homeNotices: some View {
        VStack {
            NoticeBanner(notices: companion.notices, limit: 2) { notice in
                if let item = companion.act(on: notice) { router.push(.game(hostID: item.hostID, appID: item.id)) }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .animation(.easeInOut(duration: 0.25), value: companion.notices.map(\.id))
    }

    private var homeTab: some View {
        GeometryReader { geo in
            let heroHeight = compactHeight ? geo.size.height + geo.safeAreaInsets.top
                                           : min(max(geo.size.height * 0.62, 420), 640)
            let cols = Self.gridColumns(width: geo.size.width - geo.safeAreaInsets.leading - geo.safeAreaInsets.trailing)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if shelf.isEmpty && pinned.isEmpty {
                            emptyState
                                .frame(maxWidth: .infinity)
                                .padding(.top, geo.safeAreaInsets.top + 160)
                        } else {
                            if let game = heroGame {
                                let button = heroButton(game)
                                LibraryHero(item: game, running: companion.isRunning(game),
                                            lastLabel: companion.lastPlayedLabel(game),
                                            buttonSymbol: button.symbol, buttonTitle: button.title,
                                            playFocused: focus == .featured, height: heroHeight,
                                            // Portrait: a squarer crop of the wide (about 3:1) art,
                                            // so it is not zoomed into a blur; the details sit below.
                                            artHeight: compactHeight ? heroHeight
                                                                     : min(heroHeight, geo.size.width * 0.95 + geo.safeAreaInsets.top),
                                            // Full screen in landscape: keep Play above the tab bar.
                                            insets: EdgeInsets(top: 0, leading: geo.safeAreaInsets.leading,
                                                               bottom: compactHeight ? 84 : 12,
                                                               trailing: geo.safeAreaInsets.trailing),
                                            portrait: geo.size.width < geo.size.height,
                                            open: { open(game) }, play: button.action)
                                    .id("hero")
                            } else {
                                Color.clear.frame(height: geo.safeAreaInsets.top + 20)
                            }
                            Group {
                                if !pinned.isEmpty {
                                    SectionHeader(title: "Épinglés", detail: gamesCount(pinned.count))
                                        .padding(.top, 10)
                                    ScrollView(.horizontal) {
                                        LazyHStack(alignment: .top, spacing: 12) {
                                            ForEach(Array(pinned.enumerated()), id: \.element.id) { index, app in
                                                ShelfCover(item: app, running: companion.isRunning(app),
                                                           label: companion.lastPlayedLabel(app),
                                                           focused: focus == .pinned(index),
                                                           selected: app.id == heroGame?.id)
                                                    .id("pinned-\(app.id)")
                                                    .onTapGesture { pick(app, at: index) }
                                                    .gameMenu(app)
                                            }
                                        }
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 12)
                                    }
                                    .scrollIndicators(.hidden)
                                    // The focused cover's glow spills past the row.
                                    .scrollClipDisabled()
                                }
                                if !shelf.isEmpty {
                                    SectionHeader(title: "Installés", detail: gamesCount(shelf.count)) {
                                        select(.library)
                                    }
                                    .padding(.top, 10)
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols),
                                              alignment: .leading, spacing: 18) {
                                        ForEach(Array(shelf.enumerated()), id: \.element.id) { index, app in
                                            GridCover(item: app, running: companion.isRunning(app),
                                                      label: companion.lastPlayedLabel(app),
                                                      focused: focus == .installed(index))
                                                .id("installed-\(app.id)")
                                                .onTapGesture { focus = .installed(index); open(app) }
                                                .gameMenu(app)
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.top, 12)
                                }
                            }
                            .frame(maxWidth: 900, alignment: .leading)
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
                        case .pinned(let i): if pinned.indices.contains(i) { proxy.scrollTo("pinned-\(pinned[i].id)", anchor: .center) }
                        case .installed(let i): if shelf.indices.contains(i) { proxy.scrollTo("installed-\(shelf[i].id)", anchor: .center) }
                        case .featured: proxy.scrollTo("hero", anchor: .top)
                        default: break
                        }
                    }
                }
            }
            .onAppear { columns = cols }
            .onChange(of: cols) { _, new in columns = new }
        }
    }

    private func gamesCount(_ n: Int) -> String { n == 1 ? "1 jeu" : "\(n) jeux" }

    /// Covers of at least 110 pt, 12 pt apart, inside 20 pt margins (as in
    /// the Library tab).
    private static func gridColumns(width: CGFloat) -> Int {
        max(2, Int((min(width, 900) - 40 + 12) / 122))
    }

    /// A tap on a pinned cover shows it in the hero; a tap on the cover
    /// already shown opens its page, like a double click on the Mac.
    private func pick(_ app: GameItem, at index: Int) {
        focus = .pinned(index)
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
            if loadingGames {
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
            if let action, !loadingGames {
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

    /// Sunshine's apps, or Sunlight still on its way (a few seconds at
    /// most, rather than flash Sunshine's apps first).
    private var loadingGames: Bool {
        store.isLoadingGames || (store.selectedHost != nil && companion.librarySource == .waiting)
    }

    private var emptyContent: (String, String, String, String?) {
        guard let host = store.selectedHost else {
            return ("wifi", "Recherche de PC…",
                    "Lance Sunshine sur ton PC, sur le même réseau. S'il n'apparaît pas, ajoute-le avec son adresse IP.",
                    "Ajouter un PC")
        }
        if loadingGames { return ("", "Chargement des jeux…", host.name, nil) }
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
            if companion.librarySource == .sunlight {
                return ("square.grid.2x2", "Aucun jeu installé",
                        "Installe des jeux depuis la bibliothèque : Sunlight les télécharge sur \(host.name).", "Bibliothèque")
            }
            return ("square.grid.2x2", "Aucun jeu", "Ajoute des applications dans Sunshine.", "Actualiser")
        }
    }

    private func runEmptyAction() {
        guard let host = store.selectedHost else { router.push(.addHost); return }
        switch host.state {
        case .offline: store.wake(host)
        default:
            if host.pairState != .paired {
                store.startPairing(host)
            } else if companion.librarySource == .sunlight {
                select(.library)
            } else {
                store.refresh(host, userInitiated: true)
            }
        }
    }

    // MARK: Options tab

    private var optionRows: [OptionRow] {
        let host = store.selectedHost
        let key = artwork.apiKey
        let sunshine = SunshineSettingsText()
        let managedBySunlight = host.map { companion.servesArtwork(hostID: $0.uuid) } ?? false
        return [
            OptionRow(title: "Machine par défaut",
                      value: host.map { [$0.name, $0.activeAddress].compactMap { $0 }.joined(separator: " · ") } ?? "Aucune",
                      action: { router.push(.hosts) }),
            OptionRow(title: "Débit par défaut", value: BitrateFormat.label(prefs.bitrateKbps),
                      action: { router.push(.bitrate(hostID: nil, appID: nil)) }),
            OptionRow(title: "Qualité du stream", value: "\(prefs.resolutionLabel) · \(prefs.framerate) i/s",
                      action: { router.push(.settings) }),
            // Home's hero and the game page's header: the game's background,
            // or, in portrait, its cover without the logo (Sunlight's
            // portrait_clean) when it has one.
            OptionRow(title: "Image des jeux",
                      value: heroStyle == LibraryHero.Style.cover.rawValue ? "Jaquette sans logo" : "Fond du jeu",
                      action: {
                          heroStyle = heroStyle == LibraryHero.Style.cover.rawValue
                              ? LibraryHero.Style.smart.rawValue : LibraryHero.Style.cover.rawValue
                      },
                      chevron: false),
            // SteamGridDB: for PCs that only have Sunshine. Greyed while the
            // PC's Sunlight serves the artwork.
            OptionRow(title: sunshine.title,
                      value: sunshine.rowValue(managedBySunlight: managedBySunlight,
                                               keySuffix: key.isEmpty ? nil : String(key.suffix(4))),
                      action: managedBySunlight ? nil : { router.push(.sunshine) },
                      soon: managedBySunlight),
            OptionRow(title: "Sunlight", value: companionLabel, action: { router.push(.companion) }),
            OptionRow(title: "Actualisation", value: "Toutes les 5 min", soon: true),
            OptionRow(title: "Wake-on-LAN", value: "Activé", soon: true),
        ]
    }

    private var focusableOptions: [Int] { optionRows.indices.filter { optionRows[$0].action != nil } }

    /// Sunshine's app for Big Picture or Desktop, as before Sunlight.
    private func sunshineApp(_ button: ModeButton) -> TemporaryApp? {
        button == .bigPicture ? store.bigPictureApp : store.desktopApp
    }

    /// Hidden when Sunlight lacks the shortcut (no Steam: no Big Picture).
    private func modeAvailable(_ button: ModeButton) -> Bool {
        companion.modeTarget(button) != .hidden
    }

    /// Big Picture and Desktop: Sunlight's shortcuts while it is connected
    /// and lists them, else the Sunshine apps of the same name (greyed when
    /// the PC has no such app).
    private func modeUsable(_ button: ModeButton) -> Bool {
        switch companion.modeTarget(button) {
        case .sunlight: return true
        case .sunshine: return sunshineApp(button) != nil
        case .hidden: return false
        }
    }

    private func launchMode(_ button: ModeButton) { launcher?.launchMode(button) }

    // MARK: Top of Options: the PC, Big Picture, Desktop

    private var topBar: some View {
        HStack {
            Button { focus = .host; router.push(.hosts) } label: {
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

            if modeAvailable(.bigPicture) || modeAvailable(.desktop) {
                HStack(spacing: 2) {
                    if modeAvailable(.bigPicture) {
                        modeButton(.bigPicture, symbol: "gamecontroller", label: "Lancer le mode Big Picture", focused: focus == .bigPicture)
                    }
                    if modeAvailable(.desktop) {
                        modeButton(.desktop, symbol: "desktopcomputer", label: "Lancer le mode Desktop", focused: focus == .desktop)
                    }
                }
                .padding(3)
                .glass(Capsule(), tint: 0.10, border: 0.22)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            }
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

    /// Greyed when the PC has no Sunshine app for it (without Sunlight).
    private func modeButton(_ button: ModeButton, symbol: String, label: String, focused: Bool) -> some View {
        Button { launchMode(button) } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(focused ? Theme.onAccent : Theme.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(focused ? Theme.accent : .clear))
                .animation(Theme.focusSpring, value: focused)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .comingSoon(!modeUsable(button))
    }

    private var optionsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar
                    .padding(.bottom, 18)
                LargeTitle("Options")
                let rows = optionRows
                GlassList {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GlassListRow(title: row.title, value: row.value, chevron: row.action != nil && row.chevron,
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

                Text("Moonshine \(Self.appVersion) · basé sur Moonlight (GPLv3), compatible Sunshine.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textDim)
                    .padding(.top, 16)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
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

    /// The companion's state, in the Options tab.
    /// "0.1.0 (12)": the release and the build number (the CI run).
    static let appVersion: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }()

    private var companionLabel: String {
        switch companion.status {
        case .none: return companion.discoveredForSelected == nil ? "Non détecté" : "Détecté"
        case .unpaired: return "À appairer"
        case .connecting: return "Connexion…"
        // "v1.2.0", but a commit ("cfd97cc") as it is.
        case .connected: return "Connecté" + (companion.info?.version.map { " · " + ($0.first?.isNumber == true ? "v\($0)" : $0) } ?? "")
        case .unreachable: return "Injoignable"
        }
    }

    private func refreshGames() {
        guard let host = store.selectedHost else { return }
        store.refresh(host, userInitiated: true)
        companion.refresh(rescan: true)
        store.show("Actualisation de la liste des jeux de \(host.name)")
    }

    // MARK: Search

    /// Installed games first, then the ones to install.
    private var results: [GameItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matches = companion.items.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        return (matches.filter(\.isInstalled) + matches.filter { !$0.isInstalled })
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
                                .gameMenu(app)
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
                    .padding(.top, 16)
                    .padding(.bottom, 130)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focus) { _, new in
                    if case .result(let i) = new, results.indices.contains(i) { withAnimation { proxy.scrollTo(results[i].id, anchor: .center) } }
                }
            }
        }
    }

    private func resultRow(_ app: GameItem, focused: Bool) -> some View {
        let badge = companion.badge(for: app)
        return HStack(spacing: 12) {
            CoverArt(item: app)
                .saturation(app.isInstalled ? 1 : 0.2)
                .frame(width: 36, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(companion.lastPlayedLabel(app)).font(.system(size: 12.5)).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 8)
            Text(badge.text)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(badge.strong ? Theme.tealLight : Theme.textDim)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(badge.strong ? Theme.online.opacity(0.2) : Color.white.opacity(0.1)))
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
                HStack(spacing: 2) {
                    tabButton(.home, title: "Accueil", symbol: "house", selectedSymbol: "house.fill")
                    tabButton(.library, title: "Bibliothèque", symbol: "square.grid.2x2", selectedSymbol: "square.grid.2x2.fill")
                    tabButton(.downloads, title: "Téléchargements", symbol: "arrow.down.to.line",
                              badge: companion.activeDownloads.count,
                              badgeColor: companion.notices.contains { $0.isAttention } ? Theme.attention : Theme.teal)
                        .comingSoon(!companion.isConnected)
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

    private func tabButton(_ id: HomeTab, title: String, symbol: String, selectedSymbol: String? = nil,
                           badge: Int = 0, badgeColor: Color = Theme.teal) -> some View {
        let selected = tab == id
        return Button { select(id) } label: {
            Image(systemName: selected ? (selectedSymbol ?? symbol) : symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(selected ? Theme.text : Color.white.opacity(0.72))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(badgeColor))
                            .offset(x: 10, y: -8)
                    }
                }
                .frame(width: 60)
                .frame(maxHeight: .infinity)
                .background(Capsule().fill(selected ? Color.white.opacity(0.22) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge > 0 ? "\(title), \(badge) en cours" : title)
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
        guard tabs.contains(id) else { return }
        if searchOpen { closeSearch() }
        tab = id
        focus = defaultFocus(for: id)
    }

    // MARK: Controller

    private func defaultFocus(for tab: HomeTab) -> HomeFocus {
        switch tab {
        case .home:
            if heroGame != nil { return .featured }
            if !pinned.isEmpty { return .pinned(0) }
            return shelf.isEmpty ? .empty : .installed(0)
        case .library: return .grid
        case .options: return focusableOptions.first.map { .option($0) } ?? .refresh
        case .downloads: return .grid
        }
    }

    private func open(_ app: GameItem) {
        if searchOpen { closeSearch() }
        router.push(.game(hostID: app.hostID, appID: app.id))
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .l1, .r1:
            let tabs = self.tabs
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
        case .home: handleHome(button)
        case .library: if button == .b { select(.home) }
        case .options: handleOptions(button)
        case .downloads: if button == .b { select(.home) }
        }
    }

    private func handleHome(_ button: PadButton) {
        let cols = max(columns, 1)
        /// The first row above the installed grid.
        let aboveGrid: HomeFocus? = !pinned.isEmpty ? .pinned(0) : (heroGame != nil ? .featured : nil)
        switch focus {
        case .empty:
            if button == .a { runEmptyAction() }
        case .featured:
            switch button {
            case .down:
                if !pinned.isEmpty { focus = .pinned(0) } else if !shelf.isEmpty { focus = .installed(0) }
            case .a: if let game = heroGame { heroButton(game).action() }
            case .x: if let game = heroGame, game.isInstalled { launcher?.launch(game) }
            default: break
            }
        case .pinned(let i):
            switch button {
            case .left: focus = .pinned(max(i - 1, 0))
            case .right: focus = .pinned(min(i + 1, pinned.count - 1))
            case .up: if heroGame != nil { focus = .featured }
            case .down: if !shelf.isEmpty { focus = .installed(min(i, cols - 1, shelf.count - 1)) }
            case .a: if pinned.indices.contains(i) { open(pinned[i]) }
            case .x: if pinned.indices.contains(i), pinned[i].isInstalled { launcher?.launch(pinned[i]) }
            default: break
            }
        case .installed(let i):
            switch button {
            case .left: focus = .installed(max(i - 1, 0))
            case .right: focus = .installed(min(i + 1, shelf.count - 1))
            case .up:
                if i - cols >= 0 {
                    focus = .installed(i - cols)
                } else if case .pinned = aboveGrid {
                    focus = .pinned(min(i, pinned.count - 1))
                } else if let aboveGrid {
                    focus = aboveGrid
                }
            case .down:
                if i + cols < shelf.count { focus = .installed(i + cols) }
                else if i / cols < (shelf.count - 1) / cols { focus = .installed(shelf.count - 1) }
            case .a: if shelf.indices.contains(i) { open(shelf[i]) }
            case .x: if shelf.indices.contains(i) { launcher?.launch(shelf[i]) }
            default: break
            }
        default:
            focus = defaultFocus(for: .home)
        }
    }

    private func handleTopBar(_ button: PadButton) {
        let order: [HomeFocus] = [.host] + (modeUsable(.bigPicture) ? [.bigPicture] : []) + (modeUsable(.desktop) ? [.desktop] : [])
        let i = order.firstIndex(of: focus) ?? 0
        switch button {
        case .left: focus = order[max(i - 1, 0)]
        case .right: focus = order[min(i + 1, order.count - 1)]
        case .down: focus = defaultFocus(for: .options)
        case .a:
            switch focus {
            case .bigPicture: launchMode(.bigPicture)
            case .desktop: launchMode(.desktop)
            default: router.push(.hosts)
            }
        default: break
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
    /// The art: the hero centered (review only), the hero framed on its
    /// subject, or the cover without its logo (Options, "Image des
    /// jeux", also used by the game page's header).
    enum Style: String { case center, smart, cover }
    static let styleKey = "ms.heroStyle"
    /// Review aid: -MoonshineHeroStyle center|smart|cover, over the option.
    static let argumentStyle: Style? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-MoonshineHeroStyle"), i + 1 < args.count else { return nil }
        return Style(rawValue: args[i + 1]) ?? .smart
    }()
    @AppStorage(LibraryHero.styleKey) private var storedStyle = Style.smart.rawValue
    private var style: Style { Self.style(stored: storedStyle) }
    static func style(stored: String) -> Style { argumentStyle ?? Style(rawValue: stored) ?? .smart }

    let item: GameItem
    let running: Bool
    let lastLabel: String
    /// The main button: Play, Install or the game's page.
    let buttonSymbol: String
    let buttonTitle: String
    let playFocused: Bool
    let height: CGFloat
    /// Height of the art, from the top; the rest is the screen's backdrop.
    var artHeight: CGFloat? = nil
    /// Room kept clear around the details: side safe areas, tab bar.
    var insets = EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0)
    /// The screen is taller than wide: "Jaquette sans logo" applies there
    /// only; in landscape the hero stays.
    var portrait = true
    let open: () -> Void
    let play: () -> Void

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore

    private var neverPlayed: Bool { store.lastPlayed(item) <= 0 }

    var body: some View {
        let _ = (store.artVersion, artwork.version)
        let hero = artwork.image(.hero, for: item, companion: companion)
        ZStack(alignment: .bottomLeading) {
            VStack(spacing: 0) {
                art(hero: hero)
                    .frame(height: artHeight ?? height)
                    .clipped()
                    .id(item.id)
                    .transition(.opacity)
                    // The art fades out into the screen's blurred backdrop.
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: open)
                Spacer(minLength: 0)
            }
            // Dark under the status bar.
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
                .id("details-\(item.id)")
                .transition(.opacity)
                .padding(.horizontal, 20)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.leading, insets.leading)
                .padding(.bottom, insets.bottom)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        // Not clipped: the art clips itself, and Play's focus glow may
        // spill past the hero's bottom edge.
        .animation(.easeOut(duration: 0.25), value: item.id)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func art(hero: UIImage?) -> some View {
        let style = self.style
        // The logo (or name) sits over the art: covers without their logo.
        // A game without a clean cover keeps its hero.
        if style == .cover, portrait, let cover = artwork.logoFreeCover(for: item, companion: companion), cover.source == .clean {
            // Framed on its subject: the hero is much wider than a cover.
            FocusedFill(image: cover.image)
        } else if let hero {
            if style == .center {
                Color.clear.overlay { Image(uiImage: hero).resizable().scaledToFill() }.clipped()
            } else {
                FocusedFill(image: hero)
            }
        } else if let cover = store.backdrop(for: item, artwork: artwork, companion: companion, logoFree: true) {
            GeometryReader { geo in
                // No hero: a clean cover shows sharp in a frame about as
                // tall as wide (portrait). Stretched across a landscape
                // screen it would be soft, and a cover with its logo would
                // repeat the title: those are blurred.
                if geo.size.width <= geo.size.height * 1.25,
                   artwork.logoFreeCover(for: item, companion: companion)?.source == .clean {
                    FocusedFill(image: cover)
                } else {
                    Color.clear
                        .overlay {
                            Image(uiImage: cover).resizable().scaledToFill()
                                .blur(radius: 40, opaque: true)
                                .saturation(1.3)
                                .overlay(Color.black.opacity(0.25))
                        }
                        .clipped()
                }
            }
        } else {
            GeneratedCover(title: "")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            logo
            if running || !neverPlayed || !item.isInstalled {
                HStack(spacing: 7) {
                    if running {
                        Circle().fill(Theme.online).frame(width: 8, height: 8).shadow(color: Theme.online, radius: 5)
                    }
                    // Not installed: its state ("À installer", "42 %"...).
                    Text(running ? "En cours" : item.isInstalled ? "Dernière session · \(lastLabel)" : lastLabel)
                        .monospacedDigit()
                }
                .font(.system(size: 13))
                .foregroundStyle(running || item.state.isActive ? Theme.tealLight : Color.white.opacity(0.82))
                .padding(.top, 12)
            }
            HStack(spacing: 10) {
                Button(action: play) {
                    HStack(spacing: 8) {
                        Image(systemName: buttonSymbol).font(.system(size: 14, weight: .bold))
                        Text(buttonTitle)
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
        if let logo = artwork.image(.logo, for: item, companion: companion) {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 260, maxHeight: 96, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(item.name.uppercased())
                .font(.system(size: 36, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .shadow(color: .black.opacity(0.55), radius: 12)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A 2:3 cover in the "Épinglés" row, with the last session under it.
struct ShelfCover: View {
    let item: GameItem
    let running: Bool
    let label: String
    let focused: Bool
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CoverArt(item: item)
                .frame(width: 120, height: 180)
                .modifier(CoverState(item: item, running: running))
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
        .accessibilityLabel("\(item.name), \(label)")
        .accessibilityAddTraits(.isButton)
    }
}

extension CompanionStore {
    /// Running on the PC: the Sunshine app streams, or Sunlight runs it.
    func isRunning(_ item: GameItem) -> Bool {
        if let app = item.app, let host = app.host, let id = app.id, host.currentGame == id { return true }
        guard let key = item.key else { return false }
        return session(for: key) != nil || item.remote?.running == true
    }

    /// "Hier", "Il y a 3 jours", "Jamais lancé", "En cours", or the install
    /// state of a game that is not installed.
    func lastPlayedLabel(_ item: GameItem) -> String {
        if !isRunning(item), !item.isInstalled || item.state.isActive { return badge(for: item).text }
        return lastSessionLabel(item)
    }

    /// "En cours", "Hier", "Jamais lancé", "Date inconnue" (a play time
    /// without a date): the last session only.
    func lastSessionLabel(_ item: GameItem) -> String {
        if isRunning(item) { return "En cours" }
        let t = store.lastPlayed(item)
        guard t > 0 else { return SunlightFormat.noLastSession(playtimeMinutes: item.remote?.playtimeMinutes) }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateTimeStyle = .named
        let text = f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// A short state: "En cours", "Installé", "À installer", "42 %"...
    /// `strong` for states shown in teal.
    func badge(for item: GameItem) -> (text: String, strong: Bool) {
        if isRunning(item) { return ("En cours", true) }
        let fraction = download(for: item)?.progress?.fraction ?? item.remote?.progress?.fraction
        switch item.state {
        case .installed: return ("Installé", true)
        case .updateRequired: return ("Mise à jour", true)
        case .downloading: return (fraction.map { SunlightFormat.percent($0) } ?? "Téléchargement", true)
        case .installRequested:
            if !dependencies(for: item).isEmpty { return ("Prérequis", true) }
            return (download(for: item)?.hint != nil ? "En attente" : "Demandé", true)
        case .queued: return (dependencies(for: item).isEmpty ? "En file" : "Prérequis", true)
        case .paused: return ("En pause", false)
        case .uninstalling: return (item.key.map { SunlightDownloads.removalWord(installed: installed($0)) } ?? "Désinstallation", false)
        case .notInstalled, .cancelled, .other: return ("À installer", false)
        }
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

    /// Sunshine's "Steam Big Picture" app, launched from Options.
    var bigPictureApp: TemporaryApp? {
        games.first { ($0.name ?? "").lowercased().contains("big picture") }
    }

    /// Sunshine's "Desktop" app, launched from Options.
    var desktopApp: TemporaryApp? {
        games.first { ["desktop", "bureau"].contains(($0.name ?? "").lowercased()) }
    }

    /// Desktop and Big Picture, by name: never in a game list.
    func isModeApp(_ app: TemporaryApp?) -> Bool {
        guard let app else { return false }
        return HostStore.isModeApp(named: app.name)
    }
}

/// The state drawn on a cover: running, not installed (greyed), download
/// progress, waiting for a confirmation on the PC.
struct CoverState: ViewModifier {
    let item: GameItem
    let running: Bool
    var corner: CGFloat = 16
    @EnvironmentObject private var companion: CompanionStore

    func body(content: Content) -> some View {
        let download = companion.download(for: item)
        let state = item.state
        let fraction = download?.progress?.fraction ?? item.remote?.progress?.fraction
        content
            .saturation(item.isInstalled || state.isActive ? 1 : 0.15)
            .overlay {
                if !item.isInstalled && !state.isActive { Color.black.opacity(0.35) }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            .overlay(alignment: .topTrailing) {
                if running {
                    badge("play.fill", fill: Theme.online)
                } else if !item.isInstalled && !state.isActive {
                    badge("arrow.down", fill: Color.white.opacity(0.85))
                } else if state == .updateRequired {
                    badge("arrow.triangle.2.circlepath", fill: Theme.teal)
                }
            }
            .overlay(alignment: .bottom) {
                if state.isActive {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(companion.badge(for: item).text)
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                        if state == .downloading || state == .paused, let fraction {
                            ProgressBar(fraction: fraction, dimmed: state == .paused)
                        } else {
                            TimelineView(.animation(minimumInterval: 0.05)) { context in
                                IndeterminateBar(phase: context.date.timeIntervalSinceReferenceDate)
                            }
                        }
                    }
                    .foregroundStyle(Theme.text)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                }
            }
    }

    private func badge(_ symbol: String, fill: Color) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(Theme.onAccent)
            .padding(7)
            .background(Circle().fill(fill))
            .padding(8)
    }
}

/// A thin teal bar for a known progress.
struct ProgressBar: View {
    let fraction: Double
    var dimmed = false
    var height: CGFloat = 5
    /// Overrides the teal (or dimmed white) fill.
    var color: Color? = nil

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Color.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(color ?? (dimmed ? Color.white.opacity(0.6) : Theme.teal))
                        .frame(width: max(height, geo.size.width * min(max(fraction, 0), 1)))
                }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.4), value: fraction)
        .accessibilityValue(Text(SunlightFormat.percent(fraction)))
    }
}
