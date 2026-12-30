# Tacitly

**Private chat for you and the people you know.** Messages, photos, voice notes, groups, games, and voice and
video calls, on Android and on your computer. No phone number, no email, no ads, no tracking.

- **[See the website](https://yuvrajs01.github.io/tacitly/)**
- **[Download for Android](../../releases/latest)**
- **[Run your own server](#run-your-own-server)**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/computer-dark.png">
  <img src="docs/img/computer.png" alt="Tacitly on a computer: a list of chats, a group conversation and its details side by side">
</picture>

| Your chats | A group, in dark mode | A game in the chat |
|---|---|---|
| ![The chat list on a phone](docs/img/chats.png) | ![A group chat in dark mode, with a photo](docs/img/chat-dark.png) | ![Tic-tac-toe inside a chat, with profile pictures as the pieces](docs/img/game.png) |

| Make it yours | A call | Add a friend |
|---|---|---|
| ![Appearance settings: light or dark, seven accent colours, glass and text size](docs/img/appearance.png) | ![A voice call on a phone](docs/img/call.png) | ![A code and a link for adding someone](docs/img/add.png) |

- [Why it exists](#why-it-exists)
- [Where it stands](#where-it-stands)
- [Get started](#get-started)
- [The words you will come across](#the-words-you-will-come-across)
- [What it can do](#what-it-can-do)
- [How a message travels](#how-a-message-travels)
- [Questions people ask](#questions-people-ask)
- [Privacy, honestly](#privacy-honestly)
- [How it is protected](#how-it-is-protected)
- [Speed](#speed)
- [Run your own server](#run-your-own-server)
- [For developers](#for-developers)

## Why it exists

Most chat apps keep something about you on a company's computers: your phone number, your contacts, who
you talk to. Tacitly is built so there is very little to keep. Your messages live on your own devices,
and the server in the middle only passes locked messages along.

It is made for small circles, such as family and friends. One person runs the server and invites the others.

## Where it stands

Tacitly is young. It has been tried in browsers and on an Android emulator, and automatic tests cover the app
and the server. What that does not tell you yet:

- It has not been tried on a range of real phones. On the emulator, the other person's video could stay black in the
  first video call after installing. 0.6.0 has a fix for that, but the fix has not been confirmed on a phone yet.
- Screen sharing, ringing and calls over the lock screen work on the emulator, with a small test program on the other
  end. Real phones, Bluetooth headsets and iPhones have not been tried.
- Nearby mode, and everything else that works without internet, has only been tested with simulated radios. It has not been
  tried between real phones.
- No independent expert has checked its security.

If something does not work on your phone, [please say so](../../issues).

## Get started

You need two things from the person who invited you: a **join code** and their **invite link**.

**On an Android phone** (Android 7 or newer)

1. Download the newest `.apk` file from [Releases](../../releases/latest) and open it. Android will ask you
   to allow installs from your browser, because the app does not come from the Play Store.
2. Tap **Create an account**, then enter your name and the join code.
3. Open your friend's invite link, or tap the pencil and **Add someone** to scan their code.
4. Go to **Settings → Recovery phrase** and write the twelve words on paper. Do not skip this one.

The app does not update itself. To update, download the newer file and open it; your account and messages stay.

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
| **Nearby mode** | Chats over Bluetooth when there is no internet, and one phone with signal serves the others. |
| **Without internet** | Add people, send photos and files over Wi-Fi, talk in rooms with hold to talk (live, or sent when you let go), put up notices there, check in, and pass the app on. |

The app explains all of this too, under **Settings → How Tacitly works**.

## What it can do

**Say it**

- **Messages:** text, photos, files and voice messages, with replies, reactions, forwarding, editing and deleting for everyone.
- **Styled text:** `*bold*`, `_italic_`, `~struck out~` and `` `code` ``. Write `||like this||` to cover a part until it is tapped.
- **Albums:** photos sent together are shown together, and you can swipe through all photos of a chat.
- **Edit a photo** before sending: cut it, turn it, draw on it, or rub over faces and numbers. What you rub over is replaced, not
  blurred, so nobody can work it out afterwards.
- **Drawings:** sketch something and send it as a picture.
- **Shared lists** that everyone in the chat can tick off and add to. In “Notes to self” it is a to-do list.
- **Plans** with a day, a time and a place. Everyone says whether they are coming, and those who are get a reminder an hour before.
- **Shared costs:** write down who paid what, and see who owes whom. It only keeps count, so no payment company is involved.
- **Share a contact.** They get a request and decide for themselves. Your nickname for them is not passed on.
- **Reply from the notification** on Android, with your own words or one of up to three quick replies you choose.
- **Quick phrases:** type / and pick something you write often.
- **Stickers** of your own drawn face in twelve moods. The app draws them, so nothing is fetched from anywhere.
- **GIFs and stickers from your keyboard** on Android, such as Gboard. They go out as soon as you tap them. Other pictures the
  keyboard offers, such as a screenshot, are shown to you first.
- **Hear a voice message** before you send it, or throw it away.
- **Polls**, with one answer or several. Everyone in the chat sees who voted for what.
- **Answer first:** ask a question where nobody sees an answer before giving their own.
- **Disappearing messages**, from one minute to four weeks after being read.
- **Photos that open once**, and are then gone from their device. On Android, screenshots are blocked while one is open.
- **Time capsules:** a message that stays shut until the moment you pick.
- **Quiet messages:** hold the send button to send one that makes no sound or notice.
- **Clean links:** the parts of a link that tell shops and ad networks who passed it on are taken out before you send it.
- **Typing indicator**, which you can turn off. Unsent text is kept as a draft.

**Call**

- **Voice and video calls**, for up to four people. They go directly between devices when they can.
- **Add someone** while you talk. The others see who is coming, and the new person sees who is there before answering.
- **You hear it ring** while their phone rings, and the app tells you when they are on another call.
- **A second caller** shows up on top of the call you are in. Decline, or end this one and answer.
- **A call that rings** on Android shows who it is, with large buttons to answer or decline, or to decline with a message.
- **Call screens with a face**, in the colours of whoever it is. It sleeps until their phone rings, and smiles when they answer.
- **A tune of its own** for calls, or the ringtone of your phone if you prefer.
- **Share your screen**, from a computer or an Android phone.
- **Arrange the call:** drag people to other places, enlarge one, switch cameras, and send emoji that float over the picture.
- **Step out of a call** to read or write, and step back in. On Android a video call shrinks to a small
  window when you open another app.
- **See who is talking:** a ring glows around them.
- **Dropped out?** The call looks for you by itself, and anyone in it can ring you again.
- **A calls page** to call back and see what you missed.

**People and groups**

- **Profile photos** for you and your groups, or **a drawn face** with hats, glasses and more. Only people you have added get yours.
- **An about line** beside your name, with an emoji, that can clear itself after a while. Only people you have added see it.
- **Groups**, with admins who can add and remove people. Write `@` and a name to call on someone, which reaches them even
  when they muted the group.
- **Nicknames**, and a heads-up when two contacts have the same name.

**Find it and keep it tidy**

- **Search** through your chats and messages. It happens on your device.
- **Go to a day:** the date shows while you scroll through a chat. Tap it to pick another.
- **Pinned messages** stay at the top of a chat for everyone in it. **Starred messages** are only for you.
- **Pin, archive or mute** a chat, mark it as unread, or show only unread chats or groups. On a phone, swipe a chat to pin or archive it.
- **Select several messages** to copy, star, forward or delete them together.
- **Coming up:** plans, reminders, capsules and unfinished lists from every chat on one page.
- **Folders** for your chats, kept on your device.
- **Remind me:** pick a message and a time, and it comes back to you. Only your device knows.
- **Notes that call you:** tap the phone in Notes to self, say what it is about and when, and your phone rings like for a call. A locked phone does not show what the note says.
- **Notes to self:** a chat with only you in it, on all your devices.
- **Storage:** see which chats take up space and free some. Save a chat as plain text.

**Have some fun**

- **Games in the chat:** tic-tac-toe and four in a row, with your own faces as the pieces, a word to guess in six tries, and
  rock, paper, scissors that nobody can cheat at.
- **Luck:** a coin, dice, a ball that answers questions, or a pick from your own list.
- **Effects:** hold the send button for confetti, hearts, balloons or faces, or nudge someone so their chat shakes.
- **Touch:** hold your screen while a friend holds theirs, and both phones beat like a heart.
- **Quick hearts:** tap a message twice on a phone.
- **A chat in numbers**, counted on your device only.

**Make it yours**

- **Light and dark**, matching your device or set by hand, with seven accent colours.
- **A look for each chat**, with its own colour, and a pattern or a photo of yours behind it.
- **Glass bars** that float over messages and lists. One switch turns them solid, and so does high contrast.
- **Easier to see and use:** high contrast, less motion, larger text, and the main buttons within reach of a thumb.

**On Android**

- **App lock** with your fingerprint, face or screen lock, and a blank preview in the app switcher.
- **Lock a single chat** the same way. What is in it stays out of notices, search and the list of chats.
- **Nearby mode** (experimental): messages travel by Bluetooth and hop through other phones with Tacitly. One of them having
  internet is enough to send and collect for all. Photos and files go straight between phones over Wi-Fi. It looks for
  others less often when your battery is low.
- **Erase everything** by tapping “Chats” three times and confirming. It needs no internet and leaves nothing on the phone.

**On a computer**

- **Paste or drag files** into a chat, and press <kbd>Ctrl</kbd> <kbd>K</kbd> to jump anywhere.
  <kbd>Ctrl</kbd> <kbd>/</kbd> lists all shortcuts.
- **Notifications** for messages and calls while the tab is in the background, if you turn them on in Settings.

**Good to know:** files can be up to 100 MB, calls have room for four people, and the server you use may set lower limits.

## How a message travels

```mermaid
sequenceDiagram
    participant A as Your phone
    participant S as Server
    participant B as Your friend's phone
    A->>A: Lock the message for each of their devices
    A->>S: Hand over the locked message
    S-->>A: One tick
    Note over S: Held only until it is collected,<br/>for 14 days at most
    S->>B: Pass it on
    B->>B: Unlock it and save it on the phone
    B->>S: Got it
    Note over S: Deleted
    B-->>A: Two ticks (also locked)
```

In a group, your phone does this once for every member's devices. Calls are set up the same way, then the sound
and picture go straight between the devices, or through the server, still locked, when a direct path is not possible.

## Questions people ask

**What do the ticks mean?**
A clock means waiting to send. One tick means the server has it, two mean it reached their device, and two
coloured ticks mean they read it. You can turn read receipts off in Settings.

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

**How do I get the newest version?**
Open Settings and tap **Check for updates**. The app gets it from the [Releases page](https://github.com/YuvrajS01/tacitly/releases)
here on GitHub, and Android asks you to confirm. In a browser, the page loads again. Version 0.9.0 and older do not have the button
yet, so install the next one from there once.

**Can people on different servers chat with each other?**
No. Everyone in a conversation has to be on the same server.

**What does it cost?**
Nothing. The only cost is the server, for the person who runs it.

## Privacy, honestly

**The server cannot see** your messages, photos, calls, names, profile photos or group names. It is never given a list of who is in a
group, though it could guess from messages that go to the same people at the same moment.

**The server does store** each account's public keys and list of devices, where to send notifications, and
locked messages that are waiting. A waiting message does not say who sent it. It is deleted once
delivered, or after 14 days. Locked photos and files stay for 14 days, because other people in the chat may not have
fetched them yet, or about a day longer than a disappearing message.

**Whoever runs the server could still watch** it working: internet addresses, when a device is connected, how
big messages are, and which connection is sending to which device. Use a server run by someone you trust.

A few more things worth knowing:

- **Typing indicators** pass through the server as they happen and are never stored. It cannot read them, but someone
  watching it could notice when you are writing. Turn them off in Settings and nothing is sent.
- **Touch** travels the same way, but only while you hold the circle, so it has no switch.
- **GIFs from your keyboard** are searched for by the keyboard, not by Tacitly. Google sees what you look for in Gboard, but not
  who you send it to.
- **Calls** usually connect directly, which shows your internet address to the other person. You can turn that
  off in Settings. With people you have not added yourself, calls go through the server when it offers that.
- **Notifications** on Android go through Google, which learns that one happened but not what it says. If you
  install a [UnifiedPush](https://unifiedpush.org) app, Tacitly uses that instead.
- **Replies from a notification** need your phone to be unlocked. There are none while Tacitly or that chat is locked, or while
  notifications hide their content.
- **Checking for updates** happens only when you tap it. The app then asks GitHub, which sees your internet address but not who you are.
  The app installs nothing that is not a newer
  version made with the same key. Google Play Protect may offer to scan it, which sends the app to Google. You can decline that.
- **The web version** is sent by the server each time you open it, so you are trusting the server to send
  honest code. The Android app does not have this weakness.
- **Disappearing messages** cannot stop someone taking a screenshot. Photos that open once block screenshots on Android,
  but not in a browser, and nothing stops a second camera.
- **Time capsules** are kept shut by the app, not by a lock that only time can open. The message is already on their device, so
  someone with a changed app could read it early.
- **Answer first:** nobody can change their answer after reading yours, but someone with a changed app could read yours and
  keep theirs to themselves.
- **Reminders** are kept by Android while Tacitly is closed. It learns the time, and not which message or chat.
- **Nearby mode:** someone within Bluetooth range can tell that your phone uses Tacitly. A patient person with the right
  equipment could recognise it again later by the locked messages it carries, though not read them. While “Share internet for
  messages” is on, the server can tell which accounts were near each other. You can turn that off.
- **Rooms** are open to everyone who has the code, also to someone who recorded the radio and gets the code later.
- **Erasing your phone** does not remove your account from the server, or what others have received. “Delete account” does
  the first, and needs internet.
- **Ringing:** the person calling you learns that your phone rings, or that you are on another call. Nobody else does.
- **Screen sharing** shows everything on the screen you pick, notifications too. On Android, Tacitly itself stays black.
- **Nobody independent has checked the security of this project.** Version 0.5.0 fixed nine problems found in a review
  done with AI help, which is not the same as a professional audit. Tacitly uses well-known building blocks (the
  [vodozemac](https://github.com/matrix-org/vodozemac) encryption library), but please do not rely on it where
  someone's safety is at stake.

## How it is protected

- **Every message has its own key.** Tacitly uses the Double Ratchet, the method Signal made well known, through the
  vodozemac library. Someone who gets hold of one key cannot read the messages before it.
- **Your account is a key, not a password.** It is made on your device from your recovery phrase. The server only
  ever sees the public half.
- **Only you can add a device to your account.** The list of devices is signed with your key, so the server cannot
  slip in one of its own.
- **On your phone, the message database is encrypted**, with its key in Android's keystore. In a browser it is not,
  because the key would have to sit right next to it. Only link computers you trust, and lock them.
- **Your recovery phrase stays behind your screen lock.** On a phone that has one, showing the phrase, linking a device and
  turning off the app lock all ask for it first.
- **You are told when a contact starts using a new device**, so a surprise can be questioned.
- **Photos are cleaned before they are sent.** Location, camera details and hidden leftovers are removed. If Tacitly cannot
  do that for a file, it asks you first.
- **What other people send is treated with suspicion.** The app checks every field, and files from strangers are not
  downloaded by themselves. The tests include a set of attacks that a modified app or a dishonest server could try.
- **The server has limits for each account**, so one person cannot fill it up or slow it down for the rest.

The [protocol notes](docs/PROTOCOL.md) have the details.

**Check your download.** Every release lists the SHA-256 of its file. The app is always signed with the same
certificate, and Android refuses an update signed with another one. `apksigner verify --print-certs` should show:

```
c9ff28698c1e0b173356bb4a815efcffe74a2fc0fcddf03f8382cf26170018b8
```

## Speed

Measured on the developer's own computer, with the server and 50 connected test users on the same machine:

| What | Result |
|---|---|
| Passing on a message, typical | 8 ms |
| Passing on a message, slowest 1 in 100 | 23 ms |
| Opening the chat list with 42,000 messages stored | 2 ms |
| Searching 42,000 messages | 21 ms |

Your internet connection adds its own delay on top.

## Run your own server

You need a small Linux server with Docker, and a domain name. The
[setup steps](deploy/README.md) cover a plain server and one that runs Coolify. Set a join code, then give
people the code and your web address.

The app on the Releases page is set up for the maintainer's server, where you need an invitation. To use
yours, tap **Use a different server** when signing up, or build the app with your own address:

```sh
cd app && RELAY=https://chat.example.com ./tool/build_apk.sh
```

**Check for updates** looks at the releases of this repository. An app signed with your own key refuses those, so point `releases` in
`app/lib/core/update.dart` at your own copy of the repository. `./tool/offer_update.sh` gathers the files a release needs.

An app built this way also opens your invite links by itself, instead of the browser. If you sign it with your own key, tell
the server its certificate, as the [setup steps](deploy/README.md) explain.

## For developers

| Folder | What it is |
|---|---|
| `app/` | The Flutter app for Android and the web |
| `server/` | The server: one small Go program with SQLite |
| `deploy/` | Docker Compose files, web server examples and [setup steps](deploy/README.md) |
| `docs/` | [How the protocol works](docs/PROTOCOL.md), [how the pages are laid out](docs/DESIGN.md), and the pictures on this page |
| `site/` | The [website](https://yuvrajs01.github.io/tacitly/): plain HTML, CSS and JavaScript, with nothing to build |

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

The website is on GitHub Pages, from the `gh-pages` branch. After committing a change in `site/`, publish it with
`git subtree push --prefix site origin gh-pages`.

Release signing is read from `app/android/key.properties`. Without it, release builds use the debug key,
which is fine for trying things out but not for sharing.

Found a problem or have an idea? [Open an issue](../../issues). Please leave out join codes, invite links and
recovery phrases.

## Licence

[AGPL-3.0](LICENSE). You are free to use, change and share it. If you run a changed version for other
people, share your changes with them.
