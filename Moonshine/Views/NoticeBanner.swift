//
//  NoticeBanner.swift
//  Moonshine
//
//  What the PC waits on, on Accueil, Téléchargements and the game pages:
//  a store client waiting for a click (install.attention, in any state:
//  an install, a cancel, an uninstall), a question of the provider, or a
//  wait the server explains (the download's hint, e.g. Steam removes the
//  game once the stream ends). It stays until the download moves on.
//

import SwiftUI

extension Theme {
    /// Amber: the PC (or Sunlight) waits on the user.
    static let attention = Color(red: 1, green: 0.85, blue: 0.5)
}

struct NoticeBanner: View {
    let notices: [SunlightNotice]
    /// Rows shown; the others are counted ("+2 autres").
    var limit = 3
    /// Tap on a row: opens the question again, or the game.
    var tap: (SunlightNotice) -> Void = { _ in }

    var body: some View {
        if !notices.isEmpty {
            VStack(spacing: 8) {
                ForEach(notices.prefix(limit)) { notice in
                    Button { tap(notice) } label: { NoticeRow(notice: notice) }
                        .buttonStyle(.plain)
                }
                if notices.count > limit {
                    let more = notices.count - limit
                    Text("+ \(more) \(more > 1 ? "autres" : "autre")")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct NoticeRow: View {
    let notice: SunlightNotice
    var chevron = true

    private var symbol: String {
        switch notice.kind {
        case .attention: return "exclamationmark.triangle.fill"
        case .prompt: return "questionmark.bubble.fill"
        case .waiting: return "hourglass"
        case .sunshine: return "exclamationmark.octagon.fill"
        }
    }

    private var color: Color { notice.isWarning ? Theme.attention : Theme.tealLight }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 24)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(notice.isWarning ? Theme.attention : Theme.text)
                    .lineLimit(1)
                Text(notice.message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(color.opacity(notice.isWarning ? 0.16 : 0.08))
            }
            .environment(\.colorScheme, .dark)
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(color.opacity(notice.isWarning ? 0.55 : 0.25), lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
