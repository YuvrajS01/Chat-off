# Tacitly protocol, version 1

Everything is JSON; binary values are unpadded URL-safe base64.

## Identity
- **Phrase:** 128 random bits, shown as 12 BIP-39 words.
- **Account key:** Ed25519, seeded with HKDF-SHA256(phrase bits, `tacitly-user-v1`). The public key is the user id.
- **Device:** a vodozemac account (Ed25519 id + Curve25519 key) and an X25519 sealing key. The Ed25519 key is the device id.
- **Device list:** `{v, uid, ver, devices:[{id, c, s}]}`, signed by the account key over `tacitly-list-v1|<json>`.
  Clients verify it, and never accept a lower `ver`. Linked devices do not hold the account key, so they cannot add devices.
- **Invites** carry the user id itself, so trust starts from the QR code or link and not from the relay.
- **Safety code:** 60 digits from iterated SHA-512 over both user ids.

## Messages
1. The content is encrypted with Olm (Double Ratchet) separately for every device of every recipient, including in groups.
   There is no group key: removing someone means nothing more is encrypted to them.
2. Inside Olm: `{u: sender, r: recipient, to: device, lv: list version, m: content}`, padded with spaces to a multiple of 256 bytes.
   Recipients check `u`, `r`, `to`, and that the sending device and its Curve25519 key are on the sender's signed list.
3. The Olm message and the sender's identity are then sealed to the recipient device: ephemeral X25519,
   HKDF-SHA256 (`tacitly-seal-v1`, salted with both public keys), AES-256-GCM. The relay queue holds no sender.

Profile photos are messages too: `{t: photo, p, at, g?}` with a JPEG of at most 32 KB, or nothing to take it away. The newest `at` wins. Yours goes to people you have added, when you
add each other and when it changes. A group's photo names the group in `g`, counts only from an admin, and is passed to new members.

**Polls** are messages of kind `poll`: `{text, opts, multi?}` with two to ten different answers. `{t: vote, id, p}` lists the
chosen answers by number, replaces the sender's earlier vote, and counts only from someone in that chat. Every vote is sent to
every member, so votes are not secret.

**Plans** are messages of kind `plan`: `{text, at, place?}` with a time in milliseconds. They are answered with `vote`, where 0 is going,
1 is maybe and 2 is no. The reminder before a plan stays on the device it was answered on.

**Shared lists** are messages of kind `list`: `{text, items}`. `{t: items, id, all: [{i, s, r, n?, a?}]}` changes some of what is on one. `i` is the place of
a thing in `items`, as text, or a random id for one added later, which also carries its name `n` and the time `a` it was added. `s` is 0 for open, 1 for done and
2 for taken off. The highest `r` holds, and between equal ones the highest account. So everyone ends up with the same list, in whatever order changes
arrive. An `r` more than 1000 ahead is dropped, and so is anything past 200 things. The name of a thing never changes.

**Shared costs** are messages of kind `costs`: `{text, unit, people: [{u, n}]}`, with the people fixed when it is sent. Costs are added and taken off with `items`,
by the same rules. Their `n` is the JSON array `[what, hundredths, payer, [sharers]]`, with people given by their place in `people`. An empty `what` is money given back,
from the payer to one other person. Balances are worked out
on each device. Anyone in the chat can write that anyone paid, so the app shows who wrote it.

**Words to guess** are messages of kind `word`: `{word}`, four to six letters from a to z. Guesses are `vote`s with the whole list so far, each
word written as a number in base 26. As with moves in a game, they are only ever added to, six at most. The app does not show the word, but it is in
the message, so a modified app could.

**Rock, paper, scissors** is an `ask` with `hands: 1`. The answers are `0`, `1` and `2`, and are kept back in the same way as any other.

**Contacts** are messages of kind `card`: `{who, name}`, with someone's account key and the name they gave themselves. Adding them sends an ordinary
`hello` without a token, so it reaches them as a request.

**Stickers** are messages of kind `face`: `{f: [eyes, mouth, cheeks, wearing, colour], m}` with a mood `m`. The app draws them from these six numbers.

**Pinned messages.** `{t: pin, id, g?}` keeps a message of that same chat on top, for everyone. An empty `id` takes it down.
Anyone in the chat may do either.

**Names in a text.** `at: [{u, n}]` says who is meant by each `@name`. `n` is the name the group knows, never a private nickname,
and it is dropped unless the text really contains it. It gets past a muted chat only in groups.

**Albums.** Photos sent together carry the same random `alb`. Each is still a message of its own.

**Answer first** is a message of kind `ask`. An answer comes in two parts. `{t: ans, id, h}` goes to everyone in the chat and settles it:
`h` is the SHA-256 of the JSON array `["tacitly-answer-v1", id, account, question, salt, answer]`, in base64. `{t: open, id, s, text}` has the salt
(16 random bytes) and the words, and goes only to those who have sent their own `ans`. The first `ans` counts. An `open` that does not match it is
dropped. One that comes without any is accepted, because its sender cannot have read ours yet.

**Photos that open once** are files with `once: 1`. The receiver's app keeps them out of its photo pages, exports and backups, shows them once, and then
deletes the key and the file. It tells its own other devices, and, with read receipts on, the sender: `{t: once, id}`.

**Time capsules** are texts with `opens`, a time in milliseconds. Until then the app shows only that time. This is a promise by the app and
not cryptography: the text is already on the device. A disappearing timer starts when the capsule is opened.

**Quiet messages** are texts with `quiet: 1`. The sender asks the relay for no push, and the receiver shows no notice.

**Typing** does not use the ratchet, so losing a frame costs nothing. `{r, to, at, g?}` is signed by the sending device over
`tacitly-live-v1|<json>`, padded, sealed as in step 3 and sent with `live`. Recipients check the signature, that `r` and `to` are
themselves, that `at` is within five minutes, and that the sender is a contact or in the group. It shows for six seconds.

**Touch** is the same frame with `h`: 1 while someone holds their screen, repeated every three seconds, and 0 when they let go. It counts
only between two contacts and runs out after seven seconds. Older versions show it as typing.

**Stickers from a keyboard** are files with `stk: 1`, which only changes how large and with what frame the picture is shown.

**Calls** are set up with messages of type `call`, `{c: call id, a: action}`: `ring`, `accept`, `offer`, `answer`, `ice`, `restart`,
`now`, `decline`, `busy`, `taken`, `end`, `rung`, `wait`, `cheer`, `missed`. They expire after 45 seconds, except `missed`. Everyone connects to everyone, four people at most, and WebRTC
encrypts sound and picture with keys whose fingerprints travel in these messages.

Bringing a contact into a call that is under way:
1. The one adding sends `{a: add, u, n}` to each device in the call. `n` is what the new person calls themselves, never a nickname.
2. Each answers `{a: added, u, ok}`. They count an `add` only from a device they are connected to, and only one at a time.
   No answer within ten seconds means an older version, and then nobody is added.
3. The new person gets a `ring` with `with: [{u, n}]`, the others in the call. That list counts only from a contact, and is shown before
   answering. A group's name or id is not passed on.
4. They send `accept` with `x: 1` to everyone. Without the mark theirs is an older version, and the call to them ends.
5. `{a: unadd, u}` takes it back when they decline or do not answer.

`rung` tells whoever rings that this device is ringing, and `wait` that its owner is on another call and has been told. `missed` goes to those
who never answered, so that a phone that was off still notes the call, once. `cheer` carries an emoji in `e`, shown to people already connected.

`now` carries `cam`, `mic` and `scr`, 0 or 1, so that others see a face instead of a frozen picture, and a shared screen whole instead of cropped. `offer`, `answer` and `ice` carry `k`, which
names the connection, and offers a count `r` that the answer repeats. Anything about a connection that has been replaced is ignored.

Someone who loses their connection is looked for during 40 seconds, with new offers, and then let go. Any person in the call can bring them
back in the same way as above, at any time. An `add` for someone the receiver is still connected to is agreed to and changes nothing. If
they are rung for the very call their phone is still in, it joins everyone named in the `ring` anew without asking, with microphone and
camera as they were. In a group call, when everyone in it is a member, the `ring` names the group instead of `with`, which also reaches
members who are not contacts.

`end` may carry `lost: 1`: given up on after a lost connection, not hung up, so they may be brought back.

Until the call ends, people in it who are not contacts may send each other `call` messages and nothing more. Their media goes through the
server's call relay when it has one, as for group members who are not contacts.

Files use AES-256-CTR with a fresh key; the key and the SHA-256 of the ciphertext travel in the message.
Backups use AES-256-GCM with a key derived from the phrase (`tacitly-backup-v1`).

## Relay
WebSocket `/ws`. The relay sends `challenge{nonce}`; the device answers with a signature over `tacitly-auth-v1|<nonce>`.
Requests carry an `id` that the reply repeats: `put_list`, `get_user`, `put_keys`, `claim`, `send`, `set_push`, `upload`, `ice`,
`wait`, `live`, `carry`, `fetch`, `delete_account`. The relay pushes `msgs`, and deletes them on `ack`.
Messages are numbered per connection from a random start, so the numbers say nothing about other people's traffic. Each carries `a`,
the seconds it waited, which tells an old call from a new one even when clocks disagree.
`send` answers with `unknown` devices (fetch the list again) and `full` ones (try those again later); everyone else got theirs.
`live` hands frames of at most 2 KB to devices that are connected and forgets them. Its answer never says who was.
Files: `PUT /blob` with a single-use token, `GET /blob/{id}` with an unguessable id.
`POST /join` with a join code as the body answers 204 (welcome), 403 (wrong or missing) or 429 (too many wrong guesses), so the
sign-up form can check before an account exists. Ten wrong guesses an hour are allowed per address.

## Nearby mesh
Packet: `version(1) hops(1) expiry-minute(4) destination(8) sealed-message`. At most 7 hops, 6 hours and 12 KB.
- The destination is SHA-256(`tacitly-mesh-v1|device|day`), first 8 bytes, so it changes daily and means nothing to anyone who does not know the device.
- The packet id is a hash of its contents, so it cannot be forged to suppress another packet. Hops and expiry are outside
  the hash, so a copy with clearly more of either is passed on again, with the better of both.
- A phone takes one hop off what it passes on. While all 7 are left it does so only every other time, and messages start with 5 to 6
  hours, so neither number says that a phone wrote the message itself.
- A message at its last hop is passed on but not carried along.
- What a phone carries can still tell it apart from others. Someone near, twice, with their own radio can compare it, even though the
  advertised number has changed in between.
- The phone a packet is for passes it on like every other phone, so keeping quiet does not give it away.
- When two phones connect, each lists the ids it holds, once, and the other sends what is missing. A phone takes 120 packets a minute
  from a neighbour, also when that one keeps coming back.
- **Crowds:** with more than two neighbours, a new packet goes to one of them, and the others get its id, hops and expiry half a second to a
  second later (`have`, 14 bytes each). They ask for it (`want`) if nobody else brought it. Whoever stays silent for five seconds after being
  asked is passed over for the next who has it. Room messages and packets at their last hop go to everyone at once. The first byte of a
  chunk tells the kinds apart: 1 first, 2 last, 4 packet, 8 a list of ids from a phone that knows the following, 16 `have`, 32 `want`.
- **Fair shares:** a phone carries at most 400 packets or 1 MB. When that is full, the neighbour that brought the most loses its oldest, so a
  phone that sends without end pushes out only its own. What a phone wrote itself has no better place. One neighbour can be asked for
  only so much, may leave five tickets, and gets its turn when packets go to the relay.
- What is carried for others is kept in the encrypted database, so it outlives closing the app. It is deleted when it expires.
- Each message is sealed once. The same packet is offered again, never a new one, and the internet gets the same bytes, so
  whatever comes twice is recognised by its hash.
- The internet and the mesh work together. What the relay took goes to phones nearby as well when no receipt came within ten
  seconds, or at once to people heard over the mesh in the last half hour.
- **Passing on:** a phone with internet hands what it hears to its relay (`carry`: destination hint and sealed message, 50 at a time,
  300 a minute). The relay looks for the hint among its own devices, of yesterday, today and tomorrow. Its answer is always the same,
  so it does not tell who has an account. The app spends at most 10 MB an hour on others. A message that several phones bring is queued once.
- **Collecting:** a phone without internet sends a ticket: `hint(8) expiry-minute(4) signature(64)` over
  `tacitly-fetch-v1|<hint>|<minute>`, good for at most 15 minutes, to a destination that is the same for everyone. Phones with internet show it
  to the relay (`fetch`), which checks the signature with the device's key and returns up to 20 waiting messages of at most 12 KB.
  Nothing is deleted until the device itself confirms it. Someone near who hears a ticket can use it too, and learns how many sealed
  messages wait and how long they are, which they would also hear on the radio.
- Both tell the relay which account passed something on, and so that two accounts were near each other. “Share internet for
  messages” turns both off.
- Bluetooth LE service `7a1c0de5-0001-4c1e-9a5e-7ac171ee0001`. Phones advertise a random number that changes every 15 minutes.
- **Meeting without internet:** the code on a phone's screen also holds its device id and seal key (`d`, `x`); links that are sent
  around do not. The phone that scans it seals a card to it: signed device list, the token of the invite, and a signature by its device over
  `tacitly-meet-v1|<user>|<device>|<token>|<key>`. Whoever has the right token gets such a card back with a fresh one-time key, signed as
  usual. From there on it is an ordinary session. Cards are type 8 in the sealed envelope. At most five a minute are answered.
- **Files:** a file written without internet is announced with `near:1` instead of a blob id. The receiver sends `want` with its private
  addresses; the sender answers `here` (address, port, a random key, and the name and password of a Wi-Fi Direct group when there is no
  shared network) or `part`, up to 30 pieces of 5.5 KB. What travels is the encrypted file, checked against its hash. Only people in
  the chat get an answer, only private IPv4 addresses are tried, and requests older than five minutes count for nothing. These
  messages go by radio alone. When the sender is online again the same message follows with its blob id.
- **Being near:** whoever wants to be seen gives contacts a random key. Every two minutes and on meeting a phone goes out
  `SHA-256(tacitly-near-v1|key|ten-minute slot)`, first 16 bytes, with 32 random ones, over two or three hops. Blocking someone changes the key.
- **Rooms:** all rooms share one destination. Messages are AES-256-GCM under a key from the room's 128-bit key and a salt, and signed
  with an Ed25519 key made for this one stay, so people cannot speak as each other. The room's key is in its code. There is no forward
  secrecy: whoever recorded the radio and gets the code later can read what was said. Phones carry room messages for up to 35 minutes.
- **Live voice in rooms:** type `live`, AAC with ADTS headers, 16 kbit/s, in numbered pieces of about 0.8 seconds. The last one says how many
  there were. A piece that is missing when three later ones are there is skipped. Phones before 0.9.0 do not play these.
- **Notices in rooms:** `note` with a text of up to 280 characters and an end at most 24 hours away, `unnote` to take it off. Members keep the
  signed original and repeat it when somebody new appears, after a random wait and only if nobody else did. Only the key that wrote a
  notice can take it off. At most five each and 30 in a room, and all are forgotten on leaving.

## Calls
WebRTC (DTLS-SRTP), up to four people, everyone connected to everyone. Offers, answers and candidates are ordinary encrypted messages.
