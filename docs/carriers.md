# Carriers: store-and-forward through other people's phones

Status: **phase 1 — text, stickers and receipts.** Pictures are designed for
below and come next.

When the person you are writing to is offline and nothing can reach them,
ByteChat can hand sealed copies of the message to a few of your contacts who
have agreed to *carry*. Whichever carrier next meets the recipient — over a
direct link, Nearby, whatever happens to connect them — hands it over. Once it
has arrived, every copy deletes itself as carriers next meet anyone.

Both sides are opt-in and off by default: carrying for others, and sending
through carriers.

## Goals

1. A carrier cannot read what it carries.
2. A carrier cannot tell who a bundle is for.
3. A carrier cannot tell who wrote it (it can see who *handed* it over).
4. Nobody but the sender or recipient can make carriers delete a copy.
5. Carriers are never woken, never dial anyone, and never lag: carrying
   happens only on links that already exist, after the owner's own traffic.
6. Copies are deleted after delivery, and expire regardless after 72 hours.

## Non-goals (honestly)

- Hiding that you have carrying switched on. Your contacts see it, because
  senders need to know whom to hand copies to.
- Hiding the depositor. A carrier knows which contact handed it a bundle; it
  cannot know whether that contact wrote it.
- Hiding the shape of traffic from the server. Dialling over the internet
  goes through signalling that sees who connected to whom, and when. A
  sender dialling a carrier, and later the recipient dialling the same
  carrier, is a correlation the server could draw. Nearby avoids the server
  entirely; prefer it where it is possible.
- Forward secrecy for carried mail. Bundles are sealed to long-term keys, as
  ByteChat's other offline messages are.
- Strangers as carriers. Bluetooth is now anonymous (see README →
  Bluetooth): contacts in range link automatically, so carrier hops already
  run over Bluetooth with no internet. Carrying for strangers is still out:
  a stranger has no stable identity to budget against, so one phone could
  pose as many and push out everyone else's mail, and every stranger
  bundle is one more thing a seized phone holds.

## Keys

Each pair of contacts shares a **pair key**, computed independently by both:

    pair  = HKDF(X25519(my static, their static),
                 "bytechat/carry/pair/v1|" + lowerKey + "|" + higherKey)
    dir   = HKDF(pair, "dir|" + senderKey + ">" + recipientKey)

`dir` differs per direction, so a bundle from A to B never matches the tags B
expects from A's replies. **Carriers cannot compute either key** — unlike a
tag keyed to a public key (Bitchat's design, where anyone who has heard the
recipient can recognise their mail).

## A bundle on the wire

| field   | size  | what                                                    |
|---------|-------|---------------------------------------------------------|
| `nonce` | 16 B  | random                                                  |
| `tag`   | 16 B  | `SHA-256(s)[:16]` where `s = HMAC(dir, "burn|" + nonce)` |
| `body`  | 1 KiB | AES-256-GCM under `HMAC(dir, "key|" + nonce)`, padded   |

The body holds the ordinary end-to-end message envelope — itself sealed to
the recipient's identity key — plus padding to a fixed 1 KiB, so every text
bundle is the same size. Nothing else is on the wire: no version, no
timestamp, no sender or recipient id, no hop count.

The body key and the burn secret `s` come from `dir` under different labels.
Revealing `s` to delete a bundle reveals nothing that opens it.

## Finding your bundles

When any two ByteChat phones are linked and one of them carries, after both
have finished their own traffic:

1. They swap **burns** (below), so known-delivered copies go first.
2. The carrier offers the **tags** it holds.
3. The other phone checks each tag against every contact:
   `SHA-256(HMAC(dir_in, "burn|" + nonce))[:16] == tag`. This needs the
   nonce, so the carrier offers `(nonce, tag)` pairs.
4. It asks for its matches **and random others** as decoys, so the carrier
   cannot tell which were really for it. Decoys are discarded unopened.

Matching is local: the recipient's contacts and expected tags never leave the
phone.

## Delivery and deletion: burns

On opening a bundle, the recipient computes `s` and, after a random delay of
up to ten minutes, starts passing it to every phone it links with. A carrier
holding a bundle whose tag is `SHA-256(s)[:16]` deletes it, and keeps `s`
until the bundle's lifetime would have ended, passing it on in turn.

- Only the sender and the recipient can compute `s`. A burn cannot be forged
  to make carriers drop someone else's mail — the attack that cuts delivery
  by a third or more in the literature (Choo, Chan, Chang 2010).
- A burn names no one: it is 32 random-looking bytes.
- Carriers are never contacted to delete anything. Burns travel on links that
  happen anyway (the "vaccine" scheme of Zhang et al. 2007), and the 72-hour
  lifetime is the backstop.
- **Delivery receipts come free:** the sender recognises its own `s` coming
  back and marks the message delivered.

## Read receipts (opt-in)

If the sender asked to be told, and the recipient has read receipts switched
on, the recipient sends the ordinary read receipt back as a bundle of its own
(reverse direction), after a random delay and not through the carrier that
delivered — a direct answer through the same carrier is exactly the timing
pattern statistical-disclosure attacks use (Martiny et al., NDSS 2021).

## Spray and wait

The sender hands out at most **6 copies**, one per carrier, and carriers hand
to the recipient only — never to other carriers (source spray-and-wait,
Spyropoulos et al. 2005). Copies are capped, so a message cannot spread
without bound, and a lost carrier costs one copy, not the message.

## Carrier limits

| limit                | value     | why                                             |
|----------------------|-----------|-------------------------------------------------|
| lifetime             | 72 h      | covers the day-plus tail of human contact gaps  |
| store                | 5–50 MB, user-set | its owner's phone, its owner's call     |
| per depositor        | 50 bundles | one contact cannot fill it                     |
| eviction             | expired, then burned, then oldest | drop-oldest is optimal at moderate load |
| per link             | 64 bundles each way | a carrier's own traffic is never queued behind carrying |
| bundle size          | checked before parsing | malformed-message bombs (Bridgefy, 2021) |

Bundles are accepted only from contacts. Carried bundles live in the
encrypted database with no screen listing them: the owner sees a setting and
a storage figure, not a list of what they hold.

## What can still be learned

- **A carrier:** that a given contact handed it bundles, when, and how many;
  which phone later took bundles (but not which of them were real, because of
  decoys); that a bundle was delivered, when its burn arrives.
- **Carriers colluding:** that copies in their stores are of the same bundle
  (same tag).
- **The server:** the existing dial graph — who connected to whom and when. A
  sender-to-carrier dial and a later recipient-to-carrier dial can be
  correlated. Nothing about contents, tags or burns ever reaches it.
- **Someone examining a carrier's unlocked phone:** that carrying is on and
  how much is held; nothing about content or recipients without the pair
  keys of the people involved.
- **Someone holding a recipient's phone:** that phone's pair keys, and with
  them the ability to recognise its past bundles in a carrier's store.

## Pictures (next)

Same bundle, larger fixed buckets (256 KiB steps, 2 MB cap), carried only by
carriers who opted in to pictures, and moved only over direct links or Nearby
Wi-Fi — never radio. The picture's encrypted chunks are wrapped again under
the bundle key so a carrier sees one opaque, padded blob.

## Sources

- Spyropoulos, Psounis, Raghavendra — *Spray and Wait* (2005; ToN 2008).
- Vahdat & Becker — *Epidemic Routing* (2000).
- Zhang, Neglia, Kurose, Towsley — *Performance modeling of epidemic routing* (2007): IMMUNE / VACCINE recovery.
- Burgess et al. — *MaxProp* (INFOCOM 2006): network-wide acks, own-traffic-first ordering.
- Choo, Chan, Chang — *Robust routing in DTNs against counterfeit acks* (2010).
- Krifa, Barakat, Spyropoulos — buffer management: drop-oldest.
- RFC 9171 (Bundle Protocol v7): lifetime, status reports off by default.
- Martiny et al. — *Improving Signal's Sealed Sender* (NDSS 2021).
- Albrecht et al. — *Mesh messaging in large-scale protests: breaking Bridgefy* (2021).
- bitchat WHITEPAPER and source (permissionlesstech/bitchat), and the critiques of it by Trail of Bits (2025), Cure53 (2026), BARGHEST (2026).
