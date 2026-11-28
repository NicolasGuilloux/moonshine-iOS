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
