# ByteChat 💬

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![WebRTC](https://img.shields.io/badge/Transport-WebRTC%20%7C%20Bluetooth%20%7C%20LoRa-333333)](https://webrtc.org)
[![Firebase](https://img.shields.io/badge/Signaling-Firebase-FFCA28?logo=firebase&logoColor=black)](https://firebase.google.com)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

A genuinely peer-to-peer (1:1) chat application built with **Flutter** and **Firebase**.
Messages travel **device to device over WebRTC** (plus Bluetooth Nearby and LoRa radio) and are stored **only on the two
phones involved** — the server is a directory and a switchboard, never a mailbox.

## Authors

- **Aryan Vora**
- **Saurabh Kumar Yadav**

## Table of Contents

- [How messages travel](#how-messages-travel)
- [Features](#features)
- [Screens](#screens)
- [Project Structure](#project-structure)
- [Firebase Setup (Required)](#firebase-setup-required)
- [Run the App](#run-the-app)
- [Firestore Data Model](#firestore-data-model)
- [Dependencies](#dependencies)
- [Platform Support](#platform-support)
- [Bluetooth (Android)](#bluetooth-android)
- [Notifications](#notifications)
- [Delivery](#delivery)
- [Radio](#radio)
- [Encryption](#encryption)
- [License](#license)

## How messages travel

| Situation | Transport | What the server sees |
|---|---|---|
| Peer is physically nearby | Nearby Connections (BT / Wi-Fi Direct) | Nothing — works with no network at all |
| Peer is on a paired LoRa module | 433 MHz radio, session-encrypted with forward secrecy | Nothing — no network needed at all |
| Both peers online, direct path works | WebRTC data channel (DTLS, payload sealed) | Nothing but the handshake |
| Both online, NAT blocks direct | Nothing — the message waits | Nothing at all |
| Peer offline and out of range | Stays in the sender's local outbox | Nothing at all |

A queued message never leaves your device. When the peer comes online, a
contentless push wakes the sender and delivery happens directly.

**Message content is never written to the server.** Not encrypted, not
briefly, not at all. Firestore carries the WebRTC handshake that sets up a
device-to-device link, and the fact that someone is waiting on someone — and
that is the whole of it. When no direct path can be opened, the message waits
in the outbox rather than being parked anywhere for collection. The security
rules enforce this rather than trusting the client to behave.

## Features

- **Authentication** — Email/password sign up & sign in with password reset
- **1:1 Private Chat** — Direct connections between two devices
- **Peer-to-Peer Messaging** — WebRTC data channels; no message is stored server-side
- **Bluetooth** — reaches contacts in the same room with no internet at all, recognising them without ever advertising who you are; optional Bluetooth-first sending, manual search, and carrier hops over Bluetooth (Android)
- **Your own server** — run ByteChat Server (`server_app/`, desktop first)
  and connect through it instead of ByteChat cloud. Accounts, invites,
  sealed mail for people who are away, presence, notifications and STUN all
  come from it; Firebase is never initialised. Phones know the server by its
  key, so it keeps working as its address changes. See
  [docs/self-hosting.md](docs/self-hosting.md)
- **Spaces** — ByteChat cloud and any number of self-hosted servers side by
  side, each with its own identity, contacts, chats and pictures. Switch
  with one tap from the strip at the top of the chat list; `+` adds a
  server (or the cloud). Joined servers that are not open still notify —
  "2 new messages" on that space, nothing more until it is opened — and
  Firebase runs only while the cloud space is open
- **Offline start** — after five seconds without the server, go in on your saved identity
- **Unread Counts** — per-conversation badges, cleared when you open the chat
- **Delivery Receipts** — one tick when handed to a transport, two when the
  recipient's device confirms it stored the message, accent when they read it.
  Read receipts can be turned off in Profile
- **Replies** — swipe a message left to quote it; the quote travels with the
  reply so the far end renders it against its own copy, and tapping a quote
  jumps to the message it answers
- **Message actions** — long-press for reply, copy, star, delivery details,
  or delete
- **Delete for everyone** — asks the other phone to remove one of your
  messages, leaving a placeholder on both sides. The request is queued until
  their phone confirms it, so it still lands if they are offline now, and
  your placeholder shows whether it has. A phone only obeys a delete for a
  message *that peer sent*, in *that* conversation. What it cannot do, and
  the app says so: unsee a message already read, or bind a modified client.
  Plain *delete for me* stays local, and SQLite's `secure_delete` overwrites
  removed text rather than leaving it in free pages
- **Starred messages** — keep messages across conversations in one list.
  Stars are local and never sent, so the other end is not told what you kept
- **Search** — over conversations and message text, across every chat or
  within one. It reads the local database; there is no server index to query
- **Pin and mute** — pinned chats hold the top of the list however quiet they
  go; muted ones still deliver and still count as unread, silently. Mute is
  mirrored to settings so a push woken in a background isolate obeys it
  without needing the database key
- **Mark as unread** — puts the badge back on a chat you want to return to
- **Stickers** — a built-in pack of 18 animated pixel stickers, drawn in each
  skin's own colours. Only the sticker's *name* crosses the wire, a few
  bytes, so they work over every transport including radio. The art lives in
  [`tool/gen_stickers.py`](tool/gen_stickers.py)
- **Photos** — from the gallery or the camera. Re-encoded on the phone before
  sending, which shrinks them and drops the metadata a camera writes into
  every photo, GPS position included. They travel over a direct link or
  Nearby only — never radio, never the server — encrypted in 12 KB chunks
  that the receiver verifies one by one, and are stored encrypted on both
  phones under a key that lives only in the encrypted database
- **GIFs** — from the keyboard (Gboard's GIF search hands the app the file),
  or from a GIPHY search in the app when built with
  `--dart-define=GIPHY_API_KEY=...`. Either way the chosen GIF is sent as a
  file, so the person receiving it never contacts GIPHY. Searching does go
  to GIPHY from your phone, and the app says so. Keyboard *stickers* — told
  apart from GIFs by their transparent edges — arrive as stickers, without
  a bubble, never flattened to JPEG
- **Photo editor** — before sending: crop (free or square), rotate, draw in
  six colours, and **redact** — pixelate or black out a face, a number plate,
  an address. Pixelation is deliberately coarse (48 blocks across the photo)
  because fine mosaics over text can be reversed. Edits are kept as
  instructions and burned in only at send time, from a fresh decode, so the
  preview is fast and the result sharp. Up to ten photos at once, each with
  its own caption; an **HD** switch sends them at 2560px instead of 1600px
- **Viewer** — swipe through a chat's photos, double-tap to zoom, share,
  **save to gallery**, forward, or jump to the photo in the chat. Saving and
  sharing say once that the copy they make is outside ByteChat's encryption
- **Media** — every photo in a conversation in one grid, from the contact's
  profile or the chat menu
- **Forward** — any message, sticker or picture to another contact. A
  forwarded picture is re-encrypted under a new key, not re-compressed
- **Day dividers** — Today, Yesterday, the weekday within the last week, and
  the date beyond that
- **Carriers** (opt-in, both sides) — when someone is offline and nothing
  can reach them, up to six of your contacts who have opted in carry a
  sealed copy and hand it over the next time they meet them. Carriers
  cannot read a copy, tell who it is for or who wrote it, or be made to
  delete it by anyone but the sender and recipient; copies are a few fixed
  sizes, are deleted lazily once delivered, and expire after 72 hours.
  Carrying runs only on links already open, after the owner's own traffic,
  and never wakes a phone. Read receipts can come back the same way, later
  and through a different carrier. Text for now; pictures next. Design,
  threat model and sources: [`docs/carriers.md`](docs/carriers.md)
- **Profile pictures** — a photo (cropped square) or a GIF, up to 2 MB.
  Never uploaded: the picture's description rides in the profile two phones
  swap when they link, and the picture follows phone to phone by the same
  encrypted chunk transfer as a chat photo. Only your contacts can fetch it,
  and they see it after your phones next link. Until then, and if you never
  set one, your mascot or identicon stands in
- **Mascots** — pick a pixel character (skull, ghost, cat, robot…) that
  contacts see. Only the *name* crosses the wire; the art ships with the app,
  so nobody uploads a picture of themselves and it works with no network
- **Presence** — Online/offline status and "last seen" timestamps
- **Local History** — Conversations live in an on-device SQLite database,
  **encrypted with SQLCipher** under a key held in the platform keystore
- **Pinned Keys** — A peer's public key is recorded the first time it is seen
  and never silently replaced; compare safety numbers to verify it
- **Connect Codes** — Reachable only via `@username` + a 6-digit PIN; no user directory
- **QR codes** — show your connect code as a QR, or scan someone else's. The
  QR also carries your public key, straight from your phone, so scanning in
  person checks it against the key the server hands out for that account: a
  match marks the contact verified, the same as comparing safety numbers,
  and a mismatch — the shape an impostor key takes — is refused. Scanning a
  contact who has reinstalled confirms their new key the same way. The code
  is decoded on the phone; no camera frame leaves it
- **Profile** — Edit name, about and username; rotate your PIN
- **Styles** — Eight retro looks built to be read: phosphor terminal,
  matrix, amber monitor, synthwave, cassette futurism, desktop 95, aqua
  night and brutalist paper. Each pairs a reading face made for long text
  with a louder heading face, and every palette is tested to keep message
  text at 7:1 contrast or better. Settings → Appearance lets you swap the
  reading font, the heading font and the background on any style, and turn
  motion down or off. Choices stay on the device
- **Backgrounds** — scanlines, code rain, stars, a synthwave horizon,
  drifting mesh, film grain, graph paper, and two Hero Patterns tiles
  (circuit board, topography). They sit under every screen, dim and hold
  still inside a conversation, pause when the app is in the background,
  and stop entirely when the system asks for reduced motion
- **Settings** — split into Privacy, Notifications, Chats, Appearance,
  Connectivity and About, instead of one long page

## Screens

| Screen | Description |
|--------|-------------|
| `AuthScreen` | Sign in / sign up (username claimed at sign-up), password reset |
| `UsernameSetupScreen` | Claims a handle for accounts that don't have one yet |
| `HomeScreen` | Your conversations; no user directory |
| `ChatScreen` | Real-time 1:1 text conversation |
| `SearchScreen` | Finds a chat or a message, across all chats or within one |
| `StarredScreen` | Messages kept for later, from every conversation |
| `PictureScreen` | A chat's pictures, to swipe, zoom, share, save, forward |
| `PhotoEditScreen` | Crop, rotate, draw, redact and caption before sending |
| `MediaScreen` | Every picture in a conversation |
| `ConnectScreen` | Scan a QR code, or enter a `@username` + PIN, to start a chat |
| `MyQrScreen` | Your connect code and key as a QR |
| `ScanScreen` | The camera, reading someone's code |
| `ContactScreen` | A peer's profile, plus safety-number verification |
| `CarrierScreen` | Opt in to sending through, and carrying for, contacts |
| `NearbyScreen` | Contacts in Bluetooth range, search, Bluetooth options |
| `ConnectingScreen` | Waiting for the server, with the offline way in |
| `ModeChoiceScreen` | First launch: your first space — a server, or ByteChat cloud |
| `ServerJoinScreen` | Find a self-hosted server (scan, paste, local network) and join |
| `ServerPendingScreen` | Waiting for the owner to approve |
| `ServerSettingsScreen` | This space: name, server status and addresses, leaving, removing |
| `ProfileScreen` | Your picture, name, about, handle and connect code |
| `SettingsScreen` | Settings home: profile card, then one entry per area |
| `AppearanceScreen` | Style, reading font, heading font, background, motion |
| `CreditsScreen` | Who made the fonts and patterns, and their licences |

## Project Structure

```
lib/
├── main.dart                    # App entry, Firebase init, providers
├── firebase_options.dart        # 🔑 Generated by flutterfire configure
├── models/
│   ├── user_model.dart          # Public profile (server-side)
│   ├── contact.dart             # A peer you added (device-only)
│   └── message.dart             # Local message + delivery status
├── services/
│   ├── auth_service.dart        # FirebaseAuth wrapper + user profile sync
│   ├── notification_service.dart # Local notifications, raised on this device
│   ├── user_service.dart        # Profiles, username claims, code lookup
│   ├── crypto_service.dart      # X25519 keys, sealing for every transport
│   ├── db_key.dart              # SQLCipher key, held in the platform keystore
│   ├── local_db.dart            # Encrypted contacts, history and outbox
│   ├── signaling_service.dart   # WebRTC handshake via Firestore
│   ├── peer_service.dart        # Peer connections + data channels
│   ├── relay_service.dart       # Drains the retired relay; cannot send
│   ├── message_service.dart     # Direct → nearby → outbox delivery ladder
│   ├── peer_session.dart        # Per-user transport lifecycle
│   └── background_service.dart  # Android foreground service
├── screens/
│   ├── auth_screen.dart         # Login / signup
│   ├── username_setup_screen.dart # Claim a handle
│   ├── home_screen.dart         # Conversation list
│   ├── chat_screen.dart         # Conversation view
│   ├── connect_screen.dart      # Add a contact by connect code
│   ├── contact_screen.dart      # Peer profile + safety-number check
│   └── profile_screen.dart      # Profile management
├── utils/
│   ├── theme.dart               # Styles, fonts, backgrounds → ThemeData
│   ├── font_licenses.dart       # Puts each font's licence on the licence page
│   ├── safety_number.dart       # Shared fingerprint of two public keys
│   └── helpers.dart             # Time formatting, initials, username/PIN rules
└── widgets/
    ├── connect_code_card.dart   # Shareable @handle + PIN
    └── pixel/
        ├── pixel_art.dart       # Deterministic pixel identicons
        ├── pixel_kit.dart       # Buttons, fields, tags, cards, sprite icons
        └── pixel_dialogs.dart   # Hard-edged dialogs, prompts and toasts

packages/
├── bytechat_ui/                 # Styles, fonts, icons, backgrounds, widgets
│   └── assets/                  # Fourteen OFL faces + 16px sprites
└── bytechat_server/             # Self-hosted server: protocol, server, client

server_app/                      # ByteChat Server (Flutter, desktop first)
```

### Styles

The look is a `Look`: a `UiStyle` (palette, reading face, heading face,
corner shape, card finish, background, page motion) plus the reader's
overrides — reading font, heading font, background, motion level.
`ThemeController` keeps it in `shared_preferences`; nothing about it reaches
the server. A skin chosen in an earlier version is mapped to the nearest
style on first launch.

Backgrounds are painted once, under the navigator (`BackdropLayer`), at
20 fps at most, and only while something moves: never in the background,
never with reduced motion, and dimmed and held still inside a conversation.
Repeating patterns are drawn into a tile once and repeated by a shader.

`test/style_test.dart` holds every style to the readability bar: 7:1 for
message text on the page and on cards, 4.5:1 for secondary text and button
labels, 3:1 for accents, and a narrow-phone layout check.

To see every style without a device:

```bash
flutter test --update-goldens test/preview/style_preview.dart
# writes test/preview/goldens/<style>.png
```

That file is deliberately not named `*_test.dart`, so `flutter test` ignores
it — the images are for looking at, not a regression suite.

### Credits

All fonts are under the SIL Open Font License 1.1 and ship with their
licence texts (shown under Settings → About → Credits):
JetBrains Mono (JetBrains), IBM Plex Mono (IBM), Commit Mono (Eigil
Nikolajsen), Atkinson Hyperlegible Mono (Braille Institute), Space Grotesk
(Florian Karsten), Martian Mono (Evil Martians), Oxanium (Severin Meyer),
Chakra Petch (Cadson Demak), Space Mono (Colophon), Departure Mono (Helena
Zhang), VT323 (Peter Hull), Share Tech Mono (Carrois Type Design), Silkscreen
(Jason Kottke) and Pixelify Sans (Stefie Justprince). Sources are listed in
`packages/bytechat_ui/assets/fonts/NOTICE.md`.

The circuit-board and topography backgrounds are from
[Hero Patterns](https://heropatterns.com) by Steve Schoger, CC BY 4.0. The
other backgrounds are drawn in code and are part of this project.

## Firebase Setup (Required)

The app **will not run** until you connect your Firebase project. These files
are deliberately **not in the repository**, because they carry a project's API
keys — `flutterfire configure` writes them for you:

    lib/firebase_options.dart
    android/app/google-services.json
    ios/Runner/GoogleService-Info.plist

A fresh clone will not compile until Step 4 below has been run.

### Step 1: Create a Firebase Project

1. Go to [Firebase Console](https://console.firebase.google.com/)
2. Click **Add Project** and follow the prompts

### Step 2: Enable Services

In your Firebase project:

1. **Authentication** → Sign-in method → Enable **Email/Password**
2. **Firestore Database** → Create database (start in production mode)

### Step 3: Install Firebase CLI & FlutterFire CLI

```bash
npm install -g firebase-tools
firebase login
dart pub global activate flutterfire_cli
```

### Step 4: Configure FlutterFire

```bash
flutterfire configure --project=your-project-id
```

This generates `lib/firebase_options.dart` with real config (overwriting the placeholder).

### Step 5: Deploy Security Rules

```bash
firebase deploy --only firestore:rules
```

### Step 6 (optional): Deploy the wake functions

Two triggers, both of which push **contentless** signals only:

- `nudgeRecipientOnPending` — tells someone "you might have new messages" when
  a peer starts holding mail for them.
- `wakeSendersOnPresence` — tells the holder "they are reachable now" so the
  outbox drains.

Without these, delivery still works, but only while both people happen to
have the app open at the same time.

```bash
firebase deploy --only functions
```

Requires the **Blaze** plan — not for FCM (free on Spark) but because Cloud
Functions deploys go through Cloud Build. The same `functions/index.js` logic
runs unchanged on any host that can hold a service account (e.g. a Cloudflare
Worker) if you prefer to stay on Spark.

## Run the App

```bash
flutter pub get
flutter run
```

## Firestore Data Model

### `users/{uid}`
```
{ uid, email, displayName, username, about, createdAt, lastSeen, isOnline }
```
Readable by id, but **not listable** — you cannot enumerate users.

### `users/{uid}/private/connect`  (owner-only)
```
{ username, pin }
```
The owner's copy of their code. Kept off the public profile so a uid alone
never reveals the PIN.

### `usernames/{username}`
```
{ uid }
```
Uniqueness registry. Never readable: a `create` simply fails if the handle is
taken, which makes the claim batch atomic.

### `connect/{username}_{pin}`
```
{ uid }
```
**The document id is the secret.** Rules allow `get` but deny `list`, so a code
resolves only for someone who already has both halves, and the collection
cannot be enumerated. This is what makes a handle alone useless.

### `signals/{id}`  — ephemeral
```
{ to, from, type: "offer"|"answer"|"candidate", payload, createdAt }
```
WebRTC handshake data only. Deleted by the recipient the instant it is applied.

### `relay/{id}`  — retired, write-closed
```
{ to, from, sealed: { epk, nonce, ct, mac }, createdAt }
```
Formerly the fallback for peers who were both online but could not connect
directly. The payload was sealed and deleted on pickup, but it was still
message content resting on a server awaiting collection — so `create` is now
denied in the rules and the client has no method to write one. The collection
survives read-only so recipients can drain and delete anything an older build
left behind.

### `nudges/{uid}`
```
{ lastNotifiedAt }
```
When this person was last nudged, so a queue of ten messages does not become
ten notifications. Written only by the wake function; no client can read or
write it.

### `pending/{fromUid}_{toUid}`
```
{ from, to, updatedAt }
```
"A is holding messages for B" — metadata for the wake push. No content.

### There is no messages collection
Chat history exists solely in each device's SQLite database.

## Dependencies

| Package | Purpose |
|---------|---------|
| `firebase_core` | Firebase initialization |
| `firebase_auth` | Email/password authentication |
| `cloud_firestore` | User index, signaling, delivery flags |
| `firebase_messaging` | Contentless wake pushes |
| `flutter_webrtc` | Peer-to-peer data channels |
| `nearby_connections` | Bluetooth / BLE / Wi-Fi Direct delivery (Android) |
| `permission_handler` | Runtime permissions for Nearby |
| `sqflite` | On-device history and outbox |
| `cryptography` | X25519 + AES-GCM message sealing |
| `flutter_secure_storage` | Keychain / EncryptedSharedPreferences for the private key |
| `flutter_foreground_task` | Keeps delivery running on Android |
| `provider` | State management |
| `uuid` | Unique message IDs |
| `intl` | Date/time formatting |

## Platform Support

- ✅ **Android** — full support, including background delivery
- ⚠️ **iOS** — works while the app is open; iOS has no long-running background
  service, so queued messages wait until the app is next opened
- ⚠️ **Web** — no local SQLite and no foreground service

## Bluetooth (Android)

Uses Google Nearby Connections, which negotiates Bluetooth, BLE and Wi-Fi
Direct itself and picks the fastest link available. Two contacts in the same
room can talk with no server, router, or internet.

- **Anonymous until proven.** A phone advertises a random name that changes
  every 20 minutes — never its uid, handle or key. Phones that find each
  other connect, and each sends a fresh nonce and a one-off X25519 key, then
  a padded, shuffled list of proofs, one per contact:
  `HMAC(pairKey, nonces ‖ ephemeral keys)`. The pair key comes from both
  identity keys, so only those two contacts can compute or check it.
  Matching a proof recognises the contact *and* proves they hold their key.
  A stranger gets random-looking bytes that differ every time, and is
  disconnected at once and not dialled again for 15 minutes.
- **Why not a tag from the public key?** Public keys are published; a tag
  anyone can compute from one lets anyone recognise anyone.
- **Sessions are forward secret and bound to the pair.** Session keys mix
  the ephemeral exchange with the pair key, so even a relay passing the
  proofs along cannot read or forge a frame. Frames carry counters; a
  replay is refused. The sender of a message is the contact the link
  proved, never a field in the message.
- **Existing contacts only.** Being near someone is not consent to chat. Both
  phones must already have each other as contacts (the first message, or a
  QR scan, does that) before Bluetooth recognises them.
- **Prefer Bluetooth.** Optional: a contact in range is reached over
  Bluetooth even when a direct internet link is open, so nothing crosses the
  internet while you are together. Out of range, the usual order applies.
- **Search.** The Bluetooth screen (home menu → bluetooth) lists contacts in
  range, counts other ByteChat phones without learning anything about them,
  and has a search button that forgets the stranger list and looks again.
  Automatic linking can be turned off to save battery; a search by hand
  still works, and so do searches started by your contacts.
- **Hopping.** Contacts in range link automatically, and every link runs
  the carrier exchange. So a message can travel sender → carrier →
  recipient entirely over Bluetooth, hours apart, with no internet anywhere
  on the way (see Carriers). Carriers are contacts who opted in; strangers
  in range never carry anything.
- **Android only.** On iOS the transport is inert and the others carry on.
- **Range is roughly a room**, and the app must be open on both phones.

## Opening without the internet

If the server has not answered after five seconds, the opening screen
offers **enter offline**, using the name and handle saved the last time it
did. Everything local works — reading, Bluetooth, radio, carriers — and the
outbox, presence and profile catch up when the connection returns. A phone
that has never loaded your profile needs the internet once.

## Known limits

- **History is device-local.** Reinstalling or switching phones starts empty.
- **NAT traversal.** Direct connections fail on some networks, notably mobile
  carrier-grade NAT. There is no server-side fallback by design, so those
  messages **wait in the outbox** until a path exists. Supply a TURN server to
  close the gap without giving anything up — TURN forwards packets and stores
  nothing, and the data channel's DTLS keys are end-to-end, so its operator
  sees ciphertext in transit and nothing at rest:

  ```bash
  flutter run \
    --dart-define=TURN_URL=turn:turn.example.org:3478 \
    --dart-define=TURN_USERNAME=user \
    --dart-define=TURN_CREDENTIAL=secret
  ```
- **Your IP is visible to the peer** you are connected to. That is inherent to
  P2P, and the trade against routing everything through a server.
- **Read receipts are optional but delivery receipts are not.** Delivery
  acknowledgement is how the transport knows not to lose your message, so it
  cannot be turned off. Only the "they read it" step is a setting.
- **Notifications need the app to be reachable.** The nudge is delivered by
  FCM, so it needs network and Google Play services. Step 5 above only
  completes if the sender's device is awake to push — if it is not, the
  message is delivered the next time both are up.
- **The nudge is not replaced by the real message.** Android identifies a
  notification by tag and id, and the id FCM picks for its own banner is not
  knowable from the app, so the contentless nudge sits alongside the local
  notification until it is tapped or dismissed.
- **Silent pushes are unreliable on iOS**, and on Android under Doze. The
  visible nudge is what makes the loop work at all; the silent
  `flush_outbox` push is an optimisation on top.
- **Nearby needs the app open.** Advertising and scanning stop when the app is
  killed; the Android foreground service is what keeps it alive.
- **Presence is a heartbeat, not a fact.** A device that is killed or loses
  power cannot write "offline", so peers are treated as offline once their
  heartbeat goes stale (see `Presence` in `utils/helpers.dart`).
- **Encryption is ECIES, not a Double Ratchet.** Each message uses a fresh
  ephemeral *sender* key, but the recipient key is long-lived: there is no
  post-compromise recovery, and a leaked long-term key opens any recorded
  ciphertext addressed to it.
- **Metadata is not private.** The server never sees message content, but it
  does see who is waiting on whom (`pending/`), who is online, and the `to`
  and `from` of each signalling document. This is a content-privacy design,
  not an anonymity one.
- **First contact is trust-on-first-use.** The first key seen for a peer is
  the one that gets pinned. Verifying safety numbers is what upgrades that
  assumption into a check — until then, a key substituted *before* you ever
  connect would go unnoticed.

## Notifications

The hard part of a serverless mailbox is that nobody is holding the message
for you: if both people are never awake at once, nothing moves. The loop that
breaks that tie:

1. Alice sends to an offline Bob. The message stays in her outbox and
   `pending/alice_bob` is written — metadata only.
2. `nudgeRecipientOnPending` pushes Bob a **contentless** notification: *"You
   might have new messages."* No sender, no text, no count. Google's push
   infrastructure and Bob's lock screen learn only that he was nudged.
3. Bob opens the app; his presence flips to online.
4. `wakeSendersOnPresence` pushes Alice a silent "drain your outbox" signal.
   If her app is backgrounded, it arrives in a separate isolate that forwards
   it to the live one over a named port (`MessageService.wakePortName`).
5. Alice's device delivers peer-to-peer, and Bob's device raises a **local**
   notification with the real handle and message text — added on the device,
   after decryption, by `notification_service.dart`.

Nudges are rate-limited to one per person per 15 minutes, and are skipped
entirely if the recipient is already live.

### The push server

Pushes come from a small self-hosted server, **not** Cloud Functions:

    https://byte-chat.on-forge.com

It lives in the `byte-chat-server` repository and exists for one reason —
sending an FCM message needs a service account, which cannot ship inside the
app. Cloud Functions would have needed the Blaze plan; this does not.

The app talks to it over four authenticated routes (`Authorization: Bearer
<firebase id token>`; the uid always comes from the verified token, never from
the body):

| When | Call |
|---|---|
| A push token is issued or refreshed | `POST /v1/devices/register` |
| A delivery fails and mail is queued | `POST /v1/notify/waiting` |
| The app comes to the foreground | `POST /v1/presence/online` |
| Sign out | `POST /v1/devices/unregister` |

`notify/waiting` answering `200 {skipped: "recipient_live" | "cooldown" |
"no_devices"}` is a normal outcome, not a failure.

Its pushes carry **no message text** — the server has never seen one. What it
does put on a lock screen is the sender's handle and a count, both already
readable from the public `users` document.

Three values must stay in lockstep across the two repos, or notifications go
missing in ways that look like bugs:

| App | Server |
|---|---|
| `Presence.staleAfter` (2 min) | `PRESENCE_STALE_MS` |
| `NotificationService.channelId` | `CHANNEL_ID` |
| `ServerConfig.pushServerUrl` | the deployed address |

Point the app at a different instance without editing anything:

```bash
flutter run --dart-define=PUSH_SERVER_URL=http://192.168.1.83:8787
```

`functions/index.js` is kept as the reference the server was ported from. It
was never deployed. **Never run both** — each would notify, and every offline
send would produce two notifications.

### Without a push server

Sending an FCM message needs a service account — which cannot ship inside the app, because anyone holding it
could push to every user. So the *push* half genuinely requires a server.

The delivery half does not. The `pending/{from}_{to}` flag is the only signal
that says "there is mail waiting", and the recipient is allowed to read the
flags addressed to them. So a running app watches its own flags and, when one
appears, **opens the link itself** — which fires the sender's sync-on-link and
drains their outbox. It also raises the same contentless "You might have new
messages" notification locally.

| Situation | With the push server | Without |
|---|---|---|
| Sender running, recipient appears | ✅ push wakes sender | ✅ presence watcher |
| Recipient running, sender holding mail | ✅ push nudges recipient | ✅ flag watcher dials out |
| Either app **not running** | ✅ push wakes it | ❌ waits until opened |

So the push server buys exactly one thing: reaching a device whose app is not
running. Everything else works with no server at all.

## Delivery

`RTCDataChannel.send()` resolving means the bytes reached the channel, not the
peer — and a channel can report itself open long after the other device has
gone. Treating that as delivery is how messages disappear.

So delivery is decided by the **recipient**, not the local transport:

| Status | Means |
|---|---|
| `pending` | Never left this device. Nothing is on a server either. |
| `sent` | Handed to a transport. One tick. Not proof of anything. |
| `delivered` | The peer's device acknowledged storing it. Two ticks. |
| `read` | The peer opened the conversation. Two accent ticks. |

Receipts (`Envelope.ack` / `Envelope.read`) travel the same sealed,
device-to-device paths as messages, so the server learns nothing from them.
They are never queued: a lost receipt costs one redelivery, and redelivery is
free because the receiver dedupes on message id and re-acknowledges.

Anything stuck in `sent` past `LocalDb.ackTimeout` (30s) is sent again. That
is what turns "the channel lied about being open" from lost mail into a retry.

**Ordering.** A conversation is sorted by *arrival*, not composition
(`COALESCE(received_at, sent_at)`). A message written five minutes ago and
delivered only now belongs at the bottom where the reader is looking —
filing it into scrollback they have already read past is indistinguishable
from losing it. Its bubble says `SENT 2:03 PM · ARRIVED 2:08 PM` so the
out-of-order timestamp explains itself.

**Profiles on link.** Handle, display name, about and mascot ride an
`Envelope.profile` every time a transport comes up. Reading them off the
server once, when a contact was added, is why a renamed peer stayed renamed
only on their own phone — and it never worked at all over Nearby with no
network.

**Sync on link.** When a transport to a peer comes up — a data channel opens,
or a Bluetooth handshake recognises a contact — both sides exchange
`Envelope.sync`: *"push me anything you are holding."* A live link is a far
better delivery signal than presence, which is only a server's opinion about
whether a path might exist.

## Radio

An optional fourth transport: an ESP8266 + SX1278 LoRa board per person,
reached over the board's own WiFi access point or over USB-OTG. Connect one in
**Profile → Transport → Radio module**. The firmware is in
[`firmware/lora_bridge.ino`](firmware/lora_bridge.ino) and is a dumb pipe — it
neither knows nor needs to know what it is carrying.

Radio is a broadcast medium. Every board in range hears every packet and the
app cannot change that, so it controls what the packets *are* and *when* they
go. The protocol is in
[`radio_transport.dart`](lib/services/radio/radio_transport.dart) and its
cryptography in [`radio_crypto.dart`](lib/services/radio/radio_crypto.dart).

**Handshake.** Two frames, then everything runs under a session key:

```
HELLO   sealed to their pinned key:  n_I ‖ e_I          (challenge, one-off key)
ANSWER  sealed to our pinned key:    n_I ‖ n_R ‖ e_R
session = HKDF( X25519(e_I, e_R) ‖ pairKey ‖ n_I ‖ n_R ,  e_I ‖ e_R ‖ direction )
```

- **Only the two contacts can link.** Each challenge travels sealed to one
  identity, so deriving the session proves both private keys are present.
  Nothing moves until it completes: `canReach()` is false until then, and it
  is the only gate the delivery ladder consults.
- **Every frame after that is authenticated to its sender**, not merely
  sealed to its recipient (anyone can seal to a public key). A 4-byte counter
  serves as the nonce and is accepted once, so recorded frames cannot be
  replayed. The clear header is bound as associated data.
- **Forward secrecy.** `e_I` and `e_R` are thrown away with the session, and
  sessions are replaced every 30 minutes. A private key stolen later opens
  the recorded handshake but cannot recompute `X25519(e_I, e_R)`.
- **No identities on air.** Frames carry only an 8-hex tag,
  `HMAC(pairKey, window ‖ direction)`, where `pairKey` comes from the two
  identity keys and `window` is a 15-minute slot. Tags differ for every pair
  of people and change every window, so a listener cannot tell who is
  talking, connect your conversation with one person to your conversation
  with another, or follow a device across days. The cost: phones read the
  window off their own clocks, and must agree to within about 15 minutes.

**Delivery.** The board is half duplex and has a small serial buffer, so:
one frame is written at a time, and only after the board echoes that the last
has left the antenna; after any question (hello, answer, ping, data) only
replies may transmit until it is answered; nobody transmits in the moment
after a packet is heard; data is acknowledged and retransmitted at the radio
layer; hails back off per contact; crossed hellos are settled by key order;
pings detect a peer that has gone or restarted. A frame is `B3|tag|T|id|i|n|`
plus up to 199 characters, and a handshake or a short message fits in one.

This is all exercised against a simulated channel — half duplex, collisions,
loss, a board that goes deaf while reporting a packet — in
[`radio_link_sim_test.dart`](test/radio_link_sim_test.dart), including an
eavesdropper who replays, forges, tracks tags across windows, and later steals
both identity keys.

What is **not** hidden: that frames were sent, when, how large, and — to
anyone with direction-finding equipment — from where. The protocol is built
from standard primitives (X25519, HKDF-SHA256, HMAC-SHA256, AES-256-GCM) but
has not been independently reviewed.

⚠️ The reference firmware transmits on **433 MHz**, which is **not
licence-exempt in India** except for narrow low-power indoor cases. The
licence-free band here is **865–867 MHz**; retune the board and use a matching
module before using this anywhere but a bench.

## Encryption

Three layers, each doing a different job.

**In flight.** Every message body is sealed before it leaves the device, on
both transports — including the direct WebRTC one, whose DTLS keys are
negotiated through a handshake the signaling server can see. The seal is
X25519 ECDH to the peer's pinned key with a fresh ephemeral sender keypair per
message, HKDF-SHA256, then AES-256-GCM (`crypto_service.dart`). GCM's tag
means nothing in the middle can alter a message undetected.

**At rest.** The message database is SQLCipher-encrypted (`local_db.dart`)
with a 256-bit key from the platform CSPRNG, stored in the Keychain or the
Android KeyStore and never written beside the database (`db_key.dart`). An
existing plaintext database is migrated once, in-engine, via
`sqlcipher_export`. If the key and the file ever fall out of sync — a restored
backup, a wiped keystore — the app rebuilds an empty vault rather than
refusing to start.

**Identity.** A peer's public key is pinned on first sight and never replaced
by a profile refresh. If the key on offer stops matching, delivery to that
peer stops, the conversation shows a warning, and the change has to be
accepted by hand. `ContactScreen` derives a safety number — a shared pixel
glyph plus 40 digits — from both public keys, for comparing out of band.

The connect PIN is deliberately *not* mixed into the safety number: the
server already knows it, since the connect document's id is
`{username}_{pin}`, so including it would add no defence against the attacker
the check exists to catch.

## License

GPL-3.0. See [LICENSE](LICENSE).

    ByteChat
    Copyright (C) 2026 Aryan Vora, Saurabh Kumar Yadav

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.