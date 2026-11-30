//
//  DemoData.swift
//  Moonshine
//

#if DEBUG
import Foundation

enum DemoData {
    static func install(in store: HostStore) {
        let pc = host("Tour Gaming", uuid: "demo-1", online: true, paired: true)
        let laptop = host("Portable salon", uuid: "demo-2", online: false, paired: true)
        let titles = ["Hades II", "Elden Ring", "Celeste", "Forza Horizon 5", "Baldur's Gate 3",
                      "Hollow Knight", "Stardew Valley", "Cyberpunk 2077", "Rocket League",
                      "It Takes Two", "Steam Big Picture", "Bureau"]
        pc.appList = Set(titles.enumerated().map { index, title in
            let app = TemporaryApp()
            app.id = "\(index + 1)"
            app.name = title
            app.host = pc
            app.hdrSupported = index % 3 == 0
            return app
        })
        pc.currentGame = "2"
        laptop.appList = []
        let defaults = UserDefaults.standard
        defaults.set(Date().addingTimeInterval(-3600).timeIntervalSince1970, forKey: "ms.played.demo-1.2")
        defaults.set(Date().addingTimeInterval(-86400 * 2).timeIntervalSince1970, forKey: "ms.played.demo-1.1")
        store.installDemo([pc, laptop], selected: pc)
    }

    /// With -MoonshineSunlight: a paired companion with installed games,
    /// games to install and downloads in every state. Artwork comes from
    /// the public Steam CDN.
    static func installSunlight(in companion: CompanionStore) {
        func art(_ appid: Int) -> SunlightArtwork {
            let base = "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appid)/"
            return SunlightArtwork(portrait: base + "library_600x900.jpg", hero: base + "library_hero.jpg", logo: base + "logo.png")
        }
        func game(_ appid: Int, _ name: String, _ state: SunlightGameState, size: Int64? = nil, playtime: Int64? = nil,
                  categories: [String], tags: [String] = [], progress: SunlightProgress? = nil) -> SunlightGame {
            SunlightGame(provider: "steam", id: "\(appid)", name: name, installed: state == .installed, owned: true, state: state,
                         sizeOnDisk: size, library: state == .installed ? "/mnt/games/SteamLibrary" : nil,
                         playtimeMinutes: playtime, artwork: art(appid), progress: progress, steamAppID: appid,
                         categories: categories, tags: tags)
        }
        let gb: Int64 = 1_000_000_000
        let silksong = SunlightProgress(bytesDownloaded: 3 * gb + 200_000_000, bytesTotal: 7 * gb + 600_000_000, percent: 42,
                                        speedBps: 31_457_280, etaSeconds: 146)
        let portal = SunlightProgress(bytesDownloaded: 9 * gb, bytesTotal: 12 * gb, percent: 75, speedBps: 0, etaSeconds: 0)
        let games = [
            {
                var g = game(1145350, "Hades II", .installed, size: 9 * gb, playtime: 2_310, categories: ["Action", "RPG", "Indépendant"],
                             tags: ["Solo", "Manette complète"])
                g.favorite = true
                return g
            }(),
            game(1245620, "Elden Ring", .installed, size: 60 * gb, playtime: 8_042, categories: ["Action", "RPG"], tags: ["Solo", "Multijoueur"]),
            game(504230, "Celeste", .installRequested, categories: ["Plateformes", "Indépendant"], tags: ["Solo", "Manette complète"]),
            game(1030300, "Hollow Knight: Silksong", .downloading, categories: ["Action", "Plateformes", "Indépendant"],
                 tags: ["Solo", "Favoris"], progress: silksong),
            game(620, "Portal 2", .paused, categories: ["Réflexion", "Action"], tags: ["Solo", "Coopération"], progress: portal),
            game(753640, "Outer Wilds", .notInstalled, categories: ["Aventure", "Indépendant"], tags: ["Solo"]),
            game(632470, "Disco Elysium", .notInstalled, categories: ["RPG"], tags: ["Solo"]),
            game(413150, "Stardew Valley", .installed, size: 600_000_000, playtime: 640, categories: ["Simulation", "RPG", "Indépendant"],
                 tags: ["Solo", "Coopération", "Favoris"]),
            game(1086940, "Baldur's Gate 3", .updateRequired, size: 150 * gb, playtime: 12_000, categories: ["RPG", "Aventure"],
                 tags: ["Solo", "Coopération"]),
            game(367520, "Hollow Knight", .notInstalled, categories: ["Action", "Plateformes", "Indépendant"], tags: ["Solo"]),
        ]
        let downloads = [
            SunlightDownload(provider: "steam", id: "1030300", name: "Hollow Knight: Silksong", state: .downloading, progress: silksong,
                             requestedAt: Date().addingTimeInterval(-300)),
            SunlightDownload(provider: "steam", id: "504230", name: "Celeste", state: .installRequested,
                             requestedAt: Date().addingTimeInterval(-60), hint: "Steam attend peut-être une confirmation sur le PC : valide la fenêtre d'installation."),
            SunlightDownload(provider: "steam", id: "620", name: "Portal 2", state: .paused, progress: portal,
                             requestedAt: Date().addingTimeInterval(-3600)),
        ]
        var hades = games[0]
        hades.details = SunlightDetails(
            shortDescription: nil,
            description: "Bravez les Enfers dans ce rogue-like plein d'action, suite du célèbre Hades. Incarnez Mélinoé, princesse immortelle des Enfers, et maîtrisez la sorcellerie pour affronter le Titan du Temps.",
            developers: ["Supergiant Games"], publishers: ["Supergiant Games"], genres: ["Action", "RPG", "Indépendant"],
            features: ["Solo", "Manette entièrement prise en charge", "Succès Steam"], releaseDate: "25 sept. 2025", releaseYear: 2025,
            controllerSupport: "full", metacritic: SunlightScore(score: 94),
            screenshots: [
                SunlightMedia(thumbnail: "https://cdn.cloudflare.steamstatic.com/steam/apps/1145350/library_hero.jpg"),
                SunlightMedia(thumbnail: "https://cdn.cloudflare.steamstatic.com/steam/apps/1145360/library_hero.jpg"),
            ],
            source: "steam-store", language: "fr")
        // What Sunlight reports for Steam: no pause nor update from the API.
        let all = SunlightCapabilities(launch: true, stop: true, install: true, metadata: true, artwork: true,
                                       cancel: true, pause: false, update: false)
        let record = CompanionRecord(serverID: "demo-sunlight", name: "Tour Gaming",
                                     endpoint: SunlightEndpoint(host: "192.168.1.20"), fingerprint: "ab12cd34ef56ab12cd34ef56ab12cd34",
                                     sunshineID: "demo-1", paired: true, version: "0.4.0")
        let system = SunlightSystem(name: "Tour Gaming", version: "0.4.0", platform: "linux/amd64", libraries: [
            SunlightLibrary(provider: "steam", path: "/mnt/games/SteamLibrary", totalBytes: 2_000 * gb, freeBytes: 612 * gb, games: 41),
            SunlightLibrary(provider: "steam", path: "/home/default/.local/share/Steam", totalBytes: 500 * gb, freeBytes: 38 * gb, games: 6),
        ])
        var shortcuts = [
            SunlightGame(provider: "system", id: "desktop", name: "Bureau", installed: true, kind: "shortcut"),
            SunlightGame(provider: "system", id: "steam-bigpicture", name: "Steam Big Picture", installed: true, kind: "shortcut"),
        ]
        // -MoonshineNoBigPicture: a PC without Steam.
        if ProcessInfo.processInfo.arguments.contains("-MoonshineNoBigPicture") { shortcuts.removeLast() }
        let arguments = ProcessInfo.processInfo.arguments
        var demoDownloads = downloads
        if arguments.contains("-MoonshineRuntime") {
            // Steam installs a runtime before Celeste: one line under the game.
            demoDownloads[1].state = .queued
            demoDownloads[1].hint = "Steam installe d'abord les composants requis par ce jeu."
            var runtime = SunlightDownload(provider: "steam", id: "1391110", name: "Steam Linux Runtime 2.0 (soldier)",
                                           state: .downloading,
                                           progress: SunlightProgress(bytesDownloaded: 130_000_000, bytesTotal: 210_000_000, percent: 62,
                                                                      speedBps: 20_971_520, etaSeconds: 4),
                                           requestedAt: Date().addingTimeInterval(-50))
            runtime.dependency = true
            runtime.dependencyOf = "504230"
            demoDownloads.append(runtime)
        }
        if arguments.contains("-MoonshinePrompt") || arguments.contains("-MoonshinePromptLater") {
            // Celeste waits for "where to install" (Sunlight's "prompts").
            demoDownloads[1].hint = nil
            demoDownloads[1].promptID = "demo-prompt"
        }
        if arguments.contains("-MoonshineAttention") {
            // Portal 2's partial download cancelled during a stream: Steam
            // removes it once nothing runs (Sunlight d7d4647), and Sunlight
            // flagged it (install.attention).
            demoDownloads[2].state = .uninstalling
            demoDownloads[2].progress = nil
            demoDownloads[2].hint = "Steam redémarre pour supprimer le jeu dès que plus aucun jeu ni stream ne tourne (un stream est en cours)."
        }
        var demoGames = games
        if arguments.contains("-MoonshineAttention"), let i = demoGames.firstIndex(where: { $0.id == "620" }) {
            demoGames[i].state = .uninstalling
            demoGames[i].progress = nil
        }
        companion.installDemo(hostID: "demo-1", record: record, games: demoGames, downloads: demoDownloads,
                              capabilities: ["steam": all], details: [hades.key: hades], system: system, shortcuts: shortcuts)
        if arguments.contains("-MoonshinePrompt") || arguments.contains("-MoonshinePromptLater") {
            let prompt = SunlightPrompt(
                id: "demo-prompt", provider: "steam", gameID: "504230", gameName: "Celeste", title: "Où installer Celeste ?",
                message: "Celeste a besoin de 1,2 Go.",
                options: [
                    SunlightPromptOption(id: "/mnt/games/SteamLibrary", label: "Jeux (/mnt/games)", detail: "612 Go libres", recommended: true),
                    SunlightPromptOption(id: "/home/default/.local/share/Steam", label: "Système (/home)", detail: "38 Go libres"),
                    SunlightPromptOption(id: "/mnt/usb", label: "Clé USB (/mnt/usb)", detail: "800 Mo libres", disabled: true,
                                         disabledReason: "Pas assez de place : 1,2 Go nécessaires"),
                ],
                createdAt: Date(), expiresAt: Date().addingTimeInterval(600))
            companion.installDemoPrompts([prompt], later: arguments.contains("-MoonshinePromptLater"))
        }
        if arguments.contains("-MoonshineAttention") {
            companion.installDemoAttention(SunlightGameKey(provider: "steam", id: "620"))
        }
    }

    /// -MoonshineSunshine unhealthy|ok|busy (with -MoonshineSunlight): what
    /// Sunlight says of Sunshine ("sunshine_restart"), restarts answered
    /// locally. -MoonshineError empty|html|status|timeout|cert|notpaired|
    /// sunlight|stage|banner|steam|timeoutgame|exited: the popup (or banner)
    /// for that failure (the last three: a game.stopped during a launch);
    /// -MoonshineRestartStep confirm|restarting|done drives the restart.
    static func showErrors(from arguments: [String], store: HostStore, companion: CompanionStore) {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        if let state = value("-MoonshineSunshine") {
            switch state {
            case "unhealthy":
                companion.installDemoSunshine(SunlightSunshineStatus(
                    state: .unhealthy, reason: "Sunshine renvoie des réponses vides depuis 15:50 (exception interne).",
                    reasonCode: "empty_replies", canRestart: true))
            case "busy":
                companion.installDemoSunshine(SunlightSunshineStatus(
                    state: .unhealthy, reason: "Sunshine renvoie des réponses vides.", canRestart: false,
                    busyReason: "un stream est en cours depuis l'iPad du salon.", busyCode: "streaming"))
            default:
                companion.installDemoSunshine(SunlightSunshineStatus(state: .ok, reason: "Sunshine répond.", canRestart: true))
            }
        }
        guard let kind = value("-MoonshineError") else { return }
        let host = store.selectedHost
        let pc = host?.name ?? "Tour Gaming"
        let game = store.games.first.map { GameItem(app: $0) }
        let name = game?.name ?? "Hades II"
        let alert: MoonshineAlert
        switch kind {
        case "html":
            let reply = SunshineReply(statusCode: 0, httpStatus: 502,
                                      body: Data("<!DOCTYPE html><html><head><title>502 Bad Gateway</title></head><body>nginx</body></html>".utf8))
            alert = MoonshineErrors.alert(MoonshineErrors.classify(reply)!, action: "Liste des jeux", host: pc,
                                          details: MoonshineErrors.details(request: "applist", reply: reply))
        case "status":
            let message = "Failed to initialize video capture/encoding. Is a display connected and turned on?"
            let reply = SunshineReply(statusCode: 503, statusMessage: message, httpStatus: 200,
                                      body: Data("<root status_code=\"503\" status_message=\"\(message)\"/>".utf8))
            alert = MoonshineErrors.alert(StreamFailure(step: .launch, reply: reply, message: message), game: name, host: pc)
        case "timeout":
            alert = MoonshineErrors.alert(StreamFailure(step: .serverInfo, reply: SunshineReply(statusCode: -1001, statusMessage: "The request timed out.")),
                                          game: name, host: pc)
        case "cert":
            let reply = SunshineReply(statusCode: -1202, statusMessage: "The certificate for this server is invalid.")
            alert = MoonshineErrors.alert(MoonshineErrors.classify(reply)!, action: "Connexion à \(pc)", host: pc,
                                          details: MoonshineErrors.details(request: "serverinfo", reply: reply))
        case "notpaired":
            alert = MoonshineErrors.alert(StreamFailure(step: .serverInfo, reason: .notPaired, reply: SunshineReply(statusCode: 200)),
                                          game: name, host: pc)
        case "sunlight":
            let error = SunlightError.http(status: 503, code: "provider_unavailable", message: "Steam ne répond pas sur le PC.")
            alert = companion.alert(for: error, action: "Lancement de Celeste", request: "POST /v1/games/steam/504230/launch")
        case "steam", "exited", "timeoutgame":
            // game.stopped as Sunlight cfd97cc sends it (Silksong, Mewenn).
            let payloads = [
                "steam": #"{"id":"a1b2c3","provider":"steam","game_id":"1030300","name":"Hollow Knight: Silksong","state":"stopping","started_at":"2026-11-30T16:20:02Z","ended_at":"2026-11-30T16:20:27Z","end_reason":"failed","error":"Steam n'a pas lancé le jeu : le client Steam ne répond plus aux commandes. Redémarrez Steam sur le PC, puis réessayez.","error_code":"steam_not_responding","ready":false}"#,
                "timeoutgame": #"{"id":"a1b2c4","provider":"steam","game_id":"1030300","name":"Hollow Knight: Silksong","state":"starting","started_at":"2026-11-30T16:20:02Z","ended_at":"2026-11-30T16:23:02Z","end_reason":"failed","error":"the game did not start in time","ready":false}"#,
                "exited": #"{"id":"a1b2c5","provider":"steam","game_id":"1030300","name":"Hollow Knight: Silksong","state":"running","started_at":"2026-11-30T16:20:02Z","ended_at":"2026-11-30T16:20:40Z","end_reason":"exited","exit_code":3,"ready":false}"#,
            ]
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let session = try! decoder.decode(SunlightSession.self, from: Data(payloads[kind]!.utf8))
            alert = MoonshineErrors.alert(LaunchStop(session: session)!, game: session.name ?? name, host: pc)
        case "stage":
            alert = MoonshineErrors.alert(StreamFailure(step: .connection(stage: "RTSP handshake", code: 60),
                                                        message: "RTSP handshake failed with error 60"), game: name, host: pc)
        default:
            // Mewenn, 15:50: launch answered with an empty body.
            let reply = SunshineReply(statusCode: 0, httpStatus: 200, body: Data())
            alert = MoonshineErrors.alert(StreamFailure(step: .launch, reply: reply), game: name, host: pc)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if kind == "banner" {
                var background = alert
                background.action = "Liste des jeux"
                store.installDemoIssue(background, hostID: host?.uuid ?? "demo-1")
                return
            }
            store.present(alert, hostID: host?.uuid, retry: { store.show("Réessai") }, relaunch: game)
            switch value("-MoonshineRestartStep") {
            case "confirm": companion.askRestart()
            case "restarting", "done":
                companion.askRestart()
                companion.confirmRestart()
            default: break
            }
        }
    }

    /// -MoonshineRoute game|hosts|addHost|settings|bitrate|pairing opens a screen.
    static func openRoute(from arguments: [String], in router: Router) {
        guard let i = arguments.firstIndex(of: "-MoonshineRoute"), i + 1 < arguments.count else { return }
        switch arguments[i + 1] {
        case "game": router.push(.game(hostID: "demo-1", appID: "2"))
        case "hosts": router.push(.hosts)
        case "games": router.push(.games(filter: .installed))
        case "addHost": router.push(.addHost)
        case "settings": router.push(.settings)
        case "sunshine", "artwork": router.push(.sunshine)
        case "bitrate": router.push(.bitrate(hostID: nil, appID: nil))
        case "companion": router.push(.companion)
        case "sunlightGame": router.push(.game(hostID: "demo-1", appID: "1"))
        case "download": router.push(.game(hostID: "demo-1", appID: "sunlight:steam/1030300"))
        case "toInstall": router.push(.game(hostID: "demo-1", appID: "sunlight:steam/753640"))
        case "celeste": router.push(.game(hostID: "demo-1", appID: "sunlight:steam/504230"))
        case "portal": router.push(.game(hostID: "demo-1", appID: "sunlight:steam/620"))
        default: break
        }
    }

    private static func host(_ name: String, uuid: String, online: Bool, paired: Bool) -> TemporaryHost {
        let host = TemporaryHost()
        host.name = name
        host.uuid = uuid
        host.state = online ? .online : .offline
        host.pairState = paired ? .paired : .unpaired
        host.activeAddress = online ? "192.168.1.20" : "192.168.1.31"
        return host
    }
}
#endif
