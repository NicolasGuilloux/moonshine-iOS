//
//  DownloadsView.swift
//  Moonshine
//
//  The home's Downloads tab: installs running on the PC through Sunlight,
//  with their progress, and the free space of the PC's game libraries.
//

import SwiftUI

struct DownloadsView: View {
    /// False while the home's search has the controller.
    var hasFocus = true

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var companion: CompanionStore

    @SwiftUI.State private var focus = 0

    private var downloads: [SunlightDownload] { companion.activeDownloads }
    private var pcName: String { store.selectedHost?.name ?? "le PC" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LargeTitle("Téléchargements")
                    Text(downloads.isEmpty ? "Rien en cours sur \(pcName)" : "\(downloads.count) en cours sur \(pcName)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                        .padding(.top, 4)

                    // What the PC waits on, until it moves on.
                    NoticeBanner(notices: companion.notices, tap: act)
                        .padding(.top, companion.notices.isEmpty ? 0 : 16)

                    if downloads.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 46))
                                .foregroundStyle(Theme.tealLight)
                            Text("Aucun téléchargement")
                                .font(.system(size: 20, weight: .bold))
                            Text("Choisis un jeu « À installer » dans la bibliothèque : Sunlight le télécharge sur \(pcName), sans lancer de stream.")
                                .font(.callout)
                                .foregroundStyle(Theme.textDim)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 50)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(Array(downloads.enumerated()), id: \.element.key) { index, download in
                                row(download, focused: hasFocus && focus == index)
                                    .id(index)
                                    .onTapGesture { focus = index; open(download) }
                            }
                        }
                        .padding(.top, 18)
                    }

                    if let libraries = companion.libraries?.libraries ?? companion.system?.libraries, !libraries.isEmpty {
                        Text("Espace disque")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.top, 26)
                            .accessibilityAddTraits(.isHeader)
                        GlassList {
                            ForEach(Array(libraries.enumerated()), id: \.offset) { index, library in
                                libraryRow(library, last: index == libraries.count - 1)
                            }
                        }
                        .padding(.top, 10)
                    }
                }
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 130)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .refreshable { companion.refresh() }
            .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
        }
        .onPad(.library, perform: handle)
        .onChange(of: downloads.count) { _, count in focus = min(focus, max(count - 1, 0)) }
    }

    private func row(_ download: SunlightDownload, focused: Bool) -> some View {
        let item = companion.item(for: download.key)
        let state = download.state ?? .queued
        let fraction = download.progress?.fraction
        return HStack(spacing: 14) {
            Group {
                if let item { CoverArt(item: item) } else { GeneratedCover(title: download.name ?? "") }
            }
            .frame(width: 62, height: 93)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(download.name ?? item?.name ?? download.id)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let fraction, state == .downloading || state == .paused {
                        Text(SunlightFormat.percent(fraction)).font(.system(size: 14, weight: .bold)).monospacedDigit()
                    }
                }
                if let fraction, state == .downloading || state == .paused {
                    ProgressBar(fraction: fraction, dimmed: state == .paused)
                } else {
                    TimelineView(.animation(minimumInterval: 0.05)) { context in
                        IndeterminateBar(phase: context.date.timeIntervalSinceReferenceDate)
                    }
                }
                Text(detail(download))
                    .font(.system(size: 12.5))
                    .foregroundStyle(SunlightDownloads.hint(download) != nil || companion.prompt(for: download.key) != nil
                                     || companion.attention.needsAttention(download.key) ? Theme.attention : Theme.textDim)
                    .monospacedDigit()
                    .lineLimit(2)
            }
        }
        .padding(12)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: focused ? 0.18 : 0.08, border: focused ? 0.4 : 0.18)
        .focusRing(focused, corner: 22, scale: 1.02)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func detail(_ download: SunlightDownload) -> String {
        if let prompt = companion.prompt(for: download.key) { return companion.promptButtonTitle(prompt) }
        if let hint = SunlightDownloads.hint(download) { return hint }
        if companion.attention.needsAttention(download.key) {
            return SunlightDownloads.attentionText(download, installed: companion.installed(download.key))
        }
        // A runtime installed first (Steam Linux Runtime): under its game.
        if let item = companion.item(for: download.key), let dependency = companion.dependencies(for: item).first {
            return SunlightDownloads.dependencyLine(dependency)
        }
        switch download.state ?? .queued {
        case .installRequested: return "En attente de Steam sur \(pcName)…"
        case .queued: return "En file d'attente"
        case .paused: return "En pause" + (SunlightFormat.progressLine(download.progress).map { " · \($0)" } ?? "")
        case .uninstalling: return SunlightDownloads.removalWord(installed: companion.installed(download.key)) + "…"
        default: return SunlightFormat.progressLine(download.progress) ?? "Téléchargement…"
        }
    }

    private func libraryRow(_ library: SunlightLibrary, last: Bool) -> some View {
        let name = library.label ?? library.path.split(separator: "/").last.map(String.init) ?? library.path
        let used: Double? = {
            guard let total = library.totalBytes, total > 0, let free = library.freeBytes else { return nil }
            return 1 - Double(free) / Double(total)
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name).font(.system(size: 15))
                Spacer()
                if let free = library.freeBytes, let total = library.totalBytes, total > 0 {
                    Text("\(SunlightFormat.bytes(free)) libres sur \(SunlightFormat.bytes(total))")
                        .font(.system(size: 13)).foregroundStyle(Theme.textDim).monospacedDigit()
                }
            }
            if let used = library.usedBytes, used > 0 {
                Text("\(library.games.map { "\($0) jeux · " } ?? "")\(SunlightFormat.bytes(used)) de jeux")
                    .font(.system(size: 12)).foregroundStyle(Theme.textDim).monospacedDigit()
            }
            // Nearly full disks in red: an install may not fit.
            if let used { ProgressBar(fraction: used, height: 5, color: used > 0.9 ? Theme.offline : Color.white.opacity(0.75)) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
        }
    }

    private func open(_ download: SunlightDownload) {
        // Waiting for "where to install": the question first.
        if let prompt = companion.prompt(for: download.key) {
            companion.reopenPrompt(prompt.id)
            return
        }
        guard let item = companion.item(for: download.key) else { return }
        router.push(.game(hostID: item.hostID, appID: item.id))
    }

    private func act(_ notice: SunlightNotice) {
        guard let item = companion.act(on: notice) else { return }
        router.push(.game(hostID: item.hostID, appID: item.id))
    }

    private func handle(_ button: PadButton) {
        guard hasFocus else { return }
        switch button {
        case .up: focus = max(focus - 1, 0)
        case .down: focus = step(focus, by: 1, count: downloads.count)
        case .a: if downloads.indices.contains(focus) { open(downloads[focus]) }
        default: break
        }
    }
}
