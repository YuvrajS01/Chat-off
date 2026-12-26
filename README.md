# Tacitly

A quiet, minimal chat app for a small circle of people: text, groups, photos, voice
messages, and voice and video calls. End-to-end encrypted, self-hosted, and open source.
Android and web now, iOS later.

- **No phone number or email.** An account is a key on your device. You add people by QR code or link.
- **Your messages stay on your devices.** The relay holds encrypted envelopes until they are
  delivered, for at most 14 days, then deletes them.
- **Linked browsers**, disappearing messages, reactions, edits, and calls for up to four people
  that go directly between devices where the network allows it.
- **Nearby mode** (Android, experimental) passes texts between phones over Bluetooth, hopping
  through other Tacitly phones when there is no internet.

## Parts

| Folder | What it is |
|---|---|
| `app/` | The Flutter app for Android and web |
| `server/` | The relay: one small Go program with SQLite |
| `deploy/` | Docker Compose, web server examples, and [setup steps](deploy/README.md) |
| `docs/` | [The protocol](docs/PROTOCOL.md) |

## What the relay can and cannot see

It cannot read messages, files, names, group names, or who is in a group. It stores public
keys, each account's list of devices, push addresses, and envelopes waiting for delivery. An
envelope on disk does not say who sent it.

Whoever runs the relay could still watch it live: IP addresses, when devices are connected,
the size and timing of traffic, and which connection is sending to which device. Google sees
that a push happened, but not its contents, unless you install a UnifiedPush app instead.
A direct call shows your IP address to the person you call, which you can turn off in Settings.

If you use the web app, you trust the relay to serve honest code each time you open it. The
Android app does not have that weakness. Compare safety codes to be sure nobody is in between.

This project has not had an independent security audit.

## Limits worth knowing

- Losing your phone and your recovery phrase means losing the account. Nobody can reset it.
- Backups contain messages and contacts, not photos or files.
- Browsers get no notifications while the tab is closed.
- Nearby mode needs both people to have chatted online before, carries text only, and stops if
  the app is swiped away.

## Building

You need Flutter 3.50.4, Go 1.27, and for Android also Rust and the Android SDK with its NDK.

```sh
cd app
./tool/fetch_assets.sh
(cd ../server && go build -o ../app/.cache/relay .)   # the tests run the real relay
flutter test
./tool/build_web.sh
flutter build apk --release --split-per-abi

cd ../server && go test -race ./...
```

Release signing is read from `app/android/key.properties`. Without it, release builds use the
debug key, which is fine for trying things out but not for sharing.

## Licence

[AGPL-3.0](LICENSE). If you run a changed version for other people, share your changes with them.
