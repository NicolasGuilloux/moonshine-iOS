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
- `Views/`: library, game page, PCs, pairing, add a PC (on-screen keyboard),
  settings, bitrate.
- `Bridge/`: Objective-C helpers. `MSStreamConfigFactory` builds the stream
  configuration (ported from `MainFrameViewController`) and creates the
  stream view controller, whose header cannot be in the bridging header.

## Controls

| Button | Menus |
|---|---|
| D-pad, left stick | Move |
| A | Open, choose |
| B | Back |
| X | Library: play right away |
| Y | Library: PCs |
| L1 / R1 | Library: previous / next PC; bitrate: -10 / +10 Mb/s |
| Menu | Settings |

The bitrate is fixed when a stream starts (moonlight-common-c has no way
to change it during a stream).

## Demo mode

Debug builds accept `-MoonshineDemo` (fake PCs and games),
`-MoonshineRoute game|hosts|addHost|settings|bitrate` and
`-MoonshineLandscape`, to work on the interface without a PC.

## License

GPLv3, like Moonlight.
