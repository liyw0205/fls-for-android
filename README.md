# FLS for Android

FLS for Android is a Flutter client for remote FLS panels and a private local
FLS instance. The Android interface is being built independently; the existing
FLS panel remains the source of truth for its web UI and backend behavior.

## Current scope

- Manage remote panel addresses and open remote or running local panels through
  shared native Flutter pages. Native login uses panel sessions stored per panel
  in Android secure storage; WebView is an explicit compatibility entry.
- Native workflows cover tasks, collections, files, online scripts, logs,
  environments, configuration, proxies, notifications, backups and maintenance.
  These are implemented development features; final device and release
  acceptance remains open.
- Install either the ARM64 Python or Full PRoot runtime from the fixed
  [`proot-runtime` release](https://github.com/liyw0205/fls/releases/tag/proot-runtime),
  with optional GitHub mirror support.
- Import and export runtime containers through the Android document picker;
  panel data, logs, and scripts stay outside the replaceable runtime.
- Verify the runtime asset against the SHA-256 digest published by GitHub,
  sync FLS source by commit, and run the local service on `127.0.0.1:5700`.
- Keep task data, logs, and user scripts outside the replaceable panel source.

Local PRoot execution has not yet been validated on a physical Android device.
See [architecture and local storage](docs/ARCHITECTURE.md) for local mode's
runtime, data and process boundaries.

## Build

Requirements: Flutter stable, Android SDK, Java 17+, and Android SDK Platform 35.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

## Project notes

- [Project documentation](docs/README.md)
- [Architecture and local storage](docs/ARCHITECTURE.md)
- [Project reference and behavior](docs/REFERENCE.md)
- [Third-party notices](docs/THIRD_PARTY_NOTICES.md)

Shared project documentation lives in `docs/`. Local development plans,
progress, acceptance evidence and release checklists live in `doc/`, which is
excluded from version control.

## License

MIT. See [LICENSE](LICENSE).
