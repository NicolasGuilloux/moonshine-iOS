//
//  SunlightFormat.swift
//  Moonshine
//
//  Sizes, speeds, remaining times and play time, in French like the rest
//  of the interface.
//

import Foundation

enum SunlightFormat {
    private static let number: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 1
        f.minimumFractionDigits = 0
        return f
    }()

    /// "512 Mo", "2,1 Go" (powers of 1000, like the system).
    static func bytes(_ value: Int64) -> String {
        let units = ["o", "Ko", "Mo", "Go", "To"]
        var v = Double(max(value, 0))
        var unit = 0
        while v >= 1000 && unit < units.count - 1 {
            v /= 1000
            unit += 1
        }
        number.maximumFractionDigits = (unit >= 3 && v < 100) ? 1 : 0
        let text = number.string(from: NSNumber(value: v)) ?? "\(Int(v))"
        return "\(text) \(units[unit])"
    }

    /// Where a game is, for people: Sunlight's label of its library
    /// (`library_label`: "Switch", "Games"), else the folder's name; an
    /// installed game without a library shows its platform ("Nintendo
    /// Switch"), else its provider.
    static func location(_ game: SunlightGame, providerName: String?) -> String? {
        if let label = game.libraryLabel?.trimmingCharacters(in: .whitespaces), !label.isEmpty { return label }
        if let library = game.library, !library.isEmpty {
            return library.split(separator: "/").last.map(String.init) ?? library
        }
        guard game.isInstalled else { return nil }
        if let platform = game.platformName, !platform.isEmpty { return platform }
        return game.platform?.uppercased() ?? providerName
    }

    /// A game's size: on disk, else the download's total, else for a game
    /// not installed Sunlight's estimate (`install_size`), "≈ 1,1 Go".
    static func size(_ game: SunlightGame, downloadTotal: Int64?) -> String? {
        if let size = game.sizeOnDisk, size > 0 { return bytes(size) }
        if let total = downloadTotal, total > 0 { return bytes(total) }
        if !game.isInstalled, let estimate = game.installSize, estimate > 0 { return "≈ " + bytes(estimate) }
        return nil
    }

    /// A game without a last session date: never played, or played before
    /// Steam kept dates (a play time without `last_played`).
    static func noLastSession(playtimeMinutes: Int64?) -> String {
        (playtimeMinutes ?? 0) > 0 ? "Date inconnue" : "Jamais lancé"
    }

    /// "31,5 Mo/s".
    static func speed(_ bytesPerSecond: Double) -> String {
        let units = ["o/s", "Ko/s", "Mo/s", "Go/s"]
        var v = max(bytesPerSecond, 0)
        var unit = 0
        while v >= 1000 && unit < units.count - 1 {
            v /= 1000
            unit += 1
        }
        number.maximumFractionDigits = v < 100 ? 1 : 0
        let text = number.string(from: NSNumber(value: v)) ?? "\(Int(v))"
        return "\(text) \(units[unit])"
    }

    /// "45 s", "3 min", "1 h 05".
    static func duration(_ seconds: Int64) -> String {
        let s = max(seconds, 0)
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\((s + 30) / 60) min" }
        let h = s / 3600, m = (s % 3600) / 60
        return m == 0 ? "\(h) h" : String(format: "%d h %02d", Int(h), Int(m))
    }

    /// Play time: "45 min", "12 h", "1 234 h".
    static func playtime(minutes: Int64) -> String {
        if minutes < 60 { return "\(max(minutes, 0)) min" }
        let hours = Double(minutes) / 60
        number.maximumFractionDigits = hours < 10 ? 1 : 0
        return "\(number.string(from: NSNumber(value: hours)) ?? "\(Int(hours))") h"
    }

    /// "2,1 Go sur 10,5 Go · 31,5 Mo/s · 3 min restantes"
    static func progressLine(_ progress: SunlightProgress?) -> String? {
        guard let progress else { return nil }
        var parts: [String] = []
        if let done = progress.bytesDownloaded, let total = progress.bytesTotal, total > 0 {
            parts.append("\(bytes(done)) sur \(bytes(total))")
        }
        if let bps = progress.speedBps, bps > 0 { parts.append(speed(bps)) }
        if let eta = progress.etaSeconds, eta > 0 { parts.append("\(duration(eta)) restantes") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "50 %"
    static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded(.down))) %"
    }
}

// MARK: - Game ready detection

extension SunlightFormat {
    /// The launch screen's last step once Sunlight saw the game: from the
    /// probe that matched (or the ready reason), e.g. "Fenêtre plein écran
    /// détectée", "Écran du jeu reconnu (0,99 / 0,90)".
    static func readyTitle(reason: String?, detection: SunlightReadyDetection?) -> String {
        let probe = detection?.matchedProbe(reason: reason)
        switch probe?.type ?? reason {
        case "fullscreen": return "Fenêtre plein écran détectée"
        case "window": return "Fenêtre du jeu détectée"
        case "image":
            guard let score = probe?.score ?? probe?.bestScore else { return "Écran du jeu reconnu" }
            return "Écran du jeu reconnu (\(scoreText(score, threshold: probe?.threshold)))"
        case "log": return "Signal du jeu détecté (journal)"
        case "command": return "Signal du jeu détecté (commande)"
        case "immediate": return "Écran prêt"
        default: return "Jeu détecté"
        }
    }

    /// Why Sunlight did not see the game (`timeout`): each probe it ran,
    /// e.g. "Plein écran : aucune fenêtre · Image : meilleur score 0,62 / 0,90".
    /// nil without details.
    static func notReadyDetails(_ detection: SunlightReadyDetection?) -> String? {
        guard let detection else { return nil }
        var parts = detection.probes.map(probeSummary)
        if let error = detection.error, !error.isEmpty, !detection.probes.contains(where: { $0.error == error }) {
            parts.append(error)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func probeName(_ type: String) -> String {
        switch type {
        case "fullscreen": return "Plein écran"
        case "window": return "Fenêtre"
        case "image": return "Image"
        case "log": return "Journal"
        case "command": return "Commande"
        default: return type.prefix(1).uppercased() + type.dropFirst()
        }
    }

    static func probeSummary(_ probe: SunlightReadyDetection.Probe) -> String {
        let name = probeName(probe.type)
        if let error = probe.error, !error.isEmpty { return "\(name) : \(error)" }
        switch probe.type {
        case "image":
            guard let best = probe.bestScore ?? probe.score else { return "\(name) : aucune capture" }
            return "\(name) : meilleur score \(scoreText(best, threshold: probe.threshold))"
        case "fullscreen", "window":
            switch probe.state {
            case "none"?, nil: return "\(name) : aucune fenêtre"
            case "shown"?: return probe.type == "fullscreen" ? "\(name) : fenêtre pas en plein écran" : "\(name) : fenêtre visible"
            default: return "\(name) : \(probe.state ?? "")"
            }
        case "log": return "\(name) : ligne attendue absente"
        case "command": return "\(name) : pas de signal"
        default: return "\(name) : rien vu"
        }
    }

    /// "0,62 / 0,90", or "0,62" without a threshold.
    static func scoreText(_ score: Double, threshold: Double?) -> String {
        func two(_ value: Double) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }
        guard let threshold, threshold > 0 else { return two(score) }
        return "\(two(score)) / \(two(threshold))"
    }
}
