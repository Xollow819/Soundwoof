<p align="center">
  <a href="https://github.com/Xollow819/Soundwoof">
    <img src="docs/assets/logo.png" width="140" height="140" alt="Soundwoof logo">
  </a>
</p>

<h1 align="center">Soundwoof</h1>
<p align="center"><strong>FXSound Alternative for Mac OS</strong></p>

<p align="center">
<a href="https://github.com/Xollow819/Soundwoof/releases"><img src="https://img.shields.io/github/v/release/Xollow819/Soundwoof?style=flat&colorA=111111&colorB=0891b2&label=release" alt="GitHub release"></a>
<a href="https://github.com/Xollow819/Soundwoof/releases"><img src="https://img.shields.io/github/downloads/Xollow819/Soundwoof/total?style=flat&colorA=111111&colorB=0891b2&label=downloads" alt="GitHub downloads"></a>
<a href="https://github.com/Xollow819/Soundwoof/stargazers"><img src="https://img.shields.io/github/stars/Xollow819/Soundwoof?style=flat&colorA=111111&colorB=0891b2&label=stars" alt="GitHub stars"></a>
<img src="https://img.shields.io/badge/macOS-14.2%2B%20(arm64)-111111?style=flat&colorA=111111&colorB=0891b2" alt="macOS 14.2+ Apple silicon">
<img src="https://img.shields.io/badge/Swift%20%2B%20C-Core%20Audio-111111?style=flat&colorA=111111&colorB=0891b2" alt="Swift and C Core Audio">
<img src="https://img.shields.io/badge/UI-Liquid%20Glass%20(macOS%2026%2B)-111111?style=flat&colorA=111111&colorB=0891b2" alt="Liquid Glass on macOS 26+">
</p>

<p align="center">
Native Apple silicon menu bar mixer and real-time audio studio.
</p>

<p align="center">
<b>Product Concept:</b> <a href="CONCEPT.md">CONCEPT.md</a> &nbsp;·&nbsp;
<b>Releases:</b> <a href="https://github.com/Xollow819/Soundwoof/releases">Download Soundwoof.app</a>
</p>

## Quick start

1. Download `Soundwoof-v0.1.0-arm64.dmg` from [GitHub Releases](https://github.com/Xollow819/Soundwoof/releases), open it, and drag `Soundwoof.app` into **Applications** (a `.zip` archive is also attached, or build locally with `./Scripts/build-app.sh`).
2. Open `Soundwoof.app` — a waveform icon appears in your macOS menu bar.
3. Play audio from two apps (for example Safari and Music or Spotify).
4. Click the Soundwoof menu bar icon and turn on the audio engine. Allow **System Audio Recording** if macOS prompts you.
5. Adjust per-app volume sliders, mute individual apps, switch output devices, compare **FX On / FX Off**, or click **Studio…** (`⌘E`) for full EQ and sound effects.

> [!NOTE]
> Local and release builds are ad-hoc signed (`-`) unless built with your own `SOUNDWOOF_SIGN_IDENTITY`.
> If macOS Gatekeeper blocks a downloaded release on first launch, right-click `Soundwoof.app` → **Open**, or run `xattr -cr /Applications/Soundwoof.app`.

> [!TIP]
> If an app stays in **Direct** mode after granting permission, open **Settings → System Audio Privacy Settings…** from Soundwoof, verify Soundwoof is enabled, and toggle the engine off and back on.

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg">
    <img src="docs/assets/how-it-works-light.svg" width="880" alt="Source apps are captured by Core Audio process taps with per-app gain and mute, processed through SoundwoofRT real-time C DSP (up to 31-band EQ, Bass, Clarity, Width, Ambience, Dynamics, Leveling, and Limiter), and routed to the selected macOS output with hardware Master or Managed Mix control.">
  </picture>
</p>

**Driverless Core Audio process taps.** Soundwoof uses Apple's Core Audio process tap API (macOS 14.2+) without installing a virtual audio kernel driver. When an app starts playing audio, Soundwoof probes whether the stream can be captured before routing it into the mixer. Apps that cannot be captured continue playing safely through their direct macOS output path.

**Real-time C DSP engine.** `SoundwoofRT` runs a lock-free C render callback with 12 ms parameter ramping, a triple-buffered atomic control exchange, up to 31 parametric peaking EQ bands, low/high shelves for Bass and Clarity, stereo width, stereo ambience delay, transient dynamics boost, loudness leveling, preamp, L/R balance, and a soft output limiter.

**Hardware Master or Managed Mix.** When the selected output supports hardware volume, **Master** controls the device directly. For fixed-volume outputs (such as optical, HDMI, or certain USB DACs), **Managed Mix** scales the level of the audio processed by Soundwoof.

**Instant A/B bypass.** Toggling **FX On / FX Off** (`⌘B`) smoothly crossfades the wet DSP chain while keeping your per-app mixer levels and output limiter intact. Turning the engine off restores direct macOS routing immediately.

## Features

| Area | What it includes |
| --- | --- |
| **Menu Bar Mixer** | Per-app volume sliders (`0–100%`), per-app mute, live `Managed` / `Direct` indicators, quick search (`⌘F`), **Reset All** / per-app reset, output device picker, Master / Managed Mix slider, and **FX On / FX Off** (`⌘B`) |
| **Soundwoof Studio** | 10-band default EQ (up to 31 bands for imported presets), interactive EQ curve, **Bass**, **Clarity**, **Ambience**, **Stereo Width**, **Dynamic Boost**, **Volume Leveling**, **Preamp** (`-12` to `+6 dB`), **L/R Balance**, preset manager, per-app routing view, and system settings |
| **Persistence & Login** | Saves per-app volumes, mute states, Managed Mix volumes, custom presets, and optional **Launch at Login** locally via `UserDefaults` and `SMAppService` — all audio stays on your Mac |
| **Native UI** | Built in SwiftUI + AppKit for Apple silicon (`arm64`) with **Liquid Glass** on macOS 26+ and native material fallbacks on macOS 14.2–25 |

## FxSound Presets

The **Preset** menu ships with **13 factory presets** from FxSound (`Flat` / Default, `General`, `Music`, `Voice`, `Volume Boost`, `Gaming`, `Classic Processing`, `Light Processing`, `Bass Boost`, `Streaming Video`, `Movies`, `TV`, and `Transcription`) alongside any custom presets you save (`⌘S` in Studio).

To import additional presets, open **Studio → Manage → Import Preset…** and choose one or more `.fac` files or a folder containing `.fac` files. Soundwoof parses band center frequencies, gains, EQ toggle state, and the five FxSound effect controls (`Clarity`, `Width`, `Ambience`, `Dynamics`, `Bass`), then renders them with Soundwoof's own DSP engine.

Original `.fac` files, upstream revision details, and the upstream GNU AGPL v3 license are preserved in [Resources/FxSound/NOTICE.txt](Resources/FxSound/NOTICE.txt) and [Resources/FxSound/LICENSE](Resources/FxSound/LICENSE).

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘E` | Open **Soundwoof Studio** |
| `⌘B` | Toggle **FX On / FX Off** (bypass) |
| `⌘F` | Toggle app search in the menu bar panel |
| `⌘S` | Save current settings as a custom preset (in Studio) |
| `⌘Q` | Quit Soundwoof (via the **Settings** menu) |

## Build from source

Requires an **Apple silicon** Mac (`arm64`) with **macOS SDK 26 or newer** (Xcode or Command Line Tools). The compiled bundle targets **macOS 14.2+**.

```sh
./Scripts/build-app.sh
open dist/Soundwoof.app
```

To also package a drag-to-Applications `.dmg` into `dist/`:

```sh
./Scripts/build-dmg.sh
```

To sign with your own code-signing identity instead of ad-hoc signing (`-`):

```sh
SOUNDWOOF_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./Scripts/build-app.sh
```

## Architecture

| Path | Role |
| --- | --- |
| `Sources/SoundwoofRT/Audio.c` | Real-time Core Audio process-tap ring buffers, linear resampling, and `AudioUnit` output mix |
| `Sources/SoundwoofRT/Effects.c` | Lock-free C DSP chain (biquad EQ, Bass/Clarity shelves, Width, Ambience, Dynamics, Leveling, Limiter) |
| `Sources/Soundwoof/AudioHardware.swift` | Core Audio HAL device, process, and hardware volume enumeration |
| `Sources/Soundwoof/AudioController.swift` | Process tap lifecycle, aggregate device management, and active stream probing |
| `Sources/Soundwoof/MixerModel.swift` | Observable app state, per-app persistence, preset management, and Launch at Login |
| `Sources/Soundwoof/FxSoundPreset.swift` | `.fac` preset parser and factory preset loader |
| `Sources/Soundwoof/Views/` | `MixerView`, `StudioView`, and `SoundwoofTheme` (Liquid Glass + macOS 14.2+ fallbacks) |

## License & Credits

- Factory `.fac` presets under `Resources/FxSound/Factsoft/` originate from [fxsound2/fxsound-app](https://github.com/fxsound2/fxsound-app) and are distributed under the GNU Affero General Public License v3 ([Resources/FxSound/LICENSE](Resources/FxSound/LICENSE); details in [Resources/FxSound/NOTICE.txt](Resources/FxSound/NOTICE.txt)).
- Product concept and roadmap notes are in [CONCEPT.md](CONCEPT.md).
