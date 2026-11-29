//
//  SunshineSettingsView.swift
//  Moonshine
//
//  What Moonshine needs when the PC only has Sunshine: the SteamGridDB API
//  key for covers, heroes and logos, typed with the system keyboard or
//  pasted (copied from the SteamGridDB site on the phone). Greyed out while
//  the selected PC's Sunlight is connected: it serves the artwork itself.
//

import SwiftUI

struct SunshineSettingsView: View {
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var companion: CompanionStore
    @EnvironmentObject private var router: Router

    @SwiftUI.State private var key = ""
    @SwiftUI.State private var checking = false
    @SwiftUI.State private var result: Bool?
    @FocusState private var fieldFocused: Bool

    private let text = SunshineSettingsText()

    /// Sunlight serves the artwork for the selected PC.
    private var managed: Bool {
        guard let hostID = store.selectedHostID else { return false }
        return companion.servesArtwork(hostID: hostID)
    }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: text.title, subtitle: text.subtitle, back: router.pop)
                    if managed {
                        Label(text.managedBySunlight, systemImage: "sun.max.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.text)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.accent.opacity(0.18)))
                    }
                    steamGridDB
                        .disabled(managed)
                        .opacity(managed ? 0.45 : 1)
                        .accessibilityHint(managed ? text.managedBySunlight : "")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { key = artwork.apiKey }
        .onChange(of: managed) { _, now in if now { fieldFocused = false } }
        .onPad(.sunshine, perform: handle)
    }

    private var steamGridDB: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(text.artworkSection)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(text.intro)
                .font(.callout)
                .foregroundStyle(Theme.textDim)
            TextField("", text: $key, prompt: Text(text.keyPlaceholder).foregroundStyle(Theme.textDim))
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit(save)
                .onChange(of: key) { _, _ in result = nil }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(borderColor, lineWidth: 1.5))
            status
            HStack(spacing: 10) {
                actionButton(text.paste, symbol: "doc.on.clipboard", primary: false, action: paste)
                actionButton(text.save, symbol: "checkmark", primary: true, action: save)
            }
            HStack {
                Text(text.imagesLabel).foregroundStyle(Theme.textDim)
                Spacer()
                Text(artwork.isEnabled ? text.imagesOn : text.imagesOff).foregroundStyle(Theme.text)
            }
            .font(.callout)
            .padding(.top, 4)
        }
    }

    private func actionButton(_ title: String, symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(primary ? Theme.background : Theme.text)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(primary ? Theme.accent : Theme.surface))
        }
        .buttonStyle(.plain)
        .disabled(checking)
    }

    private var borderColor: Color {
        switch result {
        case .some(true): return Theme.online
        case .some(false): return Theme.offline
        case .none: return Theme.accent.opacity(fieldFocused ? 1 : 0.5)
        }
    }

    @ViewBuilder
    private var status: some View {
        if checking {
            HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text(text.checking).foregroundStyle(Theme.textDim) }
        } else if result == true {
            Label(text.keyAccepted, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.online)
        } else if result == false {
            Label(text.keyRefused, systemImage: "xmark.octagon.fill").foregroundStyle(Theme.offline)
        }
    }

    private func paste() {
        let clipboard = UIPasteboard.general.string ?? ""
        let cleaned = clipboard.lowercased().filter { $0.isHexDigit }
        if cleaned.isEmpty {
            store.show(text.noKeyInClipboard, error: true)
        } else {
            key = String(cleaned.prefix(64))
        }
    }

    private func save() {
        guard !checking, !managed else { return }
        fieldFocused = false
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            artwork.apiKey = ""
            store.show(text.disabledToast)
            router.pop()
            return
        }
        checking = true
        artwork.test(key: key) { ok in
            checking = false
            result = ok
            if ok {
                artwork.apiKey = key
                store.show(text.enabledToast)
            }
        }
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .b:
            if fieldFocused { fieldFocused = false } else { router.pop() }
        case _ where managed:
            break
        case .a: fieldFocused = true
        case .y: paste()
        case .menu: save()
        default: break
        }
    }
}
