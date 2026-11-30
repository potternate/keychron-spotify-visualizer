# Keychron Spotify Visualizer

Sync a wired Keychron Q1's backlight with Spotify on macOS. Cover art sets the color. Beat mode varies the whole keyboard's brightness with Spotify's bass.

## Requirements

- macOS 14.2 or later and Xcode Command Line Tools (`xcode-select --install`).
- Spotify desktop playing audio on the Mac for beat mode.
- A wired Keychron Q1 V2 ANSI knob model with USB ID `3434:0107` and VIA protocol v10. Other models and firmware versions have not been verified. Use a solid RGB effect for the artwork color to show clearly.

## Install and use

```sh
./install.sh
```

Allow the macOS prompts for Spotify automation and audio capture if they appear. The artwork sync starts at login and checks for new cover art roughly every four seconds. Desaturated covers map to white. Pausing Spotify leaves the last color in place.

Double-click **Toggle Keychron Beat.command** to start or stop beat mode. Start Spotify playback first. Beat mode runs on demand and may need restarting after Spotify restarts. It returns brightness to maximum on a normal stop.

Spotify is read locally using AppleScript. The sync fetches art from Spotify's CDN and samples it on the Mac. Beat mode captures only Spotify audio using a private Core Audio tap, with audio analysis in memory. VIA writes are sent to the keyboard over USB without a save-to-flash command.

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
