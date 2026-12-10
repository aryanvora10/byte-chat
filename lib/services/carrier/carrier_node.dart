//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'carrier_crypto.dart';

/// A bundle this phone is carrying for someone else.
class HeldBundle {
  HeldBundle({
    required this.bundle,
    required this.depositor,
    required this.receivedAt,
    required this.expiresAt,
  });

  final CarriedBundle bundle;

  /// The contact who handed it over — not necessarily who wrote it.
  final String depositor;
  final DateTime receivedAt;
  final DateTime expiresAt;
}

/// One of our own messages, waiting for carriers to take copies.
class OutgoingCarry {
  OutgoingCarry({
    required this.messageId,
    required this.toUid,
    required this.bundle,
    required this.burn,
    required this.copiesLeft,
    required this.handedTo,
    required this.expiresAt,
    required this.releaseAt,
    this.avoid,
  });

  final String messageId;
  final String toUid;
  final CarriedBundle bundle;
  final Uint8List burn;
  int copiesLeft;
  final Set<String> handedTo;
  final DateTime expiresAt;

  /// Not handed out before this: a read receipt waits a random while, so its
  /// timing does not point back at the message it answers.
  final DateTime releaseAt;

  /// A carrier not to use: the one that delivered the message this answers.
  final String? avoid;
}

/// A burn this phone knows: one it released, or one that deleted something
/// it held. Passed on to every phone met until [expiresAt].
class KnownBurn {
  KnownBurn({
    required this.burn,
    required this.tag,
    required this.expiresAt,
    required this.releaseAt,
  });

  final Uint8List burn;
  final Uint8List tag;
  final DateTime expiresAt;

  /// Kept quiet until this. Released the instant a bundle is opened, a burn
  /// would time the delivery exactly for anyone watching.
  final DateTime releaseAt;
}

/// A delivered message whose sender asked to hear when it is read.
class ReceiptOwed {
  const ReceiptOwed({
    required this.messageId,
    required this.fromUid,
    required this.via,
  });

  final String messageId;
  final String fromUid;
  final String via;
}

/// Where the carrier state lives. The app keeps it in the encrypted
/// database; tests keep it in memory.
abstract class CarrierVault {
  Future<List<HeldBundle>> held();
  Future<void> hold(HeldBundle bundle);
  Future<void> dropHeld(String tagHex);

  Future<List<OutgoingCarry>> outgoing();
  Future<void> saveOutgoing(OutgoingCarry carry);
  Future<void> dropOutgoing(String messageId);

  Future<List<KnownBurn>> burns();
  Future<void> addBurn(KnownBurn burn);

  Future<void> oweReceipt(ReceiptOwed receipt);
  Future<ReceiptOwed?> takeReceipt(String messageId);

  /// Drops everything past its lifetime.
  Future<void> expire(DateTime now);

  /// Drops every carried bundle — not our own outgoing copies.
  Future<void> dropAllHeld();
}

/// What the owner has chosen.
class CarrierSettings {
  const CarrierSettings({
    required this.carryForOthers,
    required this.budgetBytes,
  });

  final bool carryForOthers;
  final int budgetBytes;
}

/// Store-and-forward through contacts' phones. See docs/carriers.md.
///
/// Everything here runs on links that already exist and after the owner's
/// own traffic: nothing in this class dials, wakes or schedules anything.
class CarrierNode {
  CarrierNode({
    required this.selfUid,
    required this.vault,
    required this.directionTo,
    required this.directionFrom,
    required this.contacts,
    required this.carries,
    required this.settings,
    required this.send,
    required this.deliver,
    required this.onDelivered,
    this.onHanded,
    DateTime Function()? now,
    Random? random,
  }) : _now = now ?? DateTime.now,
       _random = random ?? Random.secure();

  final String selfUid;
  final CarrierVault vault;

  /// The key for sealing to a contact, and for recognising their mail.
  /// Null when there is no pinned key for them.
  final Future<Uint8List?> Function(String uid) directionTo;
  final Future<Uint8List?> Function(String uid) directionFrom;

  /// Contacts with pinned keys: the only phones bundles are accepted from,
  /// and the people this phone's own mail could be from.
  final Future<List<String>> Function() contacts;

  /// Whether a contact has said they carry.
  final Future<bool> Function(String uid) carries;
  final Future<CarrierSettings> Function() settings;

  /// Sends an envelope over a link that is up now. False if none is.
  final Future<bool> Function(String peerUid, Map<String, dynamic> envelope)
  send;

  /// Hands an opened envelope to the app, as if it came from [fromUid].
  final Future<void> Function(
    String fromUid,
    Map<String, dynamic> envelope, {
    required String via,
  })
  deliver;

  /// One of our messages reached its recipient through a carrier.
  final Future<void> Function(String messageId) onDelivered;

  /// A carrier took a copy of one of our messages.
  final Future<void> Function(String messageId)? onHanded;

  final DateTime Function() _now;
  final Random _random;

  static const int copies = 6;
  static const Duration lifetime = Duration(hours: 72);
  static const int perDepositor = 50;
  static const int perLink = 64;
  static const int decoys = 2;
  static const int burnsPerLink = 256;
  static const Duration burnQuiet = Duration(minutes: 10);

  /// Tags asked for on each link, so only those answers are taken.
  final Map<String, Set<String>> _asked = {};

  // ---- sending ---------------------------------------------------------

  /// Seals [envelope] for [toUid] and keeps it ready for carriers. False if
  /// it cannot be carried: no key, or too large.
  Future<bool> queue({
    required String messageId,
    required String toUid,
    required Map<String, dynamic> envelope,
    Duration delay = Duration.zero,
    String? avoid,
  }) async {
    if ((await vault.outgoing()).any((c) => c.messageId == messageId)) {
      return true;
    }
    final direction = await directionTo(toUid);
    if (direction == null) return false;
    final plaintext = utf8.encode(jsonEncode(envelope));
    if (plaintext.length > CarrierCrypto.maxPlaintext) return false;
    final sealed = await CarrierCrypto.seal(
      direction: direction,
      plaintext: plaintext,
      random: _random,
    );
    final now = _now();
    await vault.saveOutgoing(
      OutgoingCarry(
        messageId: messageId,
        toUid: toUid,
        bundle: sealed.bundle,
        burn: sealed.burn,
        copiesLeft: copies,
        handedTo: {},
        expiresAt: now.add(lifetime),
        releaseAt: now.add(delay),
        avoid: avoid,
      ),
    );
    return true;
  }

  /// The message reached its recipient some other way. Its burn goes out so
  /// carriers holding copies drop them, rather than delivering it twice.
  Future<void> deliveredDirectly(String messageId) async {
    final carry = (await vault.outgoing())
        .where((c) => c.messageId == messageId)
        .firstOrNull;
    if (carry == null) return;
    await vault.dropOutgoing(messageId);
    if (carry.handedTo.isEmpty) return;
    final now = _now();
    await vault.addBurn(
      KnownBurn(
        burn: carry.burn,
        tag: carry.bundle.tag,
        expiresAt: carry.expiresAt,
        releaseAt: now,
      ),
    );
  }

  /// Whether we still have copies of our own to hand out.
  Future<bool> hasCopiesToHand() async {
    final now = _now();
    return (await vault.outgoing()).any(
      (c) => c.copiesLeft > 0 && !c.releaseAt.isAfter(now),
    );
  }

  // ---- a link ------------------------------------------------------------

  /// Runs once a link to [peerUid] is up and the owner's own traffic on it
  /// has gone: burns first, then what we carry, then copies to hand out.
  Future<void> linked(String peerUid) async {
    final now = _now();
    await vault.expire(now);
    final mine = await settings();

    final burns =
        (await vault.burns()).where((b) => !b.releaseAt.isAfter(now)).toList()
          ..sort((a, b) => b.expiresAt.compareTo(a.expiresAt));
    final offers = mine.carryForOthers
        ? (await vault.held())
              .where((h) => h.depositor != peerUid)
              .take(perLink)
              .toList()
        : const <HeldBundle>[];
    if (burns.isNotEmpty || offers.isNotEmpty) {
      await send(peerUid, {
        't': 'cinv',
        'burns': [
          for (final b in burns.take(burnsPerLink)) base64Encode(b.burn),
        ],
        'offers': [
          for (final h in offers)
            {
              'n': base64Encode(h.bundle.nonce),
              't': base64Encode(h.bundle.tag),
            },
        ],
      });
    }

    if (!await carries(peerUid)) return;
    var handed = 0;
    for (final carry in await vault.outgoing()) {
      if (handed >= perLink) break;
      if (carry.copiesLeft <= 0 || carry.releaseAt.isAfter(now)) continue;
      if (carry.toUid == peerUid || carry.avoid == peerUid) continue;
      if (carry.handedTo.contains(peerUid)) continue;
      if (await send(peerUid, {'t': 'cdep', 'b': carry.bundle.toWire()})) {
        handed++;
      }
    }
  }

  /// Handles a carrier envelope from [peerUid]. Anything malformed is
  /// dropped without answer: an answer is a signal.
  Future<void> handle(String peerUid, Map<String, dynamic> envelope) async {
    switch (envelope['t']) {
      case 'cinv':
        await _onInventory(peerUid, envelope);
      case 'cget':
        await _onRequest(peerUid, envelope);
      case 'cbun':
        await _onBundle(peerUid, envelope);
      case 'cdep':
        await _onDeposit(peerUid, envelope);
      case 'cdepok':
        await _onDepositTaken(peerUid, envelope);
    }
  }

  Future<void> _onInventory(String peerUid, Map<String, dynamic> e) async {
    final now = _now();
    final known = {for (final b in await vault.burns()) hex(b.tag)};

    final rawBurns = e['burns'];
    if (rawBurns is List) {
      final held = {for (final h in await vault.held()) h.bundle.tagHex: h};
      final ours = {for (final c in await vault.outgoing()) c.bundle.tagHex: c};
      for (final raw in rawBurns.take(burnsPerLink)) {
        final List<int> burn;
        try {
          burn = base64Decode(raw as String);
        } catch (_) {
          continue;
        }
        if (burn.length != CarrierCrypto.burnBytes) continue;
        final tag = await CarrierCrypto.tagOf(burn);
        final key = hex(tag);
        if (known.contains(key)) continue;
        final heldCopy = held[key];
        final ourCopy = ours[key];
        // Only burns for something here are kept and passed on. Keeping
        // every burn anyone offers would let a stranger fill this phone.
        if (heldCopy == null && ourCopy == null) continue;
        if (heldCopy != null) await vault.dropHeld(key);
        if (ourCopy != null) {
          await vault.dropOutgoing(ourCopy.messageId);
          await onDelivered(ourCopy.messageId);
        }
        await vault.addBurn(
          KnownBurn(
            burn: Uint8List.fromList(burn),
            tag: tag,
            expiresAt: heldCopy?.expiresAt ?? ourCopy!.expiresAt,
            releaseAt: now,
          ),
        );
        known.add(key);
      }
    }

    final rawOffers = e['offers'];
    if (rawOffers is! List || rawOffers.isEmpty) return;
    final offers = <({Uint8List nonce, Uint8List tag})>[];
    for (final raw in rawOffers.take(perLink)) {
      if (raw is! Map) continue;
      try {
        final nonce = base64Decode(raw['n'] as String);
        final tag = base64Decode(raw['t'] as String);
        if (nonce.length != CarrierCrypto.nonceBytes) continue;
        if (tag.length != CarrierCrypto.tagBytes) continue;
        if (known.contains(hex(tag))) continue;
        offers.add((nonce: nonce, tag: tag));
      } catch (_) {}
    }
    if (offers.isEmpty) return;

    final matched = <String>{};
    for (final uid in await contacts()) {
      if (uid == peerUid) continue;
      final direction = await directionFrom(uid);
      if (direction == null) continue;
      for (final offer in offers) {
        final probe = CarriedBundle(
          nonce: offer.nonce,
          tag: offer.tag,
          body: Uint8List(0),
        );
        if (await CarrierCrypto.isFor(direction, probe)) {
          matched.add(hex(offer.tag));
        }
      }
    }

    // Always ask for some that are not ours, even with nothing to collect.
    // A phone that asked only when there was mail for it would be telling
    // the carrier exactly when, and which.
    final others =
        offers
            .map((o) => hex(o.tag))
            .where((t) => !matched.contains(t))
            .toList()
          ..shuffle(_random);
    final wanted = {...matched, ...others.take(decoys)};
    if (wanted.isEmpty) return;
    _asked[peerUid] = wanted;
    await send(peerUid, {
      't': 'cget',
      'tags': [
        for (final t in wanted.toList()..shuffle(_random))
          base64Encode(_unhex(t)),
      ],
    });
  }

  Future<void> _onRequest(String peerUid, Map<String, dynamic> e) async {
    if (!(await settings()).carryForOthers) return;
    final raw = e['tags'];
    if (raw is! List) return;
    final held = {for (final h in await vault.held()) h.bundle.tagHex: h};
    var sent = 0;
    for (final t in raw.take(perLink)) {
      final String key;
      try {
        key = hex(base64Decode(t as String));
      } catch (_) {
        continue;
      }
      final h = held[key];
      if (h == null || h.depositor == peerUid) continue;
      if (await send(peerUid, {'t': 'cbun', 'b': h.bundle.toWire()})) sent++;
      if (sent >= perLink) break;
    }
  }

  Future<void> _onBundle(String peerUid, Map<String, dynamic> e) async {
    final bundle = CarriedBundle.fromWire(e['b']);
    if (bundle == null) return;
    // Only what was asked for, from whom it was asked.
    final asked = _asked[peerUid];
    if (asked == null || !asked.remove(bundle.tagHex)) return;

    for (final uid in await contacts()) {
      if (uid == peerUid) continue;
      final direction = await directionFrom(uid);
      if (direction == null || !await CarrierCrypto.isFor(direction, bundle)) {
        continue;
      }
      final plain = await CarrierCrypto.open(direction, bundle);
      if (plain == null) return;
      final Object? envelope;
      try {
        envelope = jsonDecode(utf8.decode(plain));
      } catch (_) {
        return;
      }
      if (envelope is! Map<String, dynamic>) return;
      await deliver(uid, envelope, via: peerUid);
      final now = _now();
      final burn = await CarrierCrypto.burnFor(direction, bundle.nonce);
      await vault.addBurn(
        KnownBurn(
          burn: burn,
          tag: bundle.tag,
          expiresAt: now.add(lifetime),
          releaseAt: now.add(
            Duration(seconds: _random.nextInt(burnQuiet.inSeconds)),
          ),
        ),
      );
      return;
    }
    // A decoy: dropped unopened, as if it had never arrived.
  }

  Future<void> _onDeposit(String peerUid, Map<String, dynamic> e) async {
    final mine = await settings();
    if (!mine.carryForOthers) return;
    if (!(await contacts()).contains(peerUid)) return;
    final bundle = CarriedBundle.fromWire(e['b']);
    if (bundle == null) return;
    final key = bundle.tagHex;
    if ((await vault.burns()).any((b) => hex(b.tag) == key)) return;

    final now = _now();
    await vault.expire(now);
    final held = await vault.held();
    if (held.any((h) => h.bundle.tagHex == key)) {
      await send(peerUid, {'t': 'cdepok', 'tag': base64Encode(bundle.tag)});
      return;
    }
    if (held.where((h) => h.depositor == peerUid).length >= perDepositor) {
      return;
    }

    // Room is made oldest first. Drop-oldest is what the buffer-management
    // literature finds best at the loads a phone will see.
    var used = held.fold<int>(0, (n, h) => n + h.bundle.body.length);
    final oldestFirst = [...held]
      ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    for (final h in oldestFirst) {
      if (used + bundle.body.length <= mine.budgetBytes) break;
      await vault.dropHeld(h.bundle.tagHex);
      used -= h.bundle.body.length;
    }
    if (used + bundle.body.length > mine.budgetBytes) return;

    await vault.hold(
      HeldBundle(
        bundle: bundle,
        depositor: peerUid,
        receivedAt: now,
        expiresAt: now.add(lifetime),
      ),
    );
    await send(peerUid, {'t': 'cdepok', 'tag': base64Encode(bundle.tag)});
  }

  Future<void> _onDepositTaken(String peerUid, Map<String, dynamic> e) async {
    final String key;
    try {
      key = hex(base64Decode(e['tag'] as String));
    } catch (_) {
      return;
    }
    for (final carry in await vault.outgoing()) {
      if (carry.bundle.tagHex != key) continue;
      if (carry.handedTo.add(peerUid)) {
        carry.copiesLeft = max(0, carry.copiesLeft - 1);
        await vault.saveOutgoing(carry);
        await onHanded?.call(carry.messageId);
      }
      return;
    }
  }

  static Uint8List _unhex(String s) => Uint8List.fromList([
    for (var i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16),
  ]);
}

/// The carrier state, in memory. For tests.
class MemoryCarrierVault implements CarrierVault {
  final Map<String, HeldBundle> heldBundles = {};
  final Map<String, OutgoingCarry> outgoingCarries = {};
  final Map<String, KnownBurn> knownBurns = {};
  final Map<String, ReceiptOwed> receipts = {};

  @override
  Future<List<HeldBundle>> held() async => [...heldBundles.values];
  @override
  Future<void> hold(HeldBundle bundle) async =>
      heldBundles[bundle.bundle.tagHex] = bundle;
  @override
  Future<void> dropHeld(String tagHex) async => heldBundles.remove(tagHex);
  @override
  Future<List<OutgoingCarry>> outgoing() async => [...outgoingCarries.values];
  @override
  Future<void> saveOutgoing(OutgoingCarry carry) async =>
      outgoingCarries[carry.messageId] = carry;
  @override
  Future<void> dropOutgoing(String messageId) async =>
      outgoingCarries.remove(messageId);
  @override
  Future<List<KnownBurn>> burns() async => [...knownBurns.values];
  @override
  Future<void> addBurn(KnownBurn burn) async =>
      knownBurns[hex(burn.tag)] = burn;
  @override
  Future<void> oweReceipt(ReceiptOwed receipt) async =>
      receipts[receipt.messageId] = receipt;
  @override
  Future<ReceiptOwed?> takeReceipt(String messageId) async =>
      receipts.remove(messageId);
  @override
  Future<void> expire(DateTime now) async {
    heldBundles.removeWhere((_, h) => !h.expiresAt.isAfter(now));
    outgoingCarries.removeWhere((_, c) => !c.expiresAt.isAfter(now));
    knownBurns.removeWhere((_, b) => !b.expiresAt.isAfter(now));
  }

  @override
  Future<void> dropAllHeld() async => heldBundles.clear();
}
