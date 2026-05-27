# MenuBar Audio Monitor

A small macOS menu bar app that forwards audio from a selected input device to a selected output device in real time.

The original use case is monitoring **BlackHole 2ch** into a real output device as a workaround for FaceTime audio ducking.

![MenuBar Audio Monitor screenshot](screenshot.png)

## Open source status

This project is set up for public source release:

- MIT licensed
- no checked-in Apple Developer Team ID, provisioning profiles, certificates, or personal Xcode user data
- local/ad-hoc signing by default for source builds
- privacy policy, security reporting notes, contribution guidelines, and GitHub issue/PR templates included

## What it does

- Lives only in the macOS menu bar
- Selects any Core Audio input device
- Selects any Core Audio output device
- Forwards/monitors input audio to output audio
- Provides per-app monitor boost from `0.1x` to `50x`
- Shows an approximate current buffer latency while monitoring
- Persists the last selected input, output, and boost value
- Refreshes device lists when audio devices are added or removed

It does **not** record audio, create virtual devices, automate FaceTime, or change your system output volume.

## Common setup: BlackHole 2ch + FaceTime ducking workaround

1. Install [BlackHole 2ch](https://existential.audio/blackhole/) if you do not already have it.
2. Route the audio you want to hear into **BlackHole 2ch**:
   - either set macOS **System Settings > Sound > Output** to `BlackHole 2ch`, or
   - set only specific apps to output to `BlackHole 2ch` if the app supports choosing an output device.
3. Open **MenuBar Audio Monitor**.
4. In the menu bar popup:
   - **Input**: `BlackHole 2ch`
   - **Output**: your real speakers/headphones/audio interface
5. Turn the switch on.
6. Adjust **Boost** if the monitored signal is too quiet or too loud.

Tip: headphones are recommended. Forwarding a live microphone to speakers can create feedback.

## Installation

If you have a built `MenuBarAudioMonitor.dmg`:

1. Open the DMG.
2. Drag `MenuBarAudioMonitor.app` to `/Applications`.
3. Launch the app.
4. Grant microphone permission when macOS asks. This permission is required for Core Audio input capture, including virtual inputs such as BlackHole.

If permission was denied, enable it in:

`System Settings > Privacy & Security > Microphone > MenuBarAudioMonitor`

## Usage

Click the waveform icon in the menu bar:

- **Input**: audio source to monitor
- **Output**: destination device to play through
- **Boost**: monitor gain
- **Switch**: start/stop forwarding
- **Quit**: exit the app

When no device is explicitly selected, the app uses **System Default** and resolves it to the current default Core Audio device.

## Build from source

Prerequisites:

- macOS 13 Ventura or newer
- Xcode
- Optional: [BlackHole](https://github.com/ExistentialAudio/BlackHole) for virtual audio routing

Build with Xcode:

1. Open `MenuBarAudioMonitor.xcodeproj`.
2. Select the `MenuBarAudioMonitor` scheme.
3. Build and run.

The checked-in project intentionally uses local/ad-hoc signing and a generic bundle identifier. For your own distributed builds, set your own Apple Developer Team and bundle identifier locally or in your release automation.

Or from Terminal on macOS with Xcode command line tools:

```sh
xcodebuild \
  -project MenuBarAudioMonitor.xcodeproj \
  -scheme MenuBarAudioMonitor \
  -configuration Release \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="" \
  build
```

## Packaging DMG

This repository includes `dmg-cmd.txt` with the `create-dmg` command used to package the app:

```sh
create-dmg \
  --volname "Menubar Audio Monitor" \
  --window-size 450 300 \
  --icon-size 100 \
  --icon "MenuBarAudioMonitor.app" 120 100 \
  --app-drop-link 320 100 \
  "MenuBarAudioMonitor.dmg" \
  "MenuBarAudioMonitor.app"
```

## Notes and limitations

- v1 is stereo-oriented.
- Very high boost values may increase noise; the app applies clipping prevention to the monitored signal.
- If the selected input or output disappears, monitoring stops/restarts cleanly when possible.
- This app is a monitor/forwarder only; it is not a recorder or a virtual audio device manager.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please do not commit personal Xcode user data, generated app/DMG artifacts, certificates, provisioning profiles, credentials, or logs.

## Privacy and security

- Privacy behavior is documented in [PRIVACY.md](PRIVACY.md).
- Security reporting guidance is in [SECURITY.md](SECURITY.md).

## License

MIT License. See [LICENSE](LICENSE).
