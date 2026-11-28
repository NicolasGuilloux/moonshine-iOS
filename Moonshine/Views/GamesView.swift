//
//  GamesView.swift
//  Moonshine
//
//  Every game of the selected PC in a grid, narrowed by filter chips: the
//  home's Library tab, or a screen of its own. "À installer" is greyed:
//  installing games needs a companion on the PC.
//

import SwiftUI

enum GameFilter: CaseIterable, Hashable {
    case all, installed, installable, running, neverPlayed

    var title: String {
        switch self {
        case .all: return "Tous"
        case .installed: return "Installés"
        case .installable: return "À installer"
        case .running: return "En cours"
        case .neverPlayed: return "Jamais lancés"
        }
    }

    /// Filters that work today.
    var isAvailable: Bool { self != .installable }

    static var available: [GameFilter] { allCases.filter(\.isAvailable) }
}

private enum GamesFocus: Hashable {
    case filter(GameFilter)
    case game(Int)
}

struct GamesView: View {
    let initialFilter: GameFilter
    /// In the home's Library tab: no back button, room for the home's top
    /// and tab bars, and the home keeps L1/R1, Y, Menu and B.
    var embedded = false
    /// Embedded: false while the home's top bar has the controller.
    var hasFocus = true
    /// Embedded: up from the filters, back to the home's top bar.
    var onExitTop: (() -> Void)? = nil

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var filter: GameFilter?
    @SwiftUI.State private var focus: GamesFocus?
    @SwiftUI.State private var columns = 3

    private var route: Route { .games(filter: initialFilter) }
    private var current: GameFilter { filter ?? initialFilter }
    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    /// The PC's games by name, without Desktop and Big Picture (top bar modes).
    private var allGames: [TemporaryApp] {
        store.games.filter { !store.isModeApp($0) }
            .sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
    }

    /// Every game the PC streams is installed on it, so "Tous" and
    /// "Installés" match until installable games exist.
    private func games(for filter: GameFilter) -> [TemporaryApp] {
        switch filter {
        case .all, .installed: return allGames
        case .installable: return []
        case .running: return allGames.filter { store.isRunning($0) }
        case .neverPlayed: return allGames.filter { store.lastPlayed($0) <= 0 }
        }
    }

    private var list: [TemporaryApp] { games(for: current) }

    var body: some View {
        GeometryReader { geo in
            let cols = Self.columnCount(width: geo.size.width)
            ZStack(alignment: .top) {
                Backdrop(image: store.backdrop(for: focusedGame, artwork: artwork))
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !embedded {
                                BackButton(action: router.pop)
                                    .padding(.horizontal, 20)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                LargeTitle(embedded ? "Bibliothèque" : "Jeux")
                                Text("\(allGames.count) jeux sur \(pcName)")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textDim)
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, embedded ? 0 : 14)

                            filterBar
                                .padding(.top, 16)

                            if list.isEmpty {
                                Text(emptyText)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.textDim)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 28)
                            } else {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols),
                                          alignment: .leading, spacing: 18) {
                                    ForEach(Array(list.enumerated()), id: \.element.id) { index, app in
                                        GridCover(app: app, running: store.isRunning(app),
                                                  label: store.lastPlayedLabel(app),
                                                  focused: hasFocus && focus == .game(index))
                                            .id(index)
                                            .onTapGesture { focus = .game(index); open(app) }
                                    }
                                }
                                .padding(.horizontal, 20)
                                .padding(.top, 18)
                            }
                        }
                        .padding(.top, embedded ? 70 : 6)
                        .padding(.bottom, embedded ? 130 : 60)
                        .frame(maxWidth: 900)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, new in
                        if case .game(let i) = new { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) } }
                    }
                }
                if !embedded {
                    VStack {
                        Spacer()
                        HintBar(hints: [("A", "Ouvrir"), ("X", "Jouer"), ("L1 R1", "Filtre"), ("B", "Retour")])
                            .padding(.bottom, 8)
                    }
                }
            }
            .onAppear { columns = cols }
            .onChange(of: cols) { _, new in columns = new }
        }
        .onPad(embedded ? .library : route, perform: handlePad)
        .onAppear { if focus == nil { focus = list.isEmpty ? .filter(current) : .game(0) } }
        .onChange(of: list.count) { _, count in
            if case .game(let i) = focus, i >= count { focus = count > 0 ? .game(count - 1) : .filter(current) }
        }
    }

    /// Covers of at least 110 pt, 12 pt apart, inside 20 pt margins.
    private static func columnCount(width: CGFloat) -> Int {
        let usable: CGFloat = min(width, 900) - 40 + 12
        let fit = Int(usable / CGFloat(122))
        return max(2, fit)
    }

    private var focusedGame: TemporaryApp? {
        if case .game(let i) = focus, list.indices.contains(i) { return list[i] }
        return nil
    }

    private var emptyText: String {
        switch current {
        case .running: return "Aucun jeu en cours sur \(pcName)."
        case .neverPlayed: return "Tu as déjà lancé tous les jeux de \(pcName)."
        default: return "Aucun jeu sur \(pcName)."
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(GameFilter.allCases, id: \.self) { item in
                    chip(item)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ item: GameFilter) -> some View {
        let selected = current == item
        let focused = hasFocus && focus == .filter(item)
        let count = item.isAvailable ? games(for: item).count : nil
        return Button { choose(item) } label: {
            HStack(spacing: 6) {
                Text(item.title)
                if let count {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(selected ? Theme.onAccent.opacity(0.6) : Theme.textDim)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(selected ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(selected ? Theme.accent : .clear))
            .glass(Capsule(), tint: selected ? 0 : 0.10, border: selected ? 0 : 0.22)
        }
        .buttonStyle(.plain)
        .focusRing(focused, corner: 18, scale: 1.06)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .comingSoon(!item.isAvailable)
    }

    private func choose(_ item: GameFilter) {
        guard item.isAvailable else { return }
        withAnimation(.easeInOut(duration: 0.2)) { filter = item }
    }

    private func open(_ app: TemporaryApp) {
        guard let host = app.host, let id = app.id else { return }
        router.push(.game(hostID: host.uuid, appID: id))
    }

    private func handlePad(_ button: PadButton) {
        guard embedded else { handle(button); return }
        guard hasFocus else { return }
        switch button {
        case .l1, .r1, .y, .menu, .options, .b: return   // the home's
        case .up:
            if case .filter = focus { onExitTop?(); return }
        default: break
        }
        handle(button)
    }

    private func handle(_ button: PadButton) {
        let filters = GameFilter.available
        switch button {
        case .l1, .r1:
            let i = filters.firstIndex(of: current) ?? 0
            let next = filters[min(max(i + (button == .l1 ? -1 : 1), 0), filters.count - 1)]
            choose(next)
            if case .filter = focus { focus = .filter(next) }
            return
        case .b: router.pop(); return
        default: break
        }
        switch focus {
        case .filter(let item):
            let i = filters.firstIndex(of: item) ?? 0
            switch button {
            case .left: focus = .filter(filters[max(i - 1, 0)])
            case .right: focus = .filter(filters[min(i + 1, filters.count - 1)])
            case .down: if !list.isEmpty { focus = .game(0) }
            case .a: choose(item)
            default: break
            }
        case .game(let i):
            switch button {
            case .left: focus = .game(max(i - 1, 0))
            case .right: focus = .game(min(i + 1, list.count - 1))
            case .up: focus = i - columns >= 0 ? .game(i - columns) : .filter(current)
            case .down: if i + columns < list.count { focus = .game(i + columns) } else if i / columns < (list.count - 1) / columns { focus = .game(list.count - 1) }
            case .a: if list.indices.contains(i) { open(list[i]) }
            case .x: if list.indices.contains(i) { launcher?.launch(list[i]) }
            default: break
            }
        case nil:
            focus = .filter(current)
        }
    }
}

/// A 2:3 cover that fills its grid column, with the name and last session.
struct GridCover: View {
    let app: TemporaryApp
    let running: Bool
    let label: String
    let focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { CoverArt(app: app) }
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
                .focusRing(focused, corner: 16, scale: 1.06)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(running ? Theme.tealLight : Color.white.opacity(0.62))
                    .lineLimit(1)
            }
        }
        .zIndex(focused ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
