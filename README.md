# OpenSpatial

<img src=".github/assets/appicon.png" alt="OpenSpatial logo" width="128" align="left">

<p><strong>Spatial Audio for Mac on any headphones.</strong></p>
<p>OpenSpatial turns the headphones you already have, wired or wireless, into 7.1.4 surround with head tracking. It works with every app on your Mac: movies, games and music.</p>
<p>
  <a href="https://github.com/dortanes/openspatial/releases/latest"><img src="https://img.shields.io/github/v/release/dortanes/openspatial?logo=github&amp;color=blue" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue.svg" alt="GPL-3.0 license"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple&amp;logoColor=white" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&amp;logoColor=white" alt="Native Swift">
</p>
<p>
  <a href="#features">Features</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#download">Download</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#credits">Credits</a> ·
  <a href="#support-openspatial">Support</a>
</p>

<br clear="left">

<p align="center"><img src=".github/assets/screenshot.webp" alt="The OpenSpatial 3D view: speakers around the listener, playing" width="100%"></p>

## Features

- **Any headphones, any app.** Wired or wireless, over-ear or in-ear; browsers, players, games and music apps.
- **Twelve channels, 7.1.4.** Apps see a 12-channel output: seven speakers around you, a subwoofer and four above. The ones above play the overhead sound of Dolby Atmos in Apple Music.
- **Netflix in 5.1.** Netflix sends Safari only stereo. The Safari extension that comes with OpenSpatial gets the 5.1 track, from Atmos titles too.
- **Native, top to bottom.** Written in Swift, with its own Core Audio driver and AI that runs on the Neural Engine through Core ML.
- **Speakers that stay put.** With head tracking on, your Mac's camera follows your head, so the front stays in front.
- **Surround from stereo.** Stereo spreads to every speaker, the four above you included, and 5.1 gets its missing back speakers.
- **AI surround.** Pulls the voice out of stereo and puts it in front of you, the way a center speaker does in a cinema.
- **Karaoke mode.** Takes the voice out of stereo music and leaves the rest playing.
- **Hear with your ears.** Play a test sound that walks around you and pick, from nine heads, the one that places it right.
- **Pick the room.** Two studio control rooms, a small and a large concert hall, or no room at all.
- **Clear voices, even loudness.** Voice Booster keeps speech above music and effects, and Stabilizer evens out whispers and explosions. You can also boost quiet apps and shape the tone.
- **See the sound.** A live map in the menu bar panel shows which speakers are playing, and the 3D view shows them in the room.
- **Works with Wine.** Windows games play in full 7.1.

## Screenshots

<table>
  <tr>
    <td><img src=".github/assets/settings-sound.png" alt="Sound settings: output device, fill empty speakers, AI surround, effects and tone"></td>
    <td><img src=".github/assets/settings-speakers.png" alt="Speaker settings: level, solo and mute for every speaker"></td>
    <td><img src=".github/assets/settings-head-tracking.png" alt="Head tracking settings: camera, frame rate and turn amplification"></td>
  </tr>
  <tr>
    <td><img src=".github/assets/settings-permissions.png" alt="Permissions: microphone and camera"></td>
    <td><img src=".github/assets/settings-about.png" alt="About: version, links and notices"></td>
    <td></td>
  </tr>
</table>

## Download

Get the latest version from [Releases](https://github.com/dortanes/openspatial/releases/latest). It needs a Mac with Apple silicon and macOS 15 or later.

## Get started

1. Move OpenSpatial to Applications and open it. Its icon appears in the menu bar.
2. On first launch, OpenSpatial installs its audio driver and asks for your password.
3. Allow the microphone when macOS asks: it is how OpenSpatial hears your apps. macOS asks for the camera when you turn on head tracking.
4. Click the menu bar icon, open **Settings**, and choose your headphones under **Sound → Output device**.
5. Play anything. The menu bar panel shows what is playing and lets you turn spatial sound, AI surround, karaoke mode and head tracking on and off.
6. For Netflix in 5.1, click **Open in Safari** in **Settings → Sound**, turn on OpenSpatial, then allow it on netflix.com and reload the page.

Tips:

- Turn on **Open at login** in **Settings → General** to have OpenSpatial running after every restart.
- **AI surround** delays stereo by 1, 1.5 or 2 seconds, chosen in Settings; a longer delay separates the voice more cleanly. Video players that read the device's latency, such as QuickTime and Safari, delay the picture to match. Turn it off for games and calls.
- **Karaoke mode** works with stereo and needs **Fill empty speakers** and **AI surround** turned on in **Settings**.
- If the front isn't where your screen is, look at the screen and click **Center on current position** in **Settings → Head tracking**.
- **Settings → Speakers** plays each speaker on its own, so you can check where it sits and set its level.
- **3D view** in the menu bar panel shows the room live.
- If sound seems inside your head or the front sounds behind you, open **Settings → Head**, click **Play** and switch heads with the arrow keys until each burst comes from its speaker.
- For Atmos in Apple Music, set **Dolby Atmos** to **Always On** in Apple Music's **Settings → Playback**.
- For Windows games in 7.1, set **Channel layout** to **Windows** in **Settings → Speakers**. Then open the bottle's Wine configuration, go to **Audio**, select OpenSpatial under **Speaker configuration** and set **Speakers** to **7.1 Surround**. This needs Wine 11.7 or later and has been tested only with CrossOver Preview.

## Privacy

Sound and camera frames never leave your Mac, and camera frames are never stored. OpenSpatial goes online only to download the AI surround model when you turn it on, and a room or a head when you choose it. The Safari extension runs only on netflix.com and changes nothing but the sound format Netflix is asked for. Without the camera, everything but head tracking works.

## Build from source

You need Xcode 26 or later and [uv](https://docs.astral.sh/uv/).

```sh
git clone https://github.com/dortanes/openspatial.git
cd openspatial
app/build.sh                  # app in app/build/OpenSpatial.app
open app/build/OpenSpatial.app
```

[CONTRIBUTING.md](CONTRIBUTING.md) covers what the build downloads, signed builds and releases.

## Credits

- Audio driver: [BlackHole](https://github.com/ExistentialAudio/BlackHole) by Existential Audio, GPL-3.0.
- Rooms: WDR Spatial Audio Impulse Response Compilation by TH Köln (P. Stade, B. Bernschütz, M. Rühl, 2012), and for No room and the height speakers the Neumann KU 100 far-field HRIRs by B. Bernschütz, TH Köln, both [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/), from the [SOFA database](https://sofacoustics.org/data/database/thk/); converted, equalized, re-aimed around the listener and shortened.
- Heads: [ARI HRTF database](https://sofacoustics.org/data/database/ari/) by the Acoustics Research Institute, Austrian Academy of Sciences, [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/); picked, interpolated to every degree, equalized and shortened.
- AI surround model: [HT-Demucs](https://github.com/facebookresearch/demucs) by Meta Platforms, MIT.

## Community

Report bugs and suggest features in [Issues](https://github.com/dortanes/openspatial/issues). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Support OpenSpatial

OpenSpatial is free and built in spare time. If it is useful to you, a donation helps keep it going. All the ways to donate are at [anthy.net/donate](https://anthy.net/donate).

## License

Copyright © 2026 dortanes.

OpenSpatial is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License v3.0](LICENSE) as published by the Free Software Foundation.

---

<p align="center">
  If OpenSpatial makes your headphones sound bigger, please <a href="https://github.com/dortanes/openspatial">⭐ star the repository</a>.<br>
  It helps others find the project and keeps development going.
</p>
