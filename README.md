# Keychron Spotify Visualizer

Sync a wired Keychron Q1's backlight with Spotify on macOS. Spotify's backdrop sets the resting color. By default, bass hits change brightness while the track color stays fixed. Set a positive hue limit to blend toward Spotify’s second backdrop shade on bass hits. The light then fades back to the resting color.

## Requirements

- macOS 14.2 or later and Xcode Command Line Tools (`xcode-select --install`).
- Spotify desktop playing audio on the Mac for beat mode.
- A wired Keychron Q1 V2 ANSI knob model with USB ID `3434:0107` and VIA protocol v10. Other models and firmware versions have not been verified. Use a solid RGB effect for the artwork color to show clearly.

## Install and use

```sh
./install.sh
```

Allow the macOS prompts for Spotify automation and audio capture if they appear. The artwork sync starts at login and checks for a new track roughly every four seconds. It reads both backdrop shades from Spotify's public embed, uses the main shade by default, picks the hue closest to a prominent cover-art color when the shades differ substantially, and boosts muted colors so they show on the keyboard. With a fixed track color, it uses the more saturated Spotify shade when both shades share the same hue. When only one shade is usable, beat mode pulses that shade. If the backdrop is neutral or unavailable, it picks a cover-art accent, with blue as the final fallback. Pausing Spotify leaves the last color in place.

Double-click **Toggle Keychron Beat.command** to start or stop beat mode. Start Spotify playback first. Beat mode runs on demand and may need restarting after Spotify restarts. Mac sleep turns the keyboard lights off, and wake restores brightness. A normal stop restores the resting color and the configured stop brightness.

Spotify is read locally using AppleScript. The sync reads the backdrop color from the public Spotify embed for the current track. When needed, it fetches cover art from Spotify's CDN and samples it on the Mac. Beat mode captures only Spotify audio using a private Core Audio tap, with audio analysis in memory. VIA writes are sent to the keyboard over USB without a save-to-flash command.

## Configure the lights

Edit `~/Library/Application Support/Spotify Keychron/config.json`. The installer creates it on first use and preserves edits on reinstall. [config.example.json](config.example.json) contains the current defaults. You can also use a partial JSON object. Missing settings inherit defaults.

For example, this gives the keys a brighter resting glow, gentler peaks, and a narrower color swing.

```json
{
  "restingBrightness": 165,
  "peakBrightness": 215,
  "minimumHitStrength": 0.08,
  "maximumHueShiftDegrees": 8
}
```

Run `./install.sh` to validate and apply changes. This also restarts beat mode if it was running. For terminal experiments, set `KEYCHRON_CONFIG` to a different JSON file and pass `--check-config` to either executable to validate it without accessing Spotify or the keyboard.

| Settings | Effect |
| --- | --- |
| `colorSource` | Use `spotify` for the track backdrop, `artwork` for a cover-art accent, or `fixed` for a single color while Spotify plays. |
| `fallbackColor` | Object with `hue` and `saturation`, each 0–255. Used for fixed mode and missing or neutral artwork. |
| `maximumHueShiftDegrees`, `matchArtwork` | Limit the bass color swing (0–180°) and choose whether artwork breaks ties between distant backdrop hues. |
| `minimumSaturation`, `neutralSaturationThreshold` | Boost usable shades to a saturation of at least 0–255. The threshold (0–1) filters near-gray Spotify backdrop shades before boosting. |
| `artworkPollSeconds` | Seconds between playback checks (0.5–120). |
| `restingBrightness`, `peakBrightness`, `stopBrightness` | Brightness values from 0–255. Resting must be at or below peak. Equal resting and peak values allow color-only pulses. |
| `kickFocus`, `bassGlowStrength` | Set `kickFocus` to true to reserve brighter flashes for bass hits with a sharp attack. Raise `bassGlowStrength` from 0 to add a steady glow under sustained bass (0–1). |
| `bassCutoffHz`, `noiseFloor` | Low-pass cutoff (20–500 Hz) and minimum bass signal (0–1) for triggering hits. |
| `onsetRatio`, `prominenceRatio` | Required rise against recent bass and its longer-term average (1–5). Higher thresholds trigger fewer hits. |
| `hitSpacingMs`, `hitHoldMs` | Minimum spacing between hits (30–2000 ms) and initial accent hold (0 through the spacing). Timing resolves to the nearest 33 Hz update. |
| `minimumHitStrength`, `strengthMemorySeconds` | Weakest accepted accent (0–1) and half-life of the recent peak used for scaling (0.2–120 seconds). |
| `attack`, `release`, `decay` | Attack and release set the fraction of the distance to the target covered per tick (0.01–1). Decay is the fraction of accent retained per tick (0–0.999). |
| `maxRisePerTick`, `maxFallPerTick` | Limit the brightness change per tick to 1–255 units. Smaller steps soften the pulse. |
| `keyboardVendorID`, `keyboardProductID` | USB IDs as decimal integers (0–65535). Both helpers use the selected device. Other boards must support the same VIA v10 RGB commands and HID report format. |

To use the kick-focused strobe, add these values to your config. This keeps a dim glow during sustained bass and reserves the brightest flashes for kicks with a sharp attack.

```json
{
  "kickFocus": true,
  "bassGlowStrength": 0.24,
  "restingBrightness": 26,
  "peakBrightness": 255,
  "minimumHitStrength": 0.05,
  "attack": 1,
  "release": 1,
  "decay": 0.20,
  "hitHoldMs": 91,
  "maxRisePerTick": 255,
  "maxFallPerTick": 255
}
```

## Run in a terminal

```sh
make
./build/spotify-keychron "$PWD/build/keychron-color" --once
./build/keychron-beat
```

Press Control-C to stop beat mode. Pass `--test` for an eight-second audio and brightness diagnostic.

## Disable artwork sync

```sh
launchctl bootout "gui/$(id -u)/local.spotify-keychron"
mv "$HOME/Library/LaunchAgents/local.spotify-keychron.plist" "$HOME/Library/Application Support/Spotify Keychron/"
```


## References

- LedFx’s frequency bands inspired separating the sustained bass glow from sharper attacks. The visualizer uses its own Swift filters. [LedFx Melbanks Architecture](https://docs.ledfx.app/en/v2.2.1/developer/melbanks.html)
- librosa’s onset-strength documentation informed using a rise in energy to detect attacks. The visualizer compares live bass and upper-frequency energy against their recent levels. [librosa onset strength](https://librosa.org/doc/main/generated/librosa.onset.onset_strength.html)
- OpenRGB’s Keyboard Visualizer provided a reference for combining a background glow with an audio-reactive effect. [Keyboard Visualizer settings and effects](https://github.com/CalcProgrammer1/KeyboardVisualizer#settings)
- The macOS sleep hook uses IOKit power notifications and acknowledges the sleep request after sending the brightness command. [Apple sleep and wake notifications](https://developer.apple.com/library/archive/qa/qa1340/_index.html)
