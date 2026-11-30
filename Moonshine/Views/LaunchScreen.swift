//
//  LaunchScreen.swift
//  Moonshine
//
//  The launch screen: full screen, from the tap on Play until the game is
//  ready. The stream view starts underneath and connects, decodes and
//  rotates there; the screen fades out only when StreamLauncher reveals
//  the stream, so the PC's desktop or launcher is never seen.
//

import Combine
import SwiftUI
import UIKit

/// Hosts the launch screen above Moonshine and the stream view: a subview
/// of the navigation controller's view, pinned to its edges with Auto
/// Layout, so it fills whatever orientation the screen is in, rotations
/// included. It follows `HostStore.launching`: shown when a launch starts,
/// faded out when it is cleared (stream revealed, cancelled, failed).
final class LaunchCurtain: ObservableObject {
    /// The game shown; kept through the fade out.
    @Published private(set) var item: GameItem?
    /// Where the stream is, once its view runs; nil before.
    @Published var phase: StreamReveal.Phase?
    /// "Afficher le stream" is offered, and why.
    @Published var offer: StreamReveal.Offer?
    /// Sunlight's game.ready: its reason and detection.
    @Published var readyReason: String?
    @Published var detection: SunlightReadyDetection?
    /// Sunlight saw the game on screen: the stream is about to show.
    @Published var detected = false
    /// What the launch waits for on the PC (Steam's licence agreement...).
    @Published var attention: LaunchAttention?
    @Published private(set) var shownAt = Date()

    private var host: UIViewController?
    private weak var container: UIView?
    private var cancellable: AnyCancellable?
    /// Bumped on each show, so a fade out that ends late does not hide a
    /// newer launch.
    private var generation = 0

    static let fadeIn: TimeInterval = 0.2

    func install<Content: View>(_ content: Content, in container: UIView, following store: HostStore) {
        let host = UIHostingController(rootView: content)
        // Opaque: during a rotation the SwiftUI content catches up with the
        // new size a moment late, and nothing under it may show meanwhile.
        host.view.backgroundColor = UIColor(Theme.background)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isHidden = true
        host.view.alpha = 0
        container.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: container.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        self.host = host
        self.container = container
        cancellable = store.$launching
            .removeDuplicates { $0?.id == $1?.id }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] item in self?.follow(item) }
    }

    /// Above a view pushed since (the stream view).
    func bringToFront() {
        guard let view = host?.view else { return }
        container?.bringSubviewToFront(view)
    }

    private func reset() {
        phase = nil
        offer = nil
        readyReason = nil
        detection = nil
        detected = false
        attention = nil
    }

    private func follow(_ launching: GameItem?) {
        guard let view = host?.view else { return }
        generation += 1
        if let launching {
            // A new launch (a fading one counts as gone): its clock and steps start over.
            if item?.id != launching.id || view.isHidden || view.alpha < 1 {
                shownAt = Date()
                reset()
            }
            item = launching
            bringToFront()
            view.isHidden = false
            view.isUserInteractionEnabled = true
            UIView.animate(withDuration: Self.fadeIn, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                view.alpha = 1
            }
        } else {
            guard !view.isHidden else { return }
            let token = generation
            view.isUserInteractionEnabled = false
            UIView.animate(withDuration: StreamReveal.Timing.fadeOut, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                view.alpha = 0
            } completion: { [weak self] _ in
                view.isUserInteractionEnabled = true
                guard let self, self.generation == token else { return }
                view.isHidden = true
                self.item = nil
                self.reset()
            }
        }
    }
}

/// The launch screen: the game's art blurred behind, its cover, its logo
/// or name, the steps of the launch and Annuler (B). Portrait stacks it,
/// landscape puts the cover beside the rest; both fit the screen.
struct LaunchScreen: View {
    @EnvironmentObject private var curtain: LaunchCurtain
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var companion: CompanionStore
    @Environment(\.launcher) private var launcher
    @ObservedObject private var pad = Gamepad.shared

    var body: some View {
        if let item = curtain.item {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                ZStack {
                    background(item)
                    TimelineView(.periodic(from: curtain.shownAt, by: 0.1)) { context in
                        let elapsed = max(0, context.date.timeIntervalSince(curtain.shownAt))
                        if landscape {
                            landscapeLayout(item, elapsed: elapsed, size: geo.size)
                        } else {
                            portraitLayout(item, elapsed: elapsed, size: geo.size)
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: landscape)
            }
            .foregroundStyle(Theme.text)
            .preferredColorScheme(.dark)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lancement de \(item.name)")
            .onReceive(Gamepad.shared.events) { button in
                // Next turn: screens skip pad events while this is up, and
                // closing it now would let them handle this B as well.
                switch button {
                case .b: DispatchQueue.main.async { launcher?.cancelLaunch() }
                case .a where curtain.offer != nil: launcher?.showStreamNow()
                default: break
                }
            }
        } else {
            Color.clear
        }
    }

    // MARK: Layouts

    private func portraitLayout(_ item: GameItem, elapsed: Double, size: CGSize) -> some View {
        let coverWidth = min(size.width * 0.4, 168, size.height * 0.2)
        return VStack(spacing: 0) {
            Spacer(minLength: 20)
            cover(item, width: coverWidth)
            title(item, maxWidth: 300, maxHeight: 84, alignment: .center)
                .padding(.top, 24)
            subtitle(item, elapsed: elapsed)
                .padding(.top, 8)
            progress(item, elapsed: elapsed)
                .frame(maxWidth: 340)
                .padding(.top, 30)
            Spacer(minLength: 20)
            actions(stacked: true).frame(maxWidth: 340)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .frame(width: size.width, height: size.height)
    }

    private func landscapeLayout(_ item: GameItem, elapsed: Double, size: CGSize) -> some View {
        let coverHeight = min(size.height * 0.7, 260)
        return HStack(spacing: 44) {
            cover(item, width: coverHeight * 2 / 3)
            VStack(alignment: .leading, spacing: 0) {
                title(item, maxWidth: 340, maxHeight: 64, alignment: .leading)
                subtitle(item, elapsed: elapsed)
                    .padding(.top, 6)
                progress(item, elapsed: elapsed)
                    .padding(.top, 18)
                actions(stacked: false)
                    .frame(maxWidth: curtain.offer == nil ? 300 : 380)
                    .padding(.top, 18)
            }
            .frame(maxWidth: 380, alignment: .leading)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 12)
        .frame(width: size.width, height: size.height)
    }

    // MARK: Pieces

    private func background(_ item: GameItem) -> some View {
        let _ = (store.artVersion, artwork.version)
        let image = store.backdrop(for: item, artwork: artwork, companion: companion, logoFree: true)
        return Theme.background
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 36)
                        .saturation(1.3)
                        .opacity(0.6)
                        .transition(.opacity)
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.25), location: 0),
                                       .init(color: Color.black.opacity(0.55), location: 0.6),
                                       .init(color: Theme.background.opacity(0.92), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .ignoresSafeArea()
    }

    private func cover(_ item: GameItem, width: CGFloat) -> some View {
        // The name or logo is drawn next to it: the cover without its logo.
        CoverArt(item: item, logoFree: true)
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
            .shadow(color: .black.opacity(0.55), radius: 24, y: 18)
    }

    @ViewBuilder
    private func title(_ item: GameItem, maxWidth: CGFloat, maxHeight: CGFloat, alignment: Alignment) -> some View {
        if let logo = artwork.image(.logo, for: item, companion: companion) {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .accessibilityLabel(item.name)
        } else {
            Text(item.name)
                .font(.system(size: 28, weight: .bold)).tracking(-0.4)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.5), radius: 12)
        }
    }

    private func subtitle(_ item: GameItem, elapsed: Double) -> some View {
        let pcName = store.hosts.first { $0.uuid == item.hostID }?.name ?? "le PC"
        let seconds = Int(elapsed)
        return Text("Lancement sur \(pcName) · \(seconds / 60):\(String(format: "%02d", seconds % 60))")
            .font(.system(size: 13)).foregroundStyle(Theme.textDim).monospacedDigit()
            .lineLimit(1)
    }

    private func progress(_ item: GameItem, elapsed: Double) -> some View {
        let steps = steps(for: item)
        let active = steps.firstIndex { $0.state == .active }
        let headline = offerHeadline ?? active.map { steps[$0].headline } ?? (detected ? "Jeu détecté" : "Presque prêt…")
        return VStack(alignment: .leading, spacing: 14) {
            Text(headline)
                .font(.system(size: 19, weight: .semibold))
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: headline)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(steps) { step in
                    stepRow(step, spin: elapsed)
                }
            }
            if let attention = curtain.attention, curtain.offer == .attention {
                // Steam asks something on the PC: said loud, since the
                // answer is a reveal away (the dialog is in the stream).
                Label {
                    Text(attention.message).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "hand.raised.fill").foregroundStyle(Theme.attention)
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.attention.opacity(0.16)))
                .transition(.opacity)
            } else if let explanation = offerExplanation {
                // The wait is the user's call now: why, instead of the bar.
                Text(explanation)
                    .font(.system(size: 13)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            } else {
                IndeterminateBar(phase: elapsed)
                    .padding(.top, 2)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: curtain.offer)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Annuler, and "Afficher le stream" when it is offered: stacked in
    /// portrait, side by side in landscape.
    @ViewBuilder
    private func actions(stacked: Bool) -> some View {
        if curtain.offer != nil {
            if stacked {
                VStack(spacing: 10) { showButton; cancelButton }
            } else {
                HStack(spacing: 10) { showButton; cancelButton }
            }
        } else {
            cancelButton
        }
    }

    private var showButton: some View {
        Button { launcher?.showStreamNow() } label: {
            HStack(spacing: 8) {
                if pad.isConnected { PadGlyph(label: "A") }
                Text("Afficher le stream")
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Capsule().fill(Theme.accent))
        }
        .buttonStyle(.plain)
        .transition(.opacity)
    }

    private var cancelButton: some View {
        Button { launcher?.cancelLaunch() } label: {
            HStack(spacing: 8) {
                if pad.isConnected { PadGlyph(label: "B") }
                Text("Annuler")
            }
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 46)
            .glass(Capsule(), tint: 0.14, border: 0.26)
        }
        .buttonStyle(.plain)
    }

    // MARK: Steps

    struct Step: Identifiable {
        enum State { case done, active, pending, attention }
        let id: String
        let title: String
        let headline: String
        var state: State = .pending
    }

    private func steps(for item: GameItem) -> [Step] {
        let host = store.hosts.first { $0.uuid == item.hostID }
        let pcName = host?.name ?? "le PC"
        let shortcut = item.remote?.isShortcut == true
        var steps: [Step] = []
        if let closing = store.closingName {
            steps.append(Step(id: "close", title: "Fermeture de \(closing)", headline: "Fermeture de \(closing)…"))
        }
        if item.app == nil {
            steps.append(Step(id: "queue", title: "Préparation sur \(pcName)", headline: "Préparation…"))
        }
        steps.append(Step(id: "connect", title: "Connexion à \(pcName)\(host?.activeAddress.map { " (\($0))" } ?? "")",
                          headline: "Connexion…"))
        let waiting = curtain.offer == .attention ? curtain.attention : nil
        steps.append(Step(id: "start", title: waiting.map { "Lancement de \(item.name) : \($0.question)" } ?? "Lancement de \(item.name)",
                          headline: shortcut ? "Ouverture…" : "Lancement du jeu…"))
        if item.app == nil {
            steps.append(Step(id: "window", title: windowTitle(shortcut: shortcut), headline: "Presque prêt…"))
        }
        let activeID: String
        if store.closingName != nil {
            activeID = "close"
        } else if store.queueingOnPC {
            activeID = "queue"
        } else {
            switch curtain.phase {
            case nil, .connecting?: activeID = "connect"
            case .starting?: activeID = "start"
            case .finishing?: activeID = item.app == nil ? "window" : "start"
            }
        }
        let activeIndex = steps.firstIndex { $0.id == activeID } ?? 0
        for i in steps.indices {
            steps[i].state = i < activeIndex ? .done : i == activeIndex ? .active : .pending
        }
        // Sunlight's answer about the game on screen.
        if let i = steps.firstIndex(where: { $0.id == "window" }) {
            if detected {
                for j in steps.indices { steps[j].state = .done }
            } else if curtain.offer == .attention, let s = steps.firstIndex(where: { $0.id == "start" }) {
                // Steam took the launch and waits on the PC.
                for j in steps.indices { steps[j].state = j < s ? .done : j == s ? .attention : .pending }
            } else if let offer = curtain.offer, offer != .noDetection {
                for j in 0..<i { steps[j].state = .done }
                steps[i].state = offer == .noAnswer ? .active : .attention
            }
        }
        return steps
    }

    // MARK: Sunlight's detection

    private var detected: Bool { curtain.detected }

    /// The last step: what Sunlight saw, or why the stream is offered.
    private func windowTitle(shortcut: Bool) -> String {
        if detected {
            return SunlightFormat.readyTitle(reason: curtain.readyReason, detection: curtain.detection)
        }
        switch curtain.offer {
        case .notDetected?: return "Jeu non détecté à l'écran"
        case .noAnswer?: return "En attente de Sunlight"
        case .noDetection?: return "Détection automatique indisponible"
        case .gameStopped?: return "Jeu arrêté sur le PC"
        case .attention?, nil: return shortcut ? "En attente de l'écran" : "En attente du jeu à l'écran"
        }
    }

    private var offerHeadline: String? {
        switch curtain.offer {
        case .notDetected?: return "Jeu non détecté"
        case .noAnswer?: return "Toujours en attente…"
        case .gameStopped?: return "Jeu arrêté"
        case .attention?: return curtain.attention?.headline ?? "Réponse attendue sur le PC"
        case .noDetection?, nil: return nil
        }
    }

    private var offerExplanation: String? {
        switch curtain.offer {
        case .notDetected?:
            // What each probe saw, e.g. "Plein écran : aucune fenêtre · Image : meilleur score 0,62 / 0,90".
            guard let details = SunlightFormat.notReadyDetails(curtain.detection) else {
                return "Le jeu n'a pas été détecté en plein écran. Affiche le stream quand tu veux."
            }
            return "Sunlight n'a pas vu le jeu à l'écran (\(details)). Affiche le stream quand tu veux."
        case .noAnswer?:
            return "Sunlight ne dit toujours pas si le jeu est à l'écran. Il est peut-être déjà prêt."
        case .noDetection?:
            return "Mets à jour Sunlight sur le PC pour que le stream s'affiche tout seul quand le jeu est prêt."
        case .gameStopped?:
            return "Le jeu s'est arrêté avant d'être détecté."
        case .attention?, nil:
            return nil
        }
    }

    private func stepRow(_ step: Step, spin: Double) -> some View {
        HStack(spacing: 10) {
            Group {
                switch step.state {
                case .active:
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.4)
                        Circle().trim(from: 0, to: 0.25)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .rotationEffect(.degrees(spin * 300))
                    }
                case .done:
                    ZStack {
                        Circle().fill(Theme.teal)
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.onAccent)
                    }
                case .pending:
                    Circle().stroke(Color.white.opacity(0.3), lineWidth: 2)
                case .attention:
                    ZStack {
                        Circle().fill(Color.white.opacity(0.9))
                        Image(systemName: "exclamationmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.onAccent)
                    }
                }
            }
            .frame(width: 16, height: 16)
            // The attention step carries Steam's question: it wraps rather than cut it off.
            Text(step.title).font(.system(size: 14)).lineLimit(step.state == .attention ? 2 : 1)
                .foregroundStyle(step.state == .pending ? Theme.text.opacity(0.5) : Theme.text)
        }
        .animation(.easeInOut(duration: 0.2), value: step.state)
    }
}
