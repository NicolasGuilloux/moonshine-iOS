//
//  ArtworkSettingsView.swift
//  Moonshine
//
//  Enter the SteamGridDB API key with the system keyboard, or paste it
//  (copied from the SteamGridDB site on the phone).
//

import SwiftUI

struct ArtworkSettingsView: View {
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @SwiftUI.State private var key = ""
    @SwiftUI.State private var checking = false
    @SwiftUI.State private var result: Bool?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "Jaquettes", subtitle: "SteamGridDB", back: router.pop)
                    Text("Moonshine peut afficher les jaquettes, fonds et logos de SteamGridDB. Crée un compte gratuit sur steamgriddb.com, puis copie ta clé d'API depuis Préférences › API, et colle-la ici.")
                        .font(.callout)
                        .foregroundStyle(Theme.textDim)
                    TextField("", text: $key, prompt: Text("Clé d'API").foregroundStyle(Theme.textDim))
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
                        actionButton("Coller", symbol: "doc.on.clipboard", primary: false, action: paste)
                        actionButton("Enregistrer", symbol: "checkmark", primary: true, action: save)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                HStack { Spacer(); HintBar(hints: [("A", "Saisir"), ("Y", "Coller"), ("☰", "Enregistrer"), ("B", "Retour")]); Spacer() }
                    .padding(.bottom, 8)
            }
        }
        .onAppear { key = artwork.apiKey }
        .onPad(.artwork, perform: handle)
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
            HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text("Vérification de la clé…").foregroundStyle(Theme.textDim) }
        } else if result == true {
            Label("Clé valide, les jaquettes arrivent", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.online)
        } else if result == false {
            Label("Clé refusée par SteamGridDB", systemImage: "xmark.octagon.fill").foregroundStyle(Theme.offline)
        }
    }

    private func paste() {
        let text = UIPasteboard.general.string ?? ""
        let cleaned = text.lowercased().filter { $0.isHexDigit }
        if cleaned.isEmpty {
            store.show("Le presse-papiers ne contient pas de clé", error: true)
        } else {
            key = String(cleaned.prefix(64))
        }
    }

    private func save() {
        guard !checking else { return }
        fieldFocused = false
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            artwork.apiKey = ""
            store.show("Jaquettes SteamGridDB désactivées")
            router.pop()
            return
        }
        checking = true
        artwork.test(key: key) { ok in
            checking = false
            result = ok
            if ok {
                artwork.apiKey = key
                store.show("Jaquettes SteamGridDB activées")
            }
        }
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .a: fieldFocused = true
        case .y: paste()
        case .menu: save()
        case .b:
            if fieldFocused { fieldFocused = false } else { router.pop() }
        default: break
        }
    }
}
