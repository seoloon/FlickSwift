<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/flick-wordmark.svg">
    <img src="docs/assets/flick-wordmark-light.svg" alt="Flick" width="360">
  </picture>
</p>

<h3 align="center">A native player for Jellyfin and Plex, on iPhone, iPad, Apple TV and Mac.</h3>

<p align="center">
  Every server in one library. Real Direct Play, HDR and Dolby Vision.<br>
  An interface made for the hand, the desk and the couch.
</p>

<p align="center">
  <img alt="iOS and iPadOS 26" src="https://img.shields.io/badge/iOS%20%2F%20iPadOS-TestFlight-0a84ff?style=flat-square&logo=apple&logoColor=white">
  <img alt="tvOS 26" src="https://img.shields.io/badge/tvOS-TestFlight-0a84ff?style=flat-square&logo=appletv&logoColor=white">
  <img alt="macOS 26" src="https://img.shields.io/badge/macOS-TestFlight-0a84ff?style=flat-square&logo=apple&logoColor=white">
  <img alt="Built with SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-f05138?style=flat-square&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License: MPL-2.0" src="https://img.shields.io/badge/license-MPL--2.0-blue?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/assets/flick-banner.png" alt="Flick: a shelf of posters, one lifted in focus, with a Resume bar under it" width="100%">
</p>

---

## Why Flick

Most media clients make your server do the work: what the app cannot play, the
server transcodes. Flick plays the file the way it is stored. It carries two
engines, **mpv** for everything (MKV, DTS, PGS, ASS) and **Apple's own player**
when it brings something more (Dolby Vision, HDR, Atmos, Picture in Picture,
AirPlay), and it picks the right one for each file.

The result: the file you stored is the file you watch.

This is the Apple version of [Flick Desktop](https://github.com/seoloon/flick_desktop),
rewritten in Swift.

## Highlights

### 🗂️ One library, all your servers
Connect as many **Jellyfin** and **Plex** servers as you like. Flick merges
them into a single library, with one Home and one search. A film that lives on
two servers shows up once, and a server that goes offline never blocks the
others.

### 🎬 Playback that respects the file
- **Direct Play first.** The one exception is AirPlay: when the receiver
  cannot play a file, your server is asked for a stream it can.
- **Two engines, one player.** mpv or Apple's player, chosen for you, with the
  same controls. *Always mpv* is one setting away.
- **HDR10, HLG and Dolby Vision.** Real Dolby Vision goes to a capable display
  through Apple's player when the file allows it; otherwise mpv reshapes it.
- **AirPlay**, Picture in Picture, and a mini player on the Mac.
- **ASS and PGS subtitles** rendered exactly, chapters, **Skip Intro, Recap and
  Credits**, and **Up Next**.
- **It explains itself.** Every playback decision comes with its reason.

### 📺 Flick Frame, the TV mode
On Apple TV, this is Flick. On Mac and iPad, one button turns the app into the
same full-screen, ten-foot interface, with a tab bar, large artwork and
focus-driven navigation for a **remote, a gamepad or the keyboard**.

### 🍿 Watch Together
With a [Flick Server](https://github.com/seoloon/flick_server), watch the same
film in the same room from different homes: playback kept in step, a room code
to share, and a chat over the picture.

### ⬇️ Downloads
Through your Flick Server, keep films and episodes on an iPhone, iPad or Mac
and watch them offline.

### 👥 Who's watching?
Profiles for the whole household, built on your servers' own users or on
Flick's. The animated profile picker comes with an optional **PIN**, personal
settings for each profile, and a quick switch.

### ⭐ Favourites and Watchlist
Jellyfin favourites and your **Plex Watchlist** gathered in one place.

### 🎭 People
Pick an actor or a director to see a biography and photo from **TMDB**, every
title of theirs across all your servers, and what else they are known for.

### ✨ The little things
- **Continue Watching** and **Next Up** on Home.
- Ambient light taken from the artwork.
- Native glass, and it can be turned off.

## Private by design

- **No telemetry.** Flick talks to your servers, to your Flick Server if you
  add one, to plex.tv for Plex accounts, and to TMDB only if you add a key.
- **No password is ever stored.** Jellyfin trades it once for a token, and
  Plex signs in with a PIN.
- **Credentials stay in the system Keychain**: server tokens, Plex accounts,
  the TMDB key.
- **Profile PINs** are hashed with Argon2id. Wrong guesses lock the profile
  for longer and longer.

## Platforms

| Platform | Status |
|---|---|
| **iPhone / iPad** (iOS and iPadOS 26) | 🧪 TestFlight |
| **Apple TV** (tvOS 26) | 🧪 TestFlight |
| **Mac** (macOS 26) | 🧪 TestFlight |
| **App Store** | 🗺️ Next |

## Build it yourself

You need a Mac with Xcode 26 or later.

```sh
scripts/run.sh mac       # or iphone, ipad, tv: builds and launches, unsigned
scripts/test.sh          # the package tests
scripts/build-all.sh     # every platform
```

The code is one Swift package, `Packages/FlickKit`, under a single
multiplatform app target.

## Honest limits

- **No TrueHD or DTS-HD passthrough.** Apple platforms cannot bitstream them;
  they are decoded to multichannel PCM.
- **Dolby Vision depends on the file.** Profile 7's enhancement layer is not
  applied.
- **No downloads on Apple TV.**
- **No Chromecast.** AirPlay only.
- **Watch Together and downloads need a Flick Server.**

## Built with

[SwiftUI](https://developer.apple.com/swiftui/) ·
[mpv](https://mpv.io) via [MPVKit](https://github.com/mpvkit/MPVKit) (libmpv, libplacebo, FFmpeg) ·
AVFoundation ·
[swift-sodium](https://github.com/jedisct1/swift-sodium)

## License

Flick is free software under the [Mozilla Public License 2.0](LICENSE). The
licenses of the libraries it ships are in the app, under *About*.

Flick is an independent project. It is not affiliated with Apple, Jellyfin,
Plex or TMDB. Person data and images come from TMDB:

<a href="https://www.themoviedb.org"><img alt="TMDB" src="https://www.themoviedb.org/assets/2/v4/logos/v2/blue_short-8e7b30f73a4020692ccca9c88bafe5dcb6f8a62a4c6bc55cd9ba82bb2cd95f6c.svg" height="14"></a>
&nbsp;This product uses the TMDB API but is not endorsed or certified by TMDB.

## Notes from the dev

Built with Claude, fully brainstormed and thought by a human
