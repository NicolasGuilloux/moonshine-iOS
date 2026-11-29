//
//  PromptSheet.swift
//  Moonshine
//
//  A question from a provider of the PC ("prompts"), e.g. where Steam
//  should install a game: title, message, the options with their detail,
//  the recommended one focused, disabled ones greyed with their reason,
//  and Cancel. Fully usable with a controller: up/down, A to choose, B for
//  later (it stays on the game page and the download card).
//

import SwiftUI

struct PromptSheet: View {
    let prompt: SunlightPrompt
    @EnvironmentObject private var companion: CompanionStore
    @ObservedObject private var pad = Gamepad.shared
    @SwiftUI.State private var focus: Int?

    private var text: SunlightPromptText { companion.promptText }
    private var pending: SunlightPromptQueue.Action? { companion.prompts.pending[prompt.id] }
    private var focused: Int { focus ?? prompt.initialRow }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                    .onTapGesture { later() }
                card
                    .frame(maxWidth: 460)
                    .frame(maxHeight: max(geo.size.height - 32, 200))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onReceive(Gamepad.shared.events, perform: handle)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            ViewThatFits(in: .vertical) {
                rows
                ScrollViewReader { proxy in
                    ScrollView { rows }
                        .scrollIndicators(.hidden)
                        .onChange(of: focused) { _, row in withAnimation { proxy.scrollTo(row, anchor: .center) } }
                }
            }
            footer
        }
        .foregroundStyle(Theme.text)
        .padding(20)
        .glass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: 0.12, border: 0.26)
        .shadow(color: .black.opacity(0.55), radius: 45, y: 30)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: prompt.isConfirm ? "questionmark.circle.fill" : "externaldrive.fill")
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.surfaceHigh))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(companion.providerName(prompt.provider) + (prompt.gameName.map { " · \($0)" } ?? ""))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
                Text(prompt.title)
                    .font(.system(size: 20, weight: .bold)).tracking(-0.3)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = prompt.message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(Array(prompt.options.enumerated()), id: \.element.id) { index, option in
                optionRow(option, row: index).id(index)
            }
            if prompt.hasCancelRow {
                cancelRow.id(prompt.options.count)
            }
        }
        .padding(2)
    }

    private func optionRow(_ option: SunlightPromptOption, row: Int) -> some View {
        let isFocused = pad.isConnected && focused == row
        let sending = pending == .answer(option.id)
        return Button { choose(row) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(option.label)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(2)
                            // Paths: keep the end, the part that names the disk.
                            .truncationMode(.middle)
                            .foregroundStyle(option.isEnabled ? Theme.text : Theme.textDim)
                            .opacity(option.isEnabled ? 1 : 0.7)
                        if option.isRecommended && option.isEnabled {
                            Text(text.recommended)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(Theme.teal.opacity(0.25)))
                                .foregroundStyle(Theme.tealLight)
                        }
                    }
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textDim)
                            .opacity(option.isEnabled ? 1 : 0.6)
                    }
                    if !option.isEnabled, let reason = option.disabledReason, !reason.isEmpty {
                        Label(reason, systemImage: "exclamationmark.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.offline)
                    }
                }
                Spacer(minLength: 8)
                if sending {
                    ProgressView().tint(Theme.text)
                } else if isFocused && option.isEnabled {
                    PadGlyph(label: "A")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isFocused ? Theme.surfaceHigh : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isFocused ? Theme.accent : (option.isRecommended && option.isEnabled ? Theme.stroke : .clear),
                              lineWidth: isFocused ? 2 : 1))
            .background(option.isEnabled ? Color.clear : Color.black.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(isFocused ? 1.01 : 1)
            .animation(Theme.focusSpring, value: isFocused)
        }
        .buttonStyle(.plain)
        .disabled(!option.isEnabled || pending != nil)
        .accessibilityLabel([option.label, option.detail, option.isRecommended ? text.recommended : nil,
                             option.isEnabled ? nil : option.disabledReason].compactMap { $0 }.joined(separator: ", "))
    }

    private var cancelRow: some View {
        let row = prompt.options.count
        let isFocused = pad.isConnected && focused == row
        return Button { choose(row) } label: {
            HStack(spacing: 8) {
                if pending == .cancel { ProgressView().tint(Theme.text) }
                Text(text.cancel).font(.system(size: 15, weight: .semibold))
                if isFocused { PadGlyph(label: "A") }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Capsule())
            .glass(Capsule(), tint: isFocused ? 0.22 : 0.10, border: isFocused ? 0.9 : 0.22)
        }
        .buttonStyle(.plain)
        .disabled(pending != nil)
        .padding(.top, 4)
    }

    private var footer: some View {
        HStack {
            if pad.isConnected {
                HStack(spacing: 6) {
                    PadGlyph(label: "A")
                    Text(prompt.isConfirm ? "OK" : text.answerOnPrompt)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textDim)
            }
            Spacer()
            Button(action: later) {
                HStack(spacing: 6) {
                    if pad.isConnected { PadGlyph(label: "B") }
                    Text(text.later)
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textDim)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Actions

    private func choose(_ row: Int) {
        guard pending == nil, prompt.isSelectable(row: row) else { return }
        focus = row
        if row < prompt.options.count {
            companion.answerPrompt(prompt.id, option: prompt.options[row].id)
        } else {
            companion.cancelPrompt(prompt.id)
        }
    }

    private func later() {
        guard pending == nil else { return }
        companion.promptLater(prompt.id)
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .up: focus = prompt.row(after: focused, step: -1)
        case .down: focus = prompt.row(after: focused, step: 1)
        case .a: choose(focused)
        // Leave the press before the screen underneath takes the controller back.
        case .b: DispatchQueue.main.async { later() }
        default: break
        }
    }
}
