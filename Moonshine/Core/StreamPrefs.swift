//
//  StreamPrefs.swift
//  Moonshine
//
//  Stream settings, stored in Moonlight's own database, plus bitrate
//  presets and per-game bitrates.
//

import SwiftUI

struct BitratePreset: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let symbol: String
    let kbps: Int

    static let all: [BitratePreset] = [
        BitratePreset(id: "ethernet", name: "Câble", detail: "Qualité maximale", symbol: "cable.connector", kbps: 80_000),
        BitratePreset(id: "wifi6", name: "Wi-Fi rapide", detail: "Wi-Fi 6, près de la box", symbol: "wifi", kbps: 50_000),
        BitratePreset(id: "wifi", name: "Wi-Fi", detail: "Le bon compromis", symbol: "wifi", kbps: 30_000),
        BitratePreset(id: "weak", name: "Wi-Fi faible", detail: "Loin de la box, autre pièce", symbol: "wifi.exclamationmark", kbps: 15_000),
        BitratePreset(id: "mobile", name: "Mobile", detail: "4G, 5G, partage de connexion", symbol: "antenna.radiowaves.left.and.right", kbps: 8_000),
    ]

    static func matching(_ kbps: Int) -> BitratePreset? {
        all.first { $0.kbps == kbps }
    }
}

enum BitrateFormat {
    static func mbps(_ kbps: Int) -> String {
        let value = Double(kbps) / 1000
        return value.rounded() == value ? "\(Int(value)) Mb/s" : String(format: "%.1f Mb/s", value)
    }

    static func label(_ kbps: Int) -> String {
        if let preset = BitratePreset.matching(kbps) { return "\(preset.name) · \(mbps(kbps))" }
        return "Personnalisé · \(mbps(kbps))"
    }
}

struct Resolution: Hashable {
    let width: Int
    let height: Int
    let label: String

    static let all: [Resolution] = [
        Resolution(width: 1280, height: 720, label: "720p"),
        Resolution(width: 1920, height: 1080, label: "1080p"),
        Resolution(width: 2560, height: 1440, label: "1440p"),
        Resolution(width: 3840, height: 2160, label: "4K"),
    ]

    /// The device screen, landscape, in pixels.
    static var native: Resolution {
        let bounds = UIScreen.main.nativeBounds
        let w = Int(max(bounds.width, bounds.height)), h = Int(min(bounds.width, bounds.height))
        return Resolution(width: w & ~1, height: h & ~1, label: "Écran (\(w & ~1)×\(h & ~1))")
    }

    static var choices: [Resolution] { all + [native] }
}

final class StreamPrefs: ObservableObject {
    @Published var bitrateKbps = 20_000
    @Published var framerate = 60
    @Published var width = 1920
    @Published var height = 1080
    @Published var audioChannels = 2
    @Published var codec: UInt32 = 0
    @Published var hdr = false
    @Published var framePacing = false
    @Published var multiController = true
    @Published var swapABXY = false
    @Published var audioOnPC = false
    @Published var optimizeGames = true
    @Published var statsOverlay = false

    // Kept as they are: touch-only options of Moonlight.
    private var onscreenControls = 0
    private var btMouseSupport = false
    private var absoluteTouchMode = false

    private let defaults = UserDefaults.standard

    init() { load() }

    func load() {
        let s = DataManager().getSettings()!
        bitrateKbps = s.bitrate.intValue
        framerate = s.framerate.intValue
        width = s.width.intValue
        height = s.height.intValue
        audioChannels = s.audioConfig.intValue
        codec = MSStreamConfigFactory.preferredCodec(of: s)
        hdr = s.enableHdr
        framePacing = s.useFramePacing
        multiController = s.multiController
        swapABXY = s.swapABXYButtons
        audioOnPC = s.playAudioOnPC
        optimizeGames = s.optimizeGames
        statsOverlay = s.statsOverlay
        onscreenControls = s.onscreenControls.intValue
        btMouseSupport = s.btMouseSupport
        absoluteTouchMode = s.absoluteTouchMode
    }

    func save() {
        DataManager().saveSettings(
            withBitrate: bitrateKbps, framerate: framerate, height: height, width: width,
            audioConfig: audioChannels, onscreenControls: onscreenControls,
            optimizeGames: optimizeGames, multiController: multiController,
            swapABXYButtons: swapABXY, audioOnPC: audioOnPC, preferredCodec: codec,
            useFramePacing: framePacing, enableHdr: hdr, btMouseSupport: btMouseSupport,
            absoluteTouchMode: absoluteTouchMode, statsOverlay: statsOverlay)
    }

    var resolutionLabel: String {
        Resolution.choices.first { $0.width == width && $0.height == height }?.label ?? "\(width)×\(height)"
    }

    // MARK: Per-game bitrate

    private func key(_ hostID: String, _ appID: String) -> String { "ms.bitrate.\(hostID).\(appID)" }

    /// The bitrate chosen for this game, or nil to follow the default.
    func gameBitrate(hostID: String, appID: String) -> Int? {
        let v = defaults.integer(forKey: key(hostID, appID))
        return v > 0 ? v : nil
    }

    func setGameBitrate(_ kbps: Int?, hostID: String, appID: String) {
        objectWillChange.send()
        if let kbps { defaults.set(kbps, forKey: key(hostID, appID)) }
        else { defaults.removeObject(forKey: key(hostID, appID)) }
    }

    func effectiveBitrate(hostID: String, appID: String) -> Int {
        gameBitrate(hostID: hostID, appID: appID) ?? bitrateKbps
    }
}
