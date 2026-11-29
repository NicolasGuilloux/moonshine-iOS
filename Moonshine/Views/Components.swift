//
//  Components.swift
//  Moonshine
//

import SwiftUI

/// The cover of a game: Sunlight's, SteamGridDB's, Sunshine's box art,
/// or a generated one.
struct CoverArt: View {
    let item: GameItem
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore

    init(item: GameItem) { self.item = item }
    init(app: TemporaryApp) { item = GameItem(app: app) }

    var body: some View {
        let _ = (store.artVersion, artwork.version)
        if let image = artwork.image(.grid, for: item, companion: companion) ?? item.app.flatMap({ store.boxArt(for: $0) }) {
            // A filled image reports its filled size: keep it in an overlay so
            // the cover takes the size it is given, whatever the art's shape.
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .clipped()
        } else {
            GeneratedCover(title: item.name.isEmpty ? "?" : item.name)
        }
    }
}

struct GeneratedCover: View {
    let title: String

    var body: some View {
        let hue = Double(title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.45),
                                    Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white.opacity(0.12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .padding(12)
        }
    }
}

/// The blurred art behind a screen.
struct Backdrop: View {
    let image: UIImage?

    var body: some View {
        // The art sits in an overlay: as a ZStack child, a filled image would
        // make the backdrop (and the whole screen) as wide as the scaled art.
        Theme.background
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 70)
                        .saturation(1.5)
                        .opacity(0.55)
                        .transition(.opacity)
                        .id(image)
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: Theme.background.opacity(0.2), location: 0),
                                       .init(color: Theme.background.opacity(0.85), location: 0.7),
                                       .init(color: Theme.background, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: image)
    }
}

/// A chip in a screen header.
struct HeaderChip: View {
    let symbol: String
    let text: String
    let focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(focused ? Theme.background : Theme.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(focused ? Theme.accent : Color.white.opacity(0.1)))
        .scaleEffect(focused ? 1.05 : 1)
        .animation(Theme.focusSpring, value: focused)
    }
}

/// A full-width menu row.
struct MenuRow<Trailing: View>: View {
    let symbol: String?
    let title: String
    var subtitle: String? = nil
    let focused: Bool
    var destructive = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 26)
                    .foregroundStyle(destructive ? Theme.offline : (focused ? Theme.accent : Theme.textDim))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                    .foregroundStyle(destructive ? Theme.offline : Theme.text)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.textDim).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glass(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous),
               tint: focused ? 0.18 : 0.08, border: focused ? 0.4 : 0.18)
        .focusRing(focused, scale: 1.02)
    }
}

extension MenuRow where Trailing == EmptyView {
    init(symbol: String?, title: String, subtitle: String? = nil, focused: Bool, destructive: Bool = false) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, focused: focused, destructive: destructive) { EmptyView() }
    }
}

/// "‹ value ›" shown on rows changed with left and right.
struct ValueStepper: View {
    let value: String
    let focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.left").opacity(focused ? 1 : 0.25)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                .frame(minWidth: 70)
            Image(systemName: "chevron.right").opacity(focused ? 1 : 0.25)
        }
        .foregroundStyle(focused ? Theme.accent : Theme.textDim)
    }
}

struct ToggleBadge: View {
    let on: Bool
    var body: some View {
        Capsule()
            .fill(on ? Theme.teal : Color.white.opacity(0.15))
            .frame(width: 46, height: 28)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white).padding(3)
            }
            .animation(Theme.focusSpring, value: on)
    }
}

/// A screen title with a back button.
struct ScreenHeader: View {
    let title: String
    var subtitle: String? = nil
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            BackButton(action: back)
            if !title.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(Theme.text)
                    if let subtitle {
                        Text(subtitle).font(.subheadline).foregroundStyle(Theme.textDim)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The round frosted back button at the top left of a screen.
struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 44, height: 44)
                .glass(Circle(), tint: 0.12, border: 0.24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Retour")
    }
}

struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(toast.isError ? Theme.offline : Color(red: 0.369, green: 0.918, blue: 0.831))
                .frame(width: 8, height: 8)
            Text(toast.text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: 0.06, border: 0.24)
        .shadow(color: .black.opacity(0.45), radius: 20, y: 16)
        .padding(.horizontal, 16)
    }
}

/// A grouped list on frosted glass: rows separated by hairlines.
struct GlassList<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .glass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: 0.08, border: 0.18)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// One "key ... value" row of a GlassList.
struct GlassListRow: View {
    let title: String
    var value: String = ""
    var chevron = false
    var focused = false
    var last = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 15)).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 14)).foregroundStyle(Theme.textDim)
                .multilineTextAlignment(.trailing).lineLimit(2)
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDim)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .background(focused ? Color.white.opacity(0.14) : .clear)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
        }
        .contentShape(Rectangle())
    }
}

/// Moves a list index with up and down, wrapping off.
func step(_ index: Int, by delta: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return min(max(index + delta, 0), count - 1)
}

extension HostStore {
    /// The wide background of a game: hero art, else its cover.
    func backdrop(for item: GameItem?, artwork: ArtworkStore, companion: CompanionStore) -> UIImage? {
        guard let item else { return nil }
        return artwork.image(.hero, for: item, companion: companion)
            ?? artwork.image(.grid, for: item, companion: companion)
            ?? item.app.flatMap { boxArt(for: $0) }
    }
}

extension ArtworkStore {
    /// Moonshine looks games up on SteamGridDB itself only for PCs that have
    /// just Sunshine: a connected Sunlight serves the artwork (SteamGridDB
    /// is set up on the PC).
    func usesOwnSteamGridDB(for item: GameItem, companion: CompanionStore) -> Bool {
        LibrarySource.usesOwnSteamGridDB(sunlightConnected: companion.servesArtwork(hostID: item.hostID), hasKey: isEnabled)
    }

    /// Sunlight's artwork (its own, or SteamGridDB's found on the PC); for
    /// a PC with just Sunshine, SteamGridDB by name with Moonshine's key.
    func image(_ kind: Kind, for item: GameItem, companion: CompanionStore) -> UIImage? {
        let art = item.remote?.artwork
        let value: String?
        switch kind {
        case .grid: value = art?.portrait
        case .hero: value = art?.hero
        case .logo: value = art?.logo
        }
        if let source = companion.artworkSource(value) {
            if let image = image(at: source.url, fetch: source.fetch) { return image }
            // Still loading: wait for it rather than flash another image.
            if !hasFailed(source.url) { return nil }
        }
        guard usesOwnSteamGridDB(for: item, companion: companion) else { return nil }
        return image(kind, for: item.name)
    }
}

/// Long press on a game: pin it to Home, or hide it from the library.
/// Sunlight keeps both marks for every device of the PC; without Sunlight's
/// marks, no menu.
private struct GameMenu: ViewModifier {
    let item: GameItem
    @EnvironmentObject private var companion: CompanionStore

    func body(content: Content) -> some View {
        if item.remote != nil, companion.supports("marks") {
            let pinned = item.remote?.favorite == true
            let hidden = item.remote?.hidden == true
            content.contextMenu {
                Button { companion.setFavorite(item, !pinned) } label: {
                    Label(pinned ? "Désépingler" : "Épingler", systemImage: pinned ? "pin.slash" : "pin")
                }
                Button { companion.setHidden(item, !hidden) } label: {
                    Label(hidden ? "Afficher dans la bibliothèque" : "Masquer de la bibliothèque",
                          systemImage: hidden ? "eye" : "eye.slash")
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// The long-press menu of a game: pin, hide.
    func gameMenu(_ item: GameItem) -> some View { modifier(GameMenu(item: item)) }
}
