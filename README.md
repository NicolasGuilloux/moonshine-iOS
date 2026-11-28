# Moonshine

[![CI](https://github.com/NicolasGuilloux/moonshine-iOS/actions/workflows/ci.yml/badge.svg)](https://github.com/NicolasGuilloux/moonshine-iOS/actions/workflows/ci.yml)

Moonshine is a controller-first, library-oriented iOS client for
[Sunshine](https://github.com/LizardByte/Sunshine). It is a fork of
[Moonlight for iOS/tvOS](https://github.com/moonlight-stream/moonlight-ios):
it keeps Moonlight's streaming engine and replaces its interface with a
game library you can drive entirely with a controller, in portrait or
landscape, with SteamGridDB artwork.

With [Sunlight](https://github.com/NicolasGuilloux/sunlight) running next
to Sunshine on the PC, Moonshine also shows every owned game, installs and
uninstalls games, and follows downloads.

The interface, its controls and its debug options are described in
[Moonshine/README.md](Moonshine/README.md).

## Install

Moonshine is not on the App Store. Every push to `main` builds an unsigned
IPA, published as a GitHub pre-release; AltStore and SideStore re-sign it
with your own Apple ID. Add this source in AltStore or SideStore:

```
https://nicolasguilloux.github.io/moonshine-iOS/altstore-source.json
```

## Building

* Install Xcode from the [App Store page](https://apps.apple.com/us/app/xcode/id497799835)
* Run `git clone --recursive https://github.com/NicolasGuilloux/moonshine-iOS.git`
  * If you've already cloned the repo without `--recursive`, run `git submodule update --init --recursive`
* Open `Moonshine.xcodeproj` in Xcode
* To run on a real device, you will need to locally modify the signing options:
    * Click on "Moonshine" at the top of the left sidebar
    * Click on the "Signing & Capabilities" tab
    * Under "Targets", select "Moonshine" (for iOS/iPadOS) or "Moonshine TV" (for tvOS)
    * In the "Team" dropdown, select your name. If your name doesn't appear, you may need to sign into Xcode with your Apple account.
    * Change the "Bundle Identifier" to something different. You can add your name or some random letters to make it unique.
    * Now you can select your Apple device in the top bar as a target and click the Play button to run.

From the command line:

```sh
xcodebuild -project Moonshine.xcodeproj -scheme Moonshine -configuration Debug \
  -sdk iphonesimulator build
```

## License

GPLv3, like Moonlight (see [LICENSE.txt](LICENSE.txt)). Moonlight is made
by the [Moonlight Game Streaming Project](https://moonlight-stream.org).
