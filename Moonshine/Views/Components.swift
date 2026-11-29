//
//  Components.swift
//  Moonshine
//

import SwiftUI

/// The cover of a game: Sunlight's, SteamGridDB's, Sunshine's box art,
/// or a generated one.
struct CoverArt: View {
    let item: GameItem
    /// The cover without its logo, for a screen that shows the game's name
    /// or logo itself (see `ArtworkStore.logoFreeCover`).
    var logoFree = false
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore

    init(item: GameItem, logoFree: Bool = false) {
        self.item = item
        self.logoFree = logoFree
    }
    init(app: TemporaryApp) { item = GameItem(app: app) }

    var body: some View {
        let _ = (store.artVersion, artwork.version)
        if logoFree, let cover = artwork.logoFreeCover(for: item, companion: companion) {
            cover.fill
        } else if let image = (logoFree ? nil : artwork.image(.grid, for: item, companion: companion))
                    ?? item.app.flatMap({ store.boxArt(for: $0) }) {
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
    /// The wide background of a game: hero art, else its cover. With
    /// `logoFree` (a screen that draws the logo over it), the cover without
    /// its logo comes before the regular one.
    func backdrop(for item: GameItem?, artwork: ArtworkStore, companion: CompanionStore, logoFree: Bool = false) -> UIImage? {
        guard let item else { return nil }
        if let hero = artwork.image(.hero, for: item, companion: companion) { return hero }
        let cover = logoFree ? artwork.logoFreeCover(for: item, companion: companion)?.image
                             : artwork.image(.grid, for: item, companion: companion)
        return cover ?? item.app.flatMap { boxArt(for: $0) }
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

/// A portrait cover without the game's logo baked in, for a screen that
/// draws the game's name or logo itself.
struct LogoFreeCover {
    enum Source { case clean, hero, cover }
    let image: UIImage
    let source: Source
    /// False for the regular cover, its logo baked in: a view draws no
    /// logo over it (the name next to it is fine).
    var isLogoFree: Bool { source != .cover }

    /// Fills its frame without growing it; the wide hero is cropped around
    /// its subject (centered unless the subject is clearly to one side).
    @ViewBuilder var fill: some View {
        if source == .hero {
            FocusedFill(image: image)
        } else {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
        }
    }
}

extension ArtworkStore {
    /// The cover without its logo: Sunlight's `portrait_clean`, else the
    /// hero (to fill the portrait frame), else the regular cover. nil while
    /// the clean cover downloads, rather than flash the hero first. The
    /// clean cover is only asked for by the screens that call this, from
    /// Sunlight only: Moonshine's own SteamGridDB lookups (PCs with just
    /// Sunshine) stay as they are. Moonshine has no cover chosen on the
    /// device; a cover chosen in Sunlight's Artwork page comes in these
    /// fields already.
    func logoFreeCover(for item: GameItem, companion: CompanionStore) -> LogoFreeCover? {
        if let source = companion.artworkSource(item.remote?.artwork?.portraitClean) {
            if let image = image(at: source.url, fetch: source.fetch) { return LogoFreeCover(image: image, source: .clean) }
            if !hasFailed(source.url) { return nil }
        }
        if let hero = image(.hero, for: item, companion: companion) { return LogoFreeCover(image: hero, source: .hero) }
        return image(.grid, for: item, companion: companion).map { LogoFreeCover(image: $0, source: .cover) }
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

// MARK: - Images framed on their subject

/// How much each column and row of an image stands out: colorful,
/// brighter or darker than the scene, with edges. Measured once per image
/// on a 96 px wide copy, off the main thread (Vision's saliency needs the
/// neural engine, missing in the simulator). A frame narrower than the
/// image moves onto the subject only when it is clearly off-center.
final class SaliencyProfile {
    let columns: [Float]
    let rows: [Float]

    init(columns: [Float], rows: [Float]) {
        self.columns = columns
        self.rows = rows
    }

    /// An off-center window needs this much more than the centered one.
    static let offCenterGain: Float = 1.2

    /// The center (0...1) of the window of `fraction` of `values` holding
    /// the most, or 0.5 when the centered window holds about as much.
    static func center(_ values: [Float], fraction: CGFloat) -> CGFloat {
        let n = values.count
        guard n > 1, fraction < 0.98 else { return 0.5 }
        let k = min(max(1, Int((CGFloat(n) * fraction).rounded())), n)
        guard k < n else { return 0.5 }
        let middle = (n - k) / 2
        let centered = values[middle..<(middle + k)].reduce(0, +)
        var sum = values[0..<k].reduce(0, +), best = sum, start = 0
        for s in 1...(n - k) {
            sum += values[s + k - 1] - values[s - 1]
            if sum > best { best = sum; start = s }
        }
        guard best > centered * offCenterGain else { return 0.5 }
        return (CGFloat(start) + CGFloat(k) / 2) / CGFloat(n)
    }

    static func compute(_ cg: CGImage?) -> SaliencyProfile? {
        guard let cg, cg.width > 0, cg.height > 0 else { return nil }
        let w = 96, h = min(max(8, Int(Double(w) * Double(cg.height) / Double(cg.width))), 384)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var luma = [Float](repeating: 0, count: w * h), chroma = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let r = Float(pixels[i * 4]) / 255, g = Float(pixels[i * 4 + 1]) / 255, b = Float(pixels[i * 4 + 2]) / 255
            luma[i] = 0.299 * r + 0.587 * g + 0.114 * b
            chroma[i] = max(r, g, b) - min(r, g, b)
        }
        let meanLuma = luma.reduce(0, +) / Float(luma.count)
        let meanChroma = chroma.reduce(0, +) / Float(chroma.count)
        var columns = [Float](repeating: 0, count: w), rows = [Float](repeating: 0, count: h)
        // Rows go top to bottom: CGContext's first row is the image's top.
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let gx = luma[i + 1] - luma[i - 1], gy = luma[i + w] - luma[i - w]
                let score = max(chroma[i] - meanChroma, 0) * 1.5 + abs(luma[i] - meanLuma) * 0.5
                    + (gx * gx + gy * gy).squareRoot()
                columns[x] += score
                rows[y] += score
            }
        }
        return SaliencyProfile(columns: columns, rows: rows)
    }
}

@MainActor
final class ImageFocus {
    static let shared = ImageFocus()
    private let cache = NSCache<UIImage, SaliencyProfile>()

    func cached(_ image: UIImage) -> SaliencyProfile? { cache.object(forKey: image) }

    func compute(_ image: UIImage) async -> SaliencyProfile? {
        if let profile = cached(image) { return profile }
        let cg = image.cgImage
        guard let profile = await Task.detached(priority: .utility, operation: { SaliencyProfile.compute(cg) }).value
        else { return nil }
        cache.setObject(profile, forKey: image)
        return profile
    }
}

/// An image that fills its frame like `scaledToFill`, cropped around its
/// subject rather than its center: a wide hero shown in portrait keeps
/// the character that stands on one side.
struct FocusedFill: View {
    let image: UIImage
    @SwiftUI.State private var profile: SaliencyProfile?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let scale = max(size.width / max(image.size.width, 1), size.height / max(image.size.height, 1))
            let w = image.size.width * scale, h = image.size.height * scale
            let p = profile ?? ImageFocus.shared.cached(image)
            let fx = SaliencyProfile.center(p?.columns ?? [], fraction: size.width / max(w, 1))
            let fy = SaliencyProfile.center(p?.rows ?? [], fraction: size.height / max(h, 1))
            Image(uiImage: image)
                .resizable()
                .frame(width: w, height: h)
                .offset(x: min(max(size.width / 2 - fx * w, size.width - w), 0),
                        y: min(max(size.height / 2 - fy * h, size.height - h), 0))
                .animation(.easeOut(duration: 0.35), value: profile != nil)
        }
        .clipped()
        .task(id: ObjectIdentifier(image)) { profile = await ImageFocus.shared.compute(image) }
    }
}
