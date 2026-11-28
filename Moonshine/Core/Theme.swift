//
//  Theme.swift
//  Moonshine
//

import SwiftUI

enum Theme {
    /// #08080f, the night ground of every screen.
    static let background = Color(red: 0.031, green: 0.031, blue: 0.059)
    static let surface = Color.white.opacity(0.08)
    static let surfaceHigh = Color.white.opacity(0.16)
    /// Primary actions are white pills with dark text; focus is white too.
    static let accent = Color.white.opacity(0.95)
    static let accentSoft = Color.white.opacity(0.14)
    static let onAccent = Color(red: 0.043, green: 0.043, blue: 0.078)
    /// Teal for progress, badges and "on" states.
    static let teal = Color(red: 0.176, green: 0.831, blue: 0.749)
    static let tealLight = Color(red: 0.655, green: 0.953, blue: 0.816)
    static let text = Color.white
    static let textDim = Color.white.opacity(0.65)
    static let online = Color(red: 0.204, green: 0.827, blue: 0.6)
    static let offline = Color(red: 0.973, green: 0.443, blue: 0.443)
    static let stroke = Color.white.opacity(0.2)

    static let corner: CGFloat = 20
    static let focusSpring = Animation.spring(response: 0.28, dampingFraction: 0.72)
}

/// Frosted glass: blurred material, a light tint, a hairline border.
struct Glass<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Double = 0.10
    var border: Double = 0.22

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color.white.opacity(tint))
                }
                .environment(\.colorScheme, .dark)
            }
            .overlay(shape.strokeBorder(Color.white.opacity(border), lineWidth: 1))
    }
}

extension View {
    func glass<S: InsettableShape>(_ shape: S, tint: Double = 0.10, border: Double = 0.22) -> some View {
        modifier(Glass(shape: shape, tint: tint, border: border))
    }

    /// A feature the design shows that Moonshine cannot do yet: visible,
    /// greyed out and inert.
    func comingSoon(_ soon: Bool = true) -> some View {
        self
            .opacity(soon ? 0.38 : 1)
            .allowsHitTesting(!soon)
            .accessibilityHint(soon ? Text("Bientôt disponible") : Text(""))
    }
}

struct FocusRing: ViewModifier {
    let focused: Bool
    var corner: CGFloat = Theme.corner
    var scale: CGFloat = 1.06

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: focused ? 3 : 0)
            )
            .shadow(color: focused ? Theme.accent.opacity(0.45) : .black.opacity(0.35),
                    radius: focused ? 18 : 8, y: focused ? 8 : 4)
            .scaleEffect(focused ? scale : 1)
            .animation(Theme.focusSpring, value: focused)
    }
}

extension View {
    func focusRing(_ focused: Bool, corner: CGFloat = Theme.corner, scale: CGFloat = 1.06) -> some View {
        modifier(FocusRing(focused: focused, corner: corner, scale: scale))
    }
}

/// Button glyphs shown in the hint bar.
struct PadGlyph: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .heavy, design: .rounded))
            .foregroundStyle(Theme.onAccent)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, label.count > 1 ? 5 : 0)
            .background(Capsule().fill(Color.white.opacity(0.9)))
    }
}

struct HintBar: View {
    let hints: [(String, String)]
    @ObservedObject private var pad = Gamepad.shared

    var body: some View {
        if pad.isConnected {
            // The bar never grows past the width it is offered: a bar wider
            // than the screen widens the whole screen's layout past its edges.
            // Fall back to a tighter bar, then to the buttons alone.
            ViewThatFits(in: .horizontal) {
                bar(spacing: 14, padding: 18, font: .footnote, labels: true)
                bar(spacing: 9, padding: 12, font: .caption, labels: true)
                bar(spacing: 6, padding: 10, font: .caption2, labels: true)
                bar(spacing: 9, padding: 12, font: .caption, labels: false)
            }
        }
    }

    private func bar(spacing: CGFloat, padding: CGFloat, font: Font, labels: Bool) -> some View {
        HStack(spacing: spacing) {
            ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                HStack(spacing: 5) {
                    PadGlyph(label: hint.0).fixedSize()
                    if labels {
                        Text(hint.1).font(font.weight(.semibold)).foregroundStyle(Theme.textDim)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, padding)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }
}
