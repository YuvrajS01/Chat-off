# Tacitly

**Private chat for you and the people you know.** Messages, photos, voice notes, groups, and voice and
video calls, on Android and on your computer. No phone number, no email, no ads, no tracking.

![Tacitly on a computer: a list of chats on the left and a group conversation on the right](docs/img/computer.png)

| Your chats | Dark mode | Search |
|---|---|---|
| ![The chat list on a phone](docs/img/chats.png) | ![A group chat in dark mode](docs/img/chat-dark.png) | ![Searching messages](docs/img/search.png) |

- [Why it exists](#why-it-exists)
- [Get started](#get-started)
- [The words you will come across](#the-words-you-will-come-across)
- [What it can do](#what-it-can-do)
- [Questions people ask](#questions-people-ask)
- [Privacy, honestly](#privacy-honestly)
- [Run your own server](#run-your-own-server)
- [For developers](#for-developers)

## Why it exists

Most chat apps keep something about you on a company's computers: your phone number, your contacts, who
you talk to. Tacitly is built so there is very little to keep. Your messages live on your own devices,
and the server in the middle only passes locked messages along.

It is made for small circles, such as family and friends. One person runs the server and invites the others.

## Get started

You need two things from the person who invited you: a **join code** and their **invite link**.

**On an Android phone** (Android 7 or newer)

1. Download the newest `.apk` file from [Releases](../../releases/latest) and open it. Android will ask you
   to allow installs from your browser, because the app does not come from the Play Store.
2. Tap **Create an account**, then enter your name and the join code.
3. Open your friend's invite link, or tap the pencil and **Add someone** to scan their code.
4. Go to **Settings → Recovery phrase** and write the twelve words on paper. Do not skip this one.

**On a computer**

Open your server's web address in a browser. If you already use Tacitly on your phone, choose **Link with
your phone** to see the same chats in both places. If not, create an account right there.

**On an iPhone**

There is no app yet. You can open the web address in Safari, but this has not been tested.

## The words you will come across

| Word | What it means |
|---|---|
| **Server** (or **relay**) | The computer that passes messages between people, like a post office handling sealed envelopes. It cannot open them. If someone is offline, it holds theirs for up to 14 days and then deletes them. Everyone who wants to chat together uses the same server. |
| **Join code** | A password for creating an account on a server, so strangers cannot. You type it once, when you sign up. It has nothing to do with your messages and is not your personal password. |
| **Invite link** and **QR code** | How people add each other. There is no search and no phone book, so nobody can find you unless you share yours. If your link gets around, make a new one in Settings. |
| **Recovery phrase** | Twelve ordinary words that *are* your account. There is no “forgot password”, so if you lose your phone, these words are the only way back in. Anyone who has them can use your account. |
| **Backup** | A locked file with your messages and contacts, which you save yourself. Only your recovery phrase opens it. It leaves out photos and files. |
| **Safety code** | A number that you and a contact can compare to be sure you are really talking to each other. Names can be copied; this cannot. |
| **Nickname** | Your own name for a contact. Only you see it. |
| **Linked device** | A browser that uses the same account as your phone. |
| **Nearby mode** | Sends texts over Bluetooth when there is no internet. |

The app explains all of this too, under **Settings → How Tacitly works**.

## What it can do

- **Chat:** text, photos, files and voice messages, with replies, reactions, editing and deleting for everyone.
- **Groups**, with admins who can add and remove people.
- **Voice and video calls**, for up to four people. They go directly between devices when they can.
- **Disappearing messages**, from one minute to four weeks after being read.
- **Search** through your chats and messages. It happens on your device.
- **Nicknames**, and a heads-up when two contacts have the same name.
- **Light and dark**, matching your device or set by hand.
- **Nearby mode** on Android (experimental): texts travel by Bluetooth and hop through other phones with Tacitly.
- **On a computer:** paste or drag files into a chat, and press <kbd>Ctrl</kbd> <kbd>K</kbd> to jump anywhere.

## Questions people ask

**What do the ticks mean?**
A clock means waiting to send. One tick means the server has it, two mean it reached their device, and two
blue ticks mean they read it. You can turn read receipts off in Settings.

**I lost my phone. What now?**
Install Tacitly on the new one, choose **I have a recovery phrase** and enter your twelve words. The lost
phone is signed out. The words bring back your account, not old messages, so save a backup now and then.

**I lost my phone *and* my recovery phrase.**
Then the account is gone, and nobody can bring it back, including whoever runs the server. Create a new
account and add your friends again.

**Two of my friends have the same name.**
They stay separate, and Tacitly points it out. Open the chat, tap the name, then **Nickname**. If you did
not expect a second one, compare the safety code before trusting it.

**Why did I not get a notification?**
On Android, check that notifications are allowed and that battery saving is not stopping Tacitly. On a
computer, the browser tab has to stay open.

**Can people on different servers chat with each other?**
No. Everyone in a conversation has to be on the same server.

**What does it cost?**
Nothing. The only cost is the server, for the person who runs it.

## Privacy, honestly

**The server cannot see** your messages, photos, calls, names or group names. It is never given a list of who is in a
group, though it could guess from messages that go to the same people at the same moment.

**The server does store** each account's public keys and list of devices, where to send notifications, and
locked messages that are waiting. A waiting message does not say who sent it. It is deleted once
delivered, or after 14 days. Locked photos and files stay for 14 days, because other people in the chat may not have
fetched them yet, or about a day longer than a disappearing message.

**Whoever runs the server could still watch** it working: internet addresses, when a device is connected, how
big messages are, and which connection is sending to which device. Use a server run by someone you trust.

A few more things worth knowing:

- **Calls** usually connect directly, which shows your internet address to the other person. You can turn that
  off in Settings.
- **Notifications** on Android go through Google, which learns that one happened but not what it says. If you
  install a [UnifiedPush](https://unifiedpush.org) app, Tacitly uses that instead.
- **The web version** is sent by the server each time you open it, so you are trusting the server to send
  honest code. The Android app does not have this weakness.
- **Disappearing messages** cannot stop someone taking a screenshot.
- **Nobody independent has checked the security of this project.** It uses well-known building blocks (the
  [vodozemac](https://github.com/matrix-org/vodozemac) encryption library), but please do not rely on it where
  someone's safety is at stake.

## Run your own server

You need a small Linux server with Docker, and a domain name. The
[setup steps](deploy/README.md) cover a plain server and one that runs Coolify. Set a join code, then give
people the code and your web address.

The app on the Releases page is set up for the maintainer's server, where you need an invitation. To use
yours, tap **Use a different server** when signing up, or build the app with your own address:

```sh
flutter build apk --release --split-per-abi --dart-define=RELAY=https://chat.example.com
```

## For developers

| Folder | What it is |
|---|---|
| `app/` | The Flutter app for Android and the web |
| `server/` | The server: one small Go program with SQLite |
| `deploy/` | Docker Compose files, web server examples and [setup steps](deploy/README.md) |
| `docs/` | [How the protocol works](docs/PROTOCOL.md) |

You need Flutter 3.50.4, Go 1.27, and for Android also Rust and the Android SDK with its NDK.

```sh
cd app
./tool/fetch_assets.sh
(cd ../server && go build -o ../app/.cache/relay .)   # the tests run the real server
flutter test
./tool/build_web.sh
flutter build apk --release --split-per-abi

cd ../server && go test -race ./...
```

Release signing is read from `app/android/key.properties`. Without it, release builds use the debug key,
which is fine for trying things out but not for sharing.

Found a problem or have an idea? [Open an issue](../../issues). Please leave out join codes, invite links and
recovery phrases.

## Licence

[AGPL-3.0](LICENSE). You are free to use, change and share it. If you run a changed version for other
people, share your changes with them.
