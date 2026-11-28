//
//  SettingsView.swift
//  Moonshine
//

import SwiftUI

private enum Setting: CaseIterable {
    case bitrate, artwork, resolution, framerate, codec, hdr, audio, audioOnPC, optimize, multiController, swapAB, framePacing, stats, about

    /// Settings picked from a dropdown list.
    var isChoice: Bool { [.resolution, .framerate, .codec, .audio].contains(self) }
}

struct SettingsView: View {
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore

    @SwiftUI.State private var focus = 0

    // The default bitrate and the SteamGridDB key live in the Options tab.
    private let rows = Setting.allCases.filter { $0 != .bitrate && $0 != .artwork }
    private let framerates = [30, 60, 90, 120]
    private let codecs: [(UInt32, String)] = [(0, "Auto"), (1, "H.264"), (2, "HEVC"), (3, "AV1")]
    private let audios: [(Int, String)] = [(2, "Stéréo"), (6, "5.1"), (8, "7.1")]

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Qualité du stream", subtitle: "Appliquée au prochain lancement", back: router.pop)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, setting in
                                if setting.isChoice {
                                    row(setting, focused: focus == index)
                                        .id(index)
                                } else {
                                    row(setting, focused: focus == index)
                                        .id(index)
                                        .onTapGesture { focus = index; activate(setting) }
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
                HStack { Spacer(); HintBar(hints: [("◀▶", "Changer"), ("A", "Valider"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onPad(.settings, perform: handle)
    }

    @ViewBuilder
    private func row(_ setting: Setting, focused: Bool) -> some View {
        switch setting {
        case .bitrate:
            MenuRow(symbol: "speedometer", title: "Débit par défaut", subtitle: BitrateFormat.label(prefs.bitrateKbps), focused: focused) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
            }
        case .artwork:
            MenuRow(symbol: "photo.stack.fill", title: "Jaquettes SteamGridDB",
                    subtitle: artwork.isEnabled ? "Activées" : "Ajoute une clé d'API gratuite", focused: focused) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
            }
        case .resolution:
            Dropdown(symbol: "rectangle.on.rectangle", title: "Résolution", focused: focused,
                     value: prefs.resolutionLabel,
                     options: Resolution.choices.map { ($0.label, [$0.width, $0.height]) },
                     selection: Binding(get: { [prefs.width, prefs.height] },
                                        set: { prefs.width = $0[0]; prefs.height = $0[1]; prefs.save() }))
        case .framerate:
            Dropdown(symbol: "film.stack", title: "Images par seconde",
                     subtitle: prefs.framerate > UIScreen.main.maximumFramesPerSecond ? "Limité à \(UIScreen.main.maximumFramesPerSecond) par cet écran" : nil,
                     focused: focused, value: "\(prefs.framerate)",
                     options: framerates.map { ("\($0) i/s", $0) },
                     selection: Binding(get: { prefs.framerate }, set: { prefs.framerate = $0; prefs.save() }))
        case .codec:
            Dropdown(symbol: "cpu", title: "Codec vidéo", subtitle: "HEVC ou AV1 : meilleure image à débit égal",
                     focused: focused, value: codecs.first { $0.0 == prefs.codec }?.1 ?? "Auto",
                     options: codecs.map { ($0.1, $0.0) },
                     selection: Binding(get: { prefs.codec }, set: { prefs.codec = $0; prefs.save() }))
        case .hdr:
            toggleRow("sun.max.fill", "HDR", "Si l'écran et le jeu le gèrent", prefs.hdr, focused)
        case .audio:
            Dropdown(symbol: "speaker.wave.2.fill", title: "Son", focused: focused,
                     value: audios.first { $0.0 == prefs.audioChannels }?.1 ?? "Stéréo",
                     options: audios.map { ($0.1, $0.0) },
                     selection: Binding(get: { prefs.audioChannels }, set: { prefs.audioChannels = $0; prefs.save() }))
        case .audioOnPC:
            toggleRow("hifispeaker.fill", "Garder le son sur le PC", nil, prefs.audioOnPC, focused)
        case .optimize:
            toggleRow("wand.and.stars", "Optimiser les réglages des jeux", "Adapte la résolution du jeu au stream", prefs.optimizeGames, focused)
        case .multiController:
            toggleRow("gamecontroller.fill", "Plusieurs manettes", "Sinon, une seule manette est transmise", prefs.multiController, focused)
        case .swapAB:
            toggleRow("arrow.left.arrow.right", "Inverser A/B et X/Y", "Pour les manettes Nintendo", prefs.swapABXY, focused)
        case .framePacing:
            toggleRow("metronome.fill", "Fluidité (frame pacing)", "Plus régulier, un peu plus de latence", prefs.framePacing, focused)
        case .stats:
            toggleRow("chart.bar.fill", "Statistiques en jeu", "Latence, images perdues, débit", prefs.statsOverlay, focused)
        case .about:
            MenuRow(symbol: "moon.stars.fill", title: "Moonshine",
                    subtitle: "Basé sur Moonlight (GPLv3). Compatible Sunshine.", focused: focused)
        }
    }

    private func toggleRow(_ symbol: String, _ title: String, _ subtitle: String?, _ on: Bool, _ focused: Bool) -> some View {
        MenuRow(symbol: symbol, title: title, subtitle: subtitle, focused: focused) { ToggleBadge(on: on) }
    }

    private func activate(_ setting: Setting) {
        if setting == .bitrate { router.push(.bitrate(hostID: nil, appID: nil)); return }
        if setting == .artwork { router.push(.artwork); return }
        change(setting, by: 1, wrap: true)
    }

    private func cycle<T: Equatable>(_ list: [T], _ current: T, by delta: Int, wrap: Bool) -> T {
        let index = list.firstIndex(of: current) ?? 0
        var next = index + delta
        if wrap { next = (next + list.count) % list.count } else { next = min(max(next, 0), list.count - 1) }
        return list[next]
    }

    private func change(_ setting: Setting, by delta: Int, wrap: Bool = false) {
        switch setting {
        case .bitrate:
            let presets = BitratePreset.all.map(\.kbps).sorted()
            prefs.bitrateKbps = cycle(presets, presets.min { abs($0 - prefs.bitrateKbps) < abs($1 - prefs.bitrateKbps) }!, by: delta, wrap: false)
        case .resolution:
            let list = Resolution.choices.map { [$0.width, $0.height] }
            let next = cycle(list, [prefs.width, prefs.height], by: delta, wrap: wrap)
            prefs.width = next[0]; prefs.height = next[1]
        case .framerate: prefs.framerate = cycle(framerates, prefs.framerate, by: delta, wrap: wrap)
        case .codec: prefs.codec = cycle(codecs.map(\.0), prefs.codec, by: delta, wrap: wrap)
        case .audio: prefs.audioChannels = cycle(audios.map(\.0), prefs.audioChannels, by: delta, wrap: wrap)
        case .hdr: prefs.hdr.toggle()
        case .audioOnPC: prefs.audioOnPC.toggle()
        case .optimize: prefs.optimizeGames.toggle()
        case .multiController: prefs.multiController.toggle()
        case .swapAB: prefs.swapABXY.toggle()
        case .framePacing: prefs.framePacing.toggle()
        case .stats: prefs.statsOverlay.toggle()
        case .about, .artwork: return
        }
        prefs.save()
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .up: focus = step(focus, by: -1, count: rows.count)
        case .down: focus = step(focus, by: 1, count: rows.count)
        case .left: change(rows[focus], by: -1)
        case .right: change(rows[focus], by: 1)
        case .a: activate(rows[focus])
        case .b, .menu: router.pop()
        default: break
        }
    }
}

/// A setting row that opens a native dropdown of its choices on tap.
/// With a controller, left and right still step through the choices.
private struct Dropdown<Value: Hashable>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    let focused: Bool
    let value: String
    let options: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.1) { option in
                    Text(option.0).tag(option.1)
                }
            }
        } label: {
            MenuRow(symbol: symbol, title: title, subtitle: subtitle, focused: focused) {
                HStack(spacing: 6) {
                    Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(focused ? Theme.accent : Theme.textDim)
            }
            .multilineTextAlignment(.leading)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
    }
}
