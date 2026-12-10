# Self-hosting ByteChat

ByteChat can run entirely on a server you own. The **ByteChat Server** app
(`server_app/`, Flutter, desktop first) is that server; the chat app connects
to it instead of ByteChat cloud. In this mode **Firebase is never
initialised and never contacted** — not for accounts, presence, signalling
or notifications.

A server is a group: everyone who joins it can find and message each other.
People on different servers cannot, except over Bluetooth or radio, which
work between any two contacts.

## Spaces

The chat app holds any number of **spaces**: ByteChat cloud (at most one)
and one per server. Each space has its own identity key, database, pictures
and account settings, so servers cannot tell they are talking to the same
phone, and nothing crosses between spaces. The strip at the top of the chat
list switches between them; switching tears down one space's services and
connections and brings up the next.

Joined servers whose space is not open keep a bare connection (a
"watcher") under that space's identity. It reads and acknowledges nothing —
mail stays sealed on the server — and only raises "new messages on <space>"
and a dot on the switcher. ByteChat cloud has no watcher: Firebase is
started only while the cloud space is open and closed when you leave it.

## Running a server

```bash
cd server_app
flutter run -d macos      # or -d windows, -d linux, or an Android phone
```

First run asks for a name, a port (default **47800**) and who may join:

| Policy | Meaning |
|---|---|
| invite only | An invite code from the owner is required. |
| ask to join | Anyone with the server code may ask; the owner approves under Members. An invite skips the wait. |
| open | Anyone with the server code joins. |

**Overview → Pair a phone** shows a QR code. On the phone: first launch →
*your own server*, or Settings → Connectivity → Server. Scan it, paste the
code, or look for the server on the local network.

Ports: **47800/TCP** (phones), **47800/UDP** (STUN for direct links),
**47801/UDP** (local-network discovery).

The server runs while the app is open. On Android a foreground service keeps
it running with the screen off. iOS cannot host a server in the background.

## Staying reachable when addresses change

A phone knows its server by the server's **key**, not its address. Every
connection proves the key (see the handshake below), so any address that
leads to the server is as good as any other. The phone keeps a list of
candidates and tries them all at once, a moment apart; the first to finish
the handshake wins. Candidates come from:

1. **The pairing code** — the server's addresses when it was paired.
2. **The server itself** — it watches its own addresses (network interfaces,
   the router's public address) and tells every connected phone the moment
   they change.
3. **The local network** — a phone broadcasts a query naming the server's
   key; the server answers from wherever it is now.
4. **Contacts** — when two contacts on the same server meet over a direct
   link or Bluetooth, each passes on the addresses it knows. A wrong hint
   costs one failed attempt: the handshake still decides.
5. **Hostnames** you add under Network — dynamic DNS, a Tailscale name, or a
   `wss://` tunnel URL (Cloudflare Tunnel, ngrok…). These never change, so
   they are tried first.

From outside the home network, the server asks the router to forward its
port (UPnP) and learns the public address. Routers with UPnP off, or behind
carrier-grade NAT, cannot be reached that way; the Overview says so, and a
hostname or tunnel is the fix. If none of these paths works — the server
moved, nobody connected saw it move, and there is no hostname — the phone
cannot find it until one does. That is the one case it does not survive.

## Notifications

The server is the notification server. With *stay connected for
notifications* on, the phone keeps its connection open in an Android
foreground service; new mail arrives over it and raises the normal
notification with the app closed. Without it, messages wait on the server
and arrive when the app opens. iOS cannot keep a connection in the
background, so on iPhones mail arrives on opening.

## Security

**Handshake** (shaped like Noise IK): the phone already holds the server's
static key. Session keys mix three X25519 exchanges — two one-off keys
(forward secrecy), the phone's one-off key with the server's static key
(only the real server can compute it), and the phone's identity key with
the server's one-off key (only the real phone can). The phone's identity
travels encrypted, so someone watching the network sees that *a* phone
connected, not which. Frames are AES-GCM with counters; replays and
reordering are refused. A HELLO more than ten minutes old is refused.

**Identity**: a uid on a self-hosted server is a hash of the identity key.
Every profile the server returns is checked against it, so the server
cannot hand out one person's uid with another's key. (It can still lie
about which uid a *handle* belongs to — as any directory can. Compare safety
numbers, or connect by QR, to rule that out.)

**Mail** is sealed to the recipient's key, so the server cannot read it, and
tagged with an HMAC under a key only sender and recipient can derive, so the
server cannot forge it. Mail that fails the check is dropped.

**What the server does see**: who its members are, when they are online,
and — for mail it holds — who sent mail to whom, when, and how large.
Messages that go over a direct link or Bluetooth never touch it.

**Firebase**: the app reads its mode before anything else and only calls
`Firebase.initializeApp` for ByteChat cloud. Firebase Messaging's automatic
token registration is switched off in the Android manifest and iOS
Info.plist and only turned on at runtime in cloud mode, and STUN for direct
links comes from the server itself rather than Google.

## Code

| Where | What |
|---|---|
| `packages/bytechat_server/lib/src/protocol/` | Handshake, frames, uids, link codes, mail authentication, discovery, STUN |
| `packages/bytechat_server/lib/src/server/` | The server: members, invites, mailbox, presence, signalling relay, UPnP |
| `packages/bytechat_server/lib/src/client/` | The phone's connection: address racing, discovery, reconnection |
| `packages/bytechat_ui/` | The look shared by both apps: styles, fonts, backgrounds, widgets |
| `server_app/` | ByteChat Server |
| `lib/services/server/` | The chat app's side: session, backend, accounts |
| `lib/services/backend/` | The seam between the app and whichever server it uses |

Tests: `dart test` in `packages/bytechat_server` (protocol and server, end to
end over real sockets), `flutter test test/server_mode_test.dart` (the
phone's side against a real server).
