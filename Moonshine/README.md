# Moonshine

A game-library interface for Moonlight on iOS, made to be used entirely
with a controller and to work in portrait as well as landscape.

Moonshine replaces Moonlight's storyboards with a SwiftUI interface and
keeps Moonlight's engine as it is: discovery, pairing, the game list, box
art and the stream view.

## Layout

- `Core/`: controller input (`Gamepad`), the screen stack (`Router`), the
  bridge to Moonlight's engine (`HostStore`), stream settings and bitrate
  presets (`StreamPrefs`), stream launch (`StreamLauncher`).
- `Core/Sunlight/`: the client of the Sunlight companion API (models,
  certificate pinning, Server-Sent Events, PIN pairing, Bonjour discovery,
  French formatting). It builds on its own as the `SunlightKit` package.
- `Core/CompanionStore`: Sunlight for the selected PC (discovery, pairing,
  live library, actions); `GameItem` is a Sunlight game or a Sunshine app,
  never both (`LibrarySource` picks the list); `Keychain` keeps the tokens.
- `Views/`: library, game page, downloads, Sunlight, PCs, pairing, add a PC
  (on-screen keyboard), settings, the Sunshine page (SteamGridDB), bitrate.
- `Bridge/`: Objective-C helpers. `MSStreamConfigFactory` builds the stream
  configuration (ported from `MainFrameViewController`) and creates the
  stream view controller, whose header cannot be in the bridging header.

## Controls

| Button | Menus |
|---|---|
| D-pad, left stick | Move |
| A | Open, choose (on the home's hero: play) |
| B | Back, close search; Library tab: back to Home |
| X | Play the focused game |
| Y | Search |
| L1 / R1 | Home, Library, Options tabs; games screen: filter; bitrate: -10 / +10 Mb/s |
| Menu | Options tab |

The bitrate is fixed when a stream starts (moonlight-common-c has no way
to change it during a stream).

## Launch screen

From the tap on Play, a full-screen launch screen (the game's art
blurred, its cover, logo, the steps and Annuler / B) covers everything,
in portrait or landscape and through the rotation to landscape. The stream
view starts underneath right away: it connects and decodes there, and the
launch screen fades out (0.3 s) only when the game is ready, so the PC's
desktop or a launcher is not seen first. Until then the stream gets no
input (controller, mouse, keyboard, touches): the controller drives the
launch screen, and Annuler disconnects, as the edge swipe does (the game
keeps running on the PC).

When the stream is shown (`StreamReveal`; the remaining delays are in
`StreamReveal.Timing`). A Sunlight game is never shown after a fixed
time: only when Sunlight detects it on screen, or when the user asks.

- Sunshine apps, Sunlight's Desktop shortcut and a game already running:
  0.3 s after the first frame.
- A Sunlight game, with a Sunlight that lists `game_ready`: on
  `game.ready`, or a session from `GET /v1/sessions` with `ready` (polled
  every 2 s), whose reason is a detection: anything but `timeout`
  (`fullscreen`, `window`, `image`, `log`, `command`, `immediate`, and
  reasons added later). The last step names what was seen ("Fenêtre plein
  écran détectée", "Écran du jeu détecté"...), from the event's optional
  `detection` ("game_ready_probes": `match`, `elapsed_ms`, `error` and
  each probe's `type`, `matched`, `checks`, `state`, `score`,
  `best_score`, `threshold`, `error`), also on sessions: the matched probe
  named by the reason, with the image score ("Écran du jeu reconnu
  (0,99 / 0,90)"). Read leniently: missing fields are empty, an
  unreadable probe is skipped.
- Reason `timeout` (Sunlight's detection gave up): the launch screen stays,
  says the game was not seen, with what each probe saw ("Plein écran :
  aucune fenêtre · Image : meilleur score 0,62 / 0,90", or its error), and
  offers "Afficher le stream" (A) next to Annuler (B). The same
  button is offered after 60 s of frames without any answer from Sunlight,
  or when the game stops before it is detected.
- With an older Sunlight (no `game_ready`): "Afficher le stream" as soon
  as frames flow, with a hint that updating Sunlight shows the stream by
  itself.

The events stay open while the launch screen is up, and close when the
stream is shown.

## Sunlight

[Sunlight](https://github.com/NicolasGuilloux/sunlight) runs next to
Sunshine on the PC and lists every owned game, installed or not. With it,
Moonshine shows the whole library, installs, cancels and uninstalls games
without a stream, follows downloads live and shows metadata and artwork.
Without it, Moonshine works as before, with Sunshine's apps only.

- **The library.** Sunlight replaces Sunshine's app list. While the PC's
  Sunlight is connected and authenticated (Sunshine's pairing or a token)
  and its games are loaded, the library, Home and every game list show only
  the games Sunlight returns: no Sunshine app, merged or not (Desktop, Steam
  Big Picture, the `Sunlight` launcher app). Absent, not paired,
  unreachable or refused (`401`): Sunshine's apps, as before Sunlight. A PC
  with a known Sunlight shows a short loading state while it connects, and
  Sunshine's apps if Sunlight is not there within 4 seconds.

- **Finding it.** For each paired Sunshine host, Moonshine asks
  `https://<address>:47900/v1/info` at every address Moonlight knows
  (active, local, external, IPv6, manual), in parallel, in the background,
  2 s each. Sunlight serves Sunshine's certificate: the answer is accepted
  only if that certificate (and `fingerprint`) is the one pinned at pairing,
  and `sunshine_id`, when present, is the host's uuid. It probes again at
  launch, on foreground, when the PC comes online or changes address; after
  3 failures, only on those events. Bonjour `_moonshine._tcp` stays an extra
  source (matched by `sunshine_id`, or else the same IP), and an address
  typed on the Sunlight screen (Options, Sunlight) overrides both, its port
  included. Unpaired hosts are never probed. Found this way, it connects
  through Sunshine's pairing, with nothing to approve.
- **Pairing.** Moonshine shows a 4-digit PIN that the owner approves on the
  PC (`sunlight pair approve <PIN>` or the web UI). The token goes to the
  Keychain and the certificate fingerprint is pinned; a `401` deletes the
  token and the PC goes back to "à appairer".
- **Sunshine's pairing.** When Sunlight lists `sunshine_pairing` and
  serves the very certificate Moonlight pinned when it paired with that
  Sunshine host, Moonshine needs no PIN: it pins that certificate, answers
  the TLS client-certificate request with Moonlight's own identity
  (`client.p12`, read off the main thread) and sends no token; `GET /v1/me`
  confirms it ("Connecté via l'appairage Sunshine"). Otherwise, or when
  Sunshine does not know this device (`401`), a stored token, then the
  PIN. Unpaired later in Sunshine: back to "à appairer". Forgetting such a
  companion only stops using it here: unpairing is done in Sunshine.
- **Launching.** A Sunlight game is queued with `POST .../launch`, then
  Moonshine streams the Sunshine app Sunlight names (`Sunlight` by
  default), even when Sunshine also has an app of that name. Sunshine's
  app list is still fetched for that.
- **Desktop and Big Picture.** Buttons at the top of the Options tab, next
  to the PC button (Home shows neither). With a Sunlight that lists
  `shortcuts`, the buttons launch its shortcuts (`GET /v1/shortcuts`, provider
  `system`: `desktop`, `steam-bigpicture`) like a Sunlight game, and a
  button is hidden when its shortcut is missing (no Steam: no Big Picture).
  A running shortcut is closed without asking before another launch.
  Shortcuts (`"kind": "shortcut"`, provider `system`) and entries named
  Desktop, Bureau or Big Picture never appear in a game list. Without
  Sunlight, or with an older one, the buttons use Sunshine's Desktop and
  Big Picture apps.
- **Artwork.** Sunlight serves the artwork and metadata (SteamGridDB is
  set up on the PC). Moonshine's own SteamGridDB key, on the Sunshine page
  (Options, Sunshine), is for PCs that only have Sunshine: the page is
  greyed out and the app's own lookups stop while the PC's Sunlight is
  connected.
  - Screens that draw the game's name or logo next to or over a cover use
    the cover without its logo (`portrait_clean`), else the hero cropped
    to the cover's shape, else the regular cover: the launch screen, the
    game page's header and Home's hero (both only without a hero). Grids,
    rows and lists keep the regular cover, as Moonshine's own SteamGridDB
    lookups do.
  - Options, "Image des jeux": "Fond du jeu" (the hero, by default) or
    "Jaquette sans logo": in portrait, Home's hero and the game page's
    header then show the cover without its logo, framed on its subject,
    under the app's logo. Landscape keeps the hero, and so does a game
    without `portrait_clean`. Kept on the device.
- **Pinned and hidden games.** Home shows the pinned games (Sunlight's
  favorites) in a row, then every installed game in a grid. A long press on
  a game pins it or hides it from the library (needs `marks`).
- **Questions from the PC.** With `prompts`, a provider can ask something
  during an operation, for example where Steam should install a game.
  Moonshine reads the open questions on every connection
  (`GET /v1/prompts`) and follows `prompt.created` and `prompt.closed`. It
  shows them one at a time in a sheet: the title, the message, and the
  options with their detail. The recommended option is focused. Disabled
  options are greyed with their reason and cannot be chosen.
  - The controller moves with up and down. A chooses, B means "Plus tard".
  - Cancel (`POST .../cancel`) drops the operation. A `confirm` question
    has its own OK and Cancel options.
  - The answer goes to `POST .../answer`. The first device to answer wins.
  - When another device answers first, the sheet closes with a short note.
    A 409 `prompt_closed` closes it in the same way.
  - "Plus tard" leaves the question on the game page and its download card
    ("Choisir l'emplacement") until the next connection.
- **Downloads.** The progress comes from the server as it is: bytes,
  speed, time left. Verifying and committing count as 100 %. The server's
  `hint` is shown word for word on the game page and the download card.
  - A download the store client makes for a game (`"dependency": true`,
    for example Steam Linux Runtime) is never a card nor a game. It
    appears as "Installation de … (prérequis)" under the game named by
    `dependency_of`, or is hidden when no game is named.
  - Missing or odd fields in a download are left empty.
- **The PC waits on the user.** A banner on Accueil, Téléchargements and
  the game page lists, in this order:
  - downloads Sunlight flagged with `install.attention`, in any state
    (requested, queued, downloading, paused, uninstalling: an install, a
    cancel or an uninstall), with the server's `hint` or a default text
    ("Confirme l'annulation de … sur le PC");
  - open questions (`GET /v1/prompts`, `prompt.created`), also those put
    off or about no download; a tap opens the question again;
  - other downloads with a `hint`, such as Steam removing a game once no
    stream runs.

  A flag clears when the download changes state or disappears
  (`download.state`, `install.finished`, `install.expired`,
  `install.cancelled`, `uninstall.finished`, or a downloads list without
  it). The Downloads tab badge turns amber meanwhile.
  - A cancel keeps the download listed: `POST .../cancel` answers with
    the download, `uninstalling` while the store client removes the
    partial files, `not_installed` when the request was dropped. It shows
    as "Annulation" (a game never installed) or "Désinstallation", with
    the hint, until `install.cancelled` or `uninstall.finished`.
  - Demo: `-MoonshineDemo -MoonshineSunlight -MoonshineAttention` (Portal
    2's cancelled download waits for the stream to end, flagged);
    `-MoonshineRoute portal` opens its page.
- **Optional features.** Cancel, unpair, play history, favorites and hidden
  games, disk space and launch options are used only when `/v1/info` lists
  them in `features`, and actions a provider cannot do (pause, update for
  Steam) stay greyed.

Tests of the client: `cd Moonshine && swift test` (the Sunshine-pairing
tests start a fake TLS server with `/usr/bin/openssl` and `python3`, and
skip without them).

## Errors

Every action the user starts ends in a result or a popup, never in an
endless spinner. Sunshine's answers (serverinfo, applist, launch, resume,
cancel) and Sunlight's are classified in `Core/Sunlight/MoonshineErrors.swift`:
an empty, truncated or HTML body, a `status_code` other than 200, the HTTP
status, a timeout, a refused connection, a certificate or pairing problem,
Sunlight's error payloads, and a stream that fails to connect.

- **The popup** (`Views/ErrorSheet.swift`) shows the action and the PC
  ("Lancement de Hades · Mewenn"), a short French title, what to do,
  "Détails" (the request, `status_code`, HTTP status, parse error and the
  first bytes of the body), Réessayer when it can help, and OK. With a
  controller: up/down, A, B for OK, Y for the details. A failed launch or
  resume leaves the launch screen first; Moonlight's own alert is no
  longer shown under it.
- **A game that ends during its launch.** When Sunlight ends the session
  before the game is shown (`game.stopped`: `end_reason` `failed`, with
  `error_code` `steam_not_responding`, `steam_logged_off` or
  `start_timeout` and a localized `error`; or the game `exited`), the
  launch screen leaves at once and the popup says why ("Le jeu n'a pas
  démarré" with Sunlight's words, `error_code` in Détails, Réessayer).
  Polls of GET /v1/sessions back it up: a session gone for 5 s without
  the event ends the launch too, and a `game.stopped` up to 8 s after
  Sunshine closed the stream still opens the popup. Demo:
  `-MoonshineError steam|timeoutgame|exited`.
- **Background refreshes** (discovery, applist) do not open a popup: the
  host shows the problem in its status line and in a banner on Accueil,
  which goes away once a refresh works again.
- **Redémarrer Sunshine.** When Sunlight lists `sunshine_restart`,
  `GET /v1/sunshine` gives Sunshine's state, shown in the PC's menu, with
  a banner when it is `unhealthy`, `down` or `restarting`
  (`sunshine.status`). The popup of a Sunshine error, and the PC's menu,
  offer the restart: a confirmation, `POST /v1/sunshine/restart`, the
  progress (`sunshine.restarted`, or `GET /v1/sunshine` polled), then the
  PCs and games are refreshed and "Relancer <jeu>" is offered after a
  failed launch. Never while this device streams; greyed with Sunlight's
  `busy_reason` when `can_restart` is false.
- Demo: `-MoonshineDemo -MoonshineSunlight -MoonshineError
  empty|html|status|timeout|cert|notpaired|sunlight|stage|banner`, with
  `-MoonshineSunshine ok|unhealthy|busy` (Sunshine's state, and the
  restart offered), `-MoonshineRestartStep confirm|restarting|done` and
  `-MoonshineErrorDetails` (the details open).

## Demo mode

Debug builds accept `-MoonshineDemo` (fake PCs and games),
`-MoonshineRoute game|hosts|addHost|settings|artwork|bitrate|companion|sunlightGame|download|toInstall`,
`-MoonshineTab options|library|downloads`, `-MoonshineSearch`, `-MoonshineLaunch`, `-MoonshineSwitch`,
`-MoonshineRuntime` (with `-MoonshineSunlight`: Celeste waits for a Steam runtime),
`-MoonshinePrompt` (with `-MoonshineSunlight`: "where to install Celeste", answered locally),
`-MoonshinePromptLater` (the same question already put off; `-MoonshineRoute celeste` opens its page),
`-MoonshinePick N`, `-MoonshinePickPinned N`, `-MoonshineHeroStyle center|smart|cover`, `-MoonshineLandscape`, `-MoonshinePortrait` and `-MoonshineRotate`. Without `-MoonshineDemo` they open the screen with
the real PCs, to review it with real games. With real games,
`-MoonshineRoute game:steam/736260` opens that game's page and
`-MoonshineHero steam/736260` puts it in Home's hero (with
`-MoonshineLaunch`: its launch screen, nothing is launched;
`-MoonshineOffer notDetected|noAnswer|noDetection|gameStopped|detected:<probe>`
puts it in that state).
`-MoonshinePlay` really launches the hero's game (`-MoonshinePlay desktop`:
the Desktop button) to review the launch screen live; the console shows
its timeline (`Moonshine launch: …`).

With `-MoonshineDemo`, `-MoonshineSunlight` adds a paired Sunlight with
games in every state. `-MoonshineSunlightLive` uses a real Sunlight
instead (start it with a `sunshine_state.json` whose `root.uniqueid` is
`demo-1`). With it, `-MoonshineInstall provider/id` presses Install once
the game is listed, and `-MoonshinePad "SECONDS:down,a"` sends controller
presses after a delay. `-MoonshineAutoPair` shows a PIN as soon as it is found (`-MoonshineAutoPairCancel` also gives up 5 s later). `SUNLIGHT_LIVE_*` variables run the client tests against a live server (see `Tests/SunlightKitTests/SunlightLiveTests.swift`).

## Greyed features

Some things are drawn greyed and do nothing:

- Without Sunlight: the Downloads tab, the "À installer" filter and the
  Sunlight-only details of a game page.
- With Sunlight, when the provider or the server cannot do it: pause and
  resume, update, cancelling (servers without `cancel`), and choosing the
  library to install into (`install_library`).

## License

GPLv3, like Moonlight.
