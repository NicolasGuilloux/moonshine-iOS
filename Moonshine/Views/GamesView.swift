//
//  GamesView.swift
//  Moonshine
//
//  Every game of the selected PC in a grid, narrowed by filter chips: the
//  home's Library tab, or a screen of its own. With Sunlight, the games to
//  install are listed too ("À installer"), and categories and tags from
//  the PC narrow the grid further.
//

import SwiftUI

enum GameFilter: CaseIterable, Hashable {
    case all, installed, installable, favorites, running, neverPlayed, hidden

    var title: String {
        switch self {
        case .all: return "Tous"
        case .installed: return "Installés"
        case .installable: return "À installer"
        case .favorites: return "Favoris"
        case .running: return "En cours"
        case .neverPlayed: return "Jamais lancés"
        case .hidden: return "Masqués"
        }
    }

    /// "À installer" needs Sunlight; "Favoris" and "Masqués" its marks.
    func isAvailable(companion: Bool, marks: Bool) -> Bool {
        switch self {
        case .installable: return companion
        case .favorites, .hidden: return companion && marks
        default: return true
        }
    }
}

private enum GamesFocus: Hashable {
    case filter(GameFilter)
    /// nil: "Toutes".
    case category(String?)
    case tag(String?)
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
    @EnvironmentObject private var companion: CompanionStore
    @Environment(\.launcher) private var launcher

    @SwiftUI.State private var filter: GameFilter?
    @SwiftUI.State private var category: String?
    @SwiftUI.State private var tag: String?
    @SwiftUI.State private var focus: GamesFocus?
    @SwiftUI.State private var columns = 3

    private var route: Route { .games(filter: initialFilter) }
    private var marks: Bool { companion.supports("marks") }
    private var current: GameFilter {
        let f = filter ?? initialFilter
        return f.isAvailable(companion: companion.isConnected, marks: marks) ? f : .all
    }
    /// The chips shown: "Masqués" only when some game is hidden.
    private var shownFilters: [GameFilter] {
        GameFilter.allCases.filter { $0 != .hidden || !games(for: .hidden).isEmpty }
    }
    private var filters: [GameFilter] { shownFilters.filter { $0.isAvailable(companion: companion.isConnected, marks: marks) } }
    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    /// The PC's games by name, without Desktop and Big Picture (top bar modes).
    private var allGames: [GameItem] {
        companion.items.filter { !store.isModeApp($0.app) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func games(for filter: GameFilter) -> [GameItem] {
        let visible = allGames.filter { $0.remote?.hidden != true }
        switch filter {
        case .all: return visible
        case .installed: return visible.filter(\.isInstalled)
        case .installable: return visible.filter { !$0.isInstalled }
        case .favorites: return visible.filter { $0.remote?.favorite == true }
        case .running: return visible.filter { companion.isRunning($0) }
        case .neverPlayed: return visible.filter { $0.isInstalled && store.lastPlayed($0) <= 0 }
        case .hidden: return allGames.filter { $0.remote?.hidden == true }
        }
    }

    private var list: [GameItem] {
        games(for: current).filter { item in
            (category == nil || (item.remote?.categories ?? []).contains(category!))
                && (tag == nil || (item.remote?.tags ?? []).contains(tag!))
        }
    }

    /// The most used labels first, at most 24.
    private static func labels(_ lists: [[String]]) -> [String] {
        var counts: [String: Int] = [:]
        for list in lists { for label in Set(list) { counts[label, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedCompare($1.key) == .orderedAscending }
            .prefix(24).map(\.key)
    }

    private var categories: [String] { Self.labels(games(for: current).map { $0.remote?.categories ?? [] }) }
    private var tags: [String] { Self.labels(games(for: current).map { $0.remote?.tags ?? [] }) }

    var body: some View {
        GeometryReader { geo in
            let cols = Self.columnCount(width: geo.size.width)
            ZStack(alignment: .top) {
                Backdrop(image: store.backdrop(for: focusedGame, artwork: artwork, companion: companion))
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !embedded {
                                BackButton(action: router.pop)
                                    .padding(.horizontal, 20)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                LargeTitle(embedded ? "Bibliothèque" : "Jeux")
                                Text(subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textDim)
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, embedded ? 0 : 14)

                            filterBar
                                .padding(.top, 16)
                                .id("filters")
                            let categories = self.categories, tags = self.tags
                            if !categories.isEmpty {
                                labelBar(categories, selected: category, all: "Toutes les catégories", focusFor: { .category($0) })
                                    .id("categories")
                            }
                            if !tags.isEmpty {
                                labelBar(tags, selected: tag, all: "Tous les tags", focusFor: { .tag($0) })
                                    .id("tags")
                            }

                            if list.isEmpty {
                                Text(emptyText)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.textDim)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 28)
                            } else {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols),
                                          alignment: .leading, spacing: 18) {
                                    ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                                        GridCover(item: item, running: companion.isRunning(item),
                                                  label: companion.lastPlayedLabel(item),
                                                  focused: hasFocus && focus == .game(index))
                                            .id(index)
                                            .onTapGesture { focus = .game(index); open(item) }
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
                    .refreshable { companion.refresh(rescan: true) }
                    .onChange(of: focus) { _, new in
                        withAnimation(.easeOut(duration: 0.25)) {
                            switch new {
                            case .game(let i): proxy.scrollTo(i, anchor: .center)
                            case .filter: proxy.scrollTo("filters", anchor: .center)
                            case .category: proxy.scrollTo("categories", anchor: .center)
                            case .tag: proxy.scrollTo("tags", anchor: .center)
                            case nil: break
                            }
                        }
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
        .onChange(of: current) { _, _ in
            // A label of the previous filter may match nothing now.
            if let c = category, !categories.contains(c) { category = nil }
            if let t = tag, !tags.contains(t) { tag = nil }
        }
    }

    private var subtitle: String {
        let visible = games(for: .all)
        let installed = visible.filter(\.isInstalled).count
        if companion.isConnected, installed != visible.count {
            return "\(installed) installés sur \(pcName) · \(visible.count) dans la bibliothèque"
        }
        return "\(visible.count) jeux sur \(pcName)"
    }

    /// Covers of at least 110 pt, 12 pt apart, inside 20 pt margins.
    private static func columnCount(width: CGFloat) -> Int {
        let usable: CGFloat = min(width, 900) - 40 + 12
        let fit = Int(usable / CGFloat(122))
        return max(2, fit)
    }

    private var focusedGame: GameItem? {
        if case .game(let i) = focus, list.indices.contains(i) { return list[i] }
        return nil
    }

    private var emptyText: String {
        if category != nil || tag != nil { return "Aucun jeu ne correspond à ces filtres." }
        switch current {
        case .running: return "Aucun jeu en cours sur \(pcName)."
        case .neverPlayed: return "Tu as déjà lancé tous les jeux de \(pcName)."
        case .installable: return "Tous tes jeux sont installés sur \(pcName)."
        case .favorites: return "Aucun favori : ajoute-en depuis la page d'un jeu."
        case .hidden: return "Aucun jeu masqué."
        default:
            if companion.isLoading { return "Chargement de la bibliothèque…" }
            return "Aucun jeu sur \(pcName)."
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(shownFilters, id: \.self) { item in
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
        let available = item.isAvailable(companion: companion.isConnected, marks: marks)
        let count = available ? games(for: item).count : nil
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
        .comingSoon(!available)
    }

    /// A row of category or tag chips; the first one clears it.
    private func labelBar(_ labels: [String], selected: String?, all: String,
                          focusFor: @escaping (String?) -> GamesFocus) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach([nil] + labels.map { Optional($0) }, id: \.self) { label in
                        labelChip(label ?? all, selected: selected == label, focused: hasFocus && focus == focusFor(label)) {
                            pickLabel(label, row: focusFor(label))
                        }
                        .id(label ?? "")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 5)
            }
            .scrollIndicators(.hidden)
            .onChange(of: focus) { _, new in
                if let new, labels.contains(where: { focusFor($0) == new }) || new == focusFor(nil) {
                    let id: String
                    switch new {
                    case .category(let l), .tag(let l): id = l ?? ""
                    default: id = ""
                    }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func labelChip(_ title: String, selected: Bool, focused: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(selected ? Theme.onAccent : Theme.text.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(selected ? Theme.tealLight : Color.white.opacity(0.06)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.16)))
        }
        .buttonStyle(.plain)
        .focusRing(focused, corner: 15, scale: 1.06)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func pickLabel(_ label: String?, row: GamesFocus) {
        withAnimation(.easeInOut(duration: 0.2)) {
            switch row {
            case .category: category = (category == label) ? nil : label
            case .tag: tag = (tag == label) ? nil : label
            default: break
            }
        }
        focus = row
    }

    private func choose(_ item: GameFilter) {
        guard item.isAvailable(companion: companion.isConnected, marks: marks) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { filter = item }
    }

    private func open(_ item: GameItem) {
        router.push(.game(hostID: item.hostID, appID: item.id))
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

    /// The rows above the grid, top to bottom.
    private var rows: [GamesFocus] {
        var rows: [GamesFocus] = [.filter(current)]
        if !categories.isEmpty { rows.append(.category(category)) }
        if !tags.isEmpty { rows.append(.tag(tag)) }
        return rows
    }

    private func rowIndex(_ focus: GamesFocus) -> Int? {
        switch focus {
        case .filter: return 0
        case .category: return rows.firstIndex { if case .category = $0 { return true } else { return false } }
        case .tag: return rows.firstIndex { if case .tag = $0 { return true } else { return false } }
        case .game: return nil
        }
    }

    private func handle(_ button: PadButton) {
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
            case .down: moveDown(from: .filter(item))
            case .a: choose(item)
            default: break
            }
        case .category(let label):
            handleLabel(button, label: label, labels: categories, make: { .category($0) })
        case .tag(let label):
            handleLabel(button, label: label, labels: tags, make: { .tag($0) })
        case .game(let i):
            switch button {
            case .left: focus = .game(max(i - 1, 0))
            case .right: focus = .game(min(i + 1, list.count - 1))
            case .up: focus = i - columns >= 0 ? .game(i - columns) : rows.last
            case .down: if i + columns < list.count { focus = .game(i + columns) } else if i / columns < (list.count - 1) / columns { focus = .game(list.count - 1) }
            case .a: if list.indices.contains(i) { open(list[i]) }
            case .x: if list.indices.contains(i), list[i].isInstalled { launcher?.launch(list[i]) }
            default: break
            }
        case nil:
            focus = .filter(current)
        }
    }

    private func handleLabel(_ button: PadButton, label: String?, labels: [String], make: (String?) -> GamesFocus) {
        let all: [String?] = [nil] + labels.map { Optional($0) }
        let i = all.firstIndex(of: label) ?? 0
        switch button {
        case .left: focus = make(all[max(i - 1, 0)])
        case .right: focus = make(all[min(i + 1, all.count - 1)])
        case .up:
            if let r = rowIndex(make(label)), r > 0 { focus = rows[r - 1] }
        case .down: moveDown(from: make(label))
        case .a: pickLabel(label, row: make(label))
        default: break
        }
    }

    private func moveDown(from row: GamesFocus) {
        if let r = rowIndex(row), r + 1 < rows.count {
            focus = rows[r + 1]
        } else if !list.isEmpty {
            focus = .game(0)
        }
    }
}

/// A 2:3 cover that fills its grid column, with the name and its state.
struct GridCover: View {
    let item: GameItem
    let running: Bool
    let label: String
    let focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { CoverArt(item: item) }
                .modifier(CoverState(item: item, running: running))
                .focusRing(focused, corner: 16, scale: 1.06)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(item.isInstalled ? Theme.text : Theme.textDim)
                    .lineLimit(1)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(running || item.state.isActive ? Theme.tealLight : Color.white.opacity(0.62))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .zIndex(focused ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
