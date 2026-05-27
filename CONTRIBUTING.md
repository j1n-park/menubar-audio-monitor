# Contributing

Thanks for considering a contribution to MenuBar Audio Monitor.

## Development setup

1. Use macOS with Xcode installed.
2. Open `MenuBarAudioMonitor.xcodeproj`.
3. Build and run the `MenuBarAudioMonitor` scheme.

The checked-in project is intentionally configured for local/ad-hoc signing and does not include an Apple Developer Team ID. If you archive or distribute builds, set your own `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` locally or in your release environment.

## Pull requests

- Keep changes focused and easy to review.
- Include screenshots or screen recordings for UI changes when useful.
- Do not commit Xcode user data, DerivedData, built `.app` bundles, DMGs, local logs, credentials, provisioning profiles, or certificates.
- Do not submit artwork, icons, audio, screenshots, or other assets unless you have the right to license them for this project.
- Make sure the app still explains microphone permission clearly and does not record or transmit audio.

## Useful checks

```sh
xcodebuild \
  -project MenuBarAudioMonitor.xcodeproj \
  -scheme MenuBarAudioMonitor \
  -configuration Debug \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="" \
  build
```

## License

By contributing, you agree that your contribution will be licensed under the MIT License.
