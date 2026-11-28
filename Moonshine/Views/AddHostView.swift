//
//  AddHostView.swift
//  Moonshine
//
//  Add a PC by address, typed with the system keyboard.
//

import SwiftUI

struct AddHostView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @SwiftUI.State private var address = ""
    @SwiftUI.State private var searching = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Ajouter un PC", subtitle: "Adresse IP ou nom du PC qui fait tourner Sunshine", back: router.pop)
                TextField("", text: $address, prompt: Text("192.168.1.20").foregroundStyle(Theme.textDim))
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: Theme.corner)
                        .strokeBorder(Theme.accent.opacity(fieldFocused ? 1 : 0.5), lineWidth: 1.5))
                if searching {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text("Recherche du PC…").foregroundStyle(Theme.textDim)
                    }
                }
                Button(action: submit) {
                    Text("Ajouter")
                        .font(.headline)
                        .foregroundStyle(canSubmit ? Theme.background : Theme.textDim)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                            .fill(canSubmit ? Theme.accent : Theme.surface))
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
                Spacer(minLength: 0)
                HStack { Spacer(); HintBar(hints: [("A", "Saisir"), ("☰", "Ajouter"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onAppear { fieldFocused = true }
        .onPad(.addHost, perform: handle)
    }

    private var canSubmit: Bool {
        !address.trimmingCharacters(in: .whitespaces).isEmpty && !searching
    }

    private func submit() {
        guard canSubmit else { return }
        searching = true
        fieldFocused = false
        store.addHost(address: address.trimmingCharacters(in: .whitespaces)) { ok in
            searching = false
            if ok { router.reset() }
        }
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .a: fieldFocused = true
        case .menu: submit()
        case .b:
            if fieldFocused { fieldFocused = false } else { router.pop() }
        default: break
        }
    }
}
