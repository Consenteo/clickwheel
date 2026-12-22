<p align="center">
  <img src="docs/hero.jpg" alt="Six Clickwheel players in gold, blue, black, silver, red and green, each showing a different screen">
</p>

<h1 align="center">Clickwheel</h1>

<p align="center">
  <b>The click wheel is back, and it lives on your Mac's desktop.</b><br>
  A pocket music player with no window around it. It plays Spotify, Apple Music and your own files.
</p>

<p align="center">
  <a href="https://github.com/Consenteo/clickwheel/actions/workflows/build.yml"><img src="https://github.com/Consenteo/clickwheel/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-1d1d1f" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-no%20dependencies-F05138" alt="Swift, no dependencies">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f5d50" alt="MIT license"></a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="720" alt="Turning the wheel through Cover Flow, starting a song, changing the volume and switching colours">
</p>

## What it does

- **Turn the wheel with your trackpad.** Two fingers anywhere on the device, and every click lands in your fingertips. Flick, and a long list keeps ticking past.
- **Drop music on it.** A Spotify link, a song, or a whole folder. That is all the syncing there is.
- **It behaves like an object.** The device is modelled and rendered in Blender. Its reflections move when you carry it across the screen, and the wheel tilts under each press.
- **All the old habits work.** Cover Flow, scrubbing, shuffle, the big letter when you scroll fast, and hold Play to sleep.
- **Six colours.** Black, silver, red, blue, gold and green.

<p align="center">
  <img src="docs/screens.jpg" alt="The welcome screen, the controls guide, the volume in Now Playing, and Cover Flow">
</p>

## Get it

You need macOS 15 or later and Xcode 26 or later.

```sh
git clone https://github.com/Consenteo/clickwheel.git
cd clickwheel
script/build.sh
open build/Clickwheel.app
```

Drag `build/Clickwheel.app` to Applications to keep it. The first time it talks to Spotify or Music, macOS asks for your permission.

Just curious? This runs it with an invented library and needs no account:

```sh
build/Clickwheel.app/Contents/MacOS/Clickwheel --demo
```

## Music

| Source | How it works |
| --- | --- |
| **Spotify** | Plays through the Spotify app. Drag a playlist, album, artist or song from Spotify onto the device, or copy its link and press <kbd>⌘</kbd><kbd>V</kbd>. No sign-in needed. |
| **Apple Music** | Shows your library's playlists, artists, albums and songs, and plays them through the Music app. |
| **Music files** | Drop songs or folders on the device and it plays them itself. Folders become playlists. Files stay where they are. Media keys work too. |

Want your *whole* Spotify library listed? Spotify only allows that for an app registered to you, so it is an optional two-minute setup under **Settings › Full Spotify Library**.

## Controls

| | Mouse and trackpad | Keyboard |
| --- | --- | --- |
| **Turn the wheel** | Scroll or twist with two fingers, or drag around the ring | <kbd>↑</kbd> <kbd>↓</kbd> |
| **Open, choose** | Click the centre button, or swipe left | <kbd>Return</kbd> |
| **Back** | Click MENU, or swipe right. Hold it for the main menu | <kbd>Esc</kbd> |
| **Play, pause** | Click ⏯. Hold it to sleep | <kbd>Space</kbd> |
| **Skip** | Click ⏮ ⏭. Hold to run through the song | <kbd>⌘</kbd><kbd>←</kbd> <kbd>⌘</kbd><kbd>→</kbd> |
| **Jump down a list** | | Type a name |
| **Colour, size, more** | Right-click | |

While a song plays, the wheel is the volume. The centre button steps through scrubbing, shuffle and repeat. Drag the body to move the device.

## Privacy

There is no account, no analytics and no server of ours. Clickwheel goes online only to fetch names and covers from Spotify, and to list your Spotify library if you connect it. That sign-in is read-only and its token stays in your Keychain.

## How it is made

<p align="center">
  <img src="docs/detail.jpg" alt="A close-up of the black and red players in dark studio light">
</p>

The device is a [Blender scene written in Python](blender/ipod.py), built at real size in millimetres. It renders the body, the wheel under each of its five presses, and five passes lit by a single strip light. The app fades between those passes as the device moves, so the metal catches the light.

The screen is SwiftUI, drawn on a 320 × 240 grid. Its silver highlight bar is cut from the render of the silver body. Everything else is AppKit and Core Animation, in about 3,400 lines of Swift with no dependencies.

## Make it better

Ideas, bug reports and pull requests are welcome. A new colour is one line in a table and a minute of rendering, which makes a good first contribution. [CONTRIBUTING.md](CONTRIBUTING.md) shows how to do that and how to add a music source.

## Credits

Made by [Consenteo](https://consenteo.com). The wheel's tick comes from [Kenney's Interface Sounds](https://kenney.nl/assets/interface-sounds) (CC0). The albums, artists and covers in the pictures are invented.

Released under the [MIT License](LICENSE).

<sub>Clickwheel is an independent fan project. It is not made by, endorsed by or connected to Apple or Spotify. iPod, Apple Music, Cover Flow and Mac are trademarks of Apple Inc. Spotify is a trademark of Spotify AB.</sub>
