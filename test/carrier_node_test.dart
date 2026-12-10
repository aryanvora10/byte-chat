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

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bytechat/services/carrier/carrier_crypto.dart';
import 'package:bytechat/services/carrier/carrier_node.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phones meeting each other on a fake clock, exercising docs/carriers.md
/// end to end: hand-off, delivery, decoys, burns, limits and refusals.
void main() {
  late _World world;
  setUp(() => world = _World());

  test('a message reaches its recipient through a carrier', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    world.befriend(carol, bob);

    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'see you at eight'},
    );
    await world.meet(alice, carol);
    expect(carol.vault.heldBundles, hasLength(1));

    await world.meet(carol, bob);
    expect(bob.inbox.single.envelope['body'], 'see you at eight');
    expect(bob.inbox.single.from, alice.uid);
    expect(bob.inbox.single.via, carol.uid);
  });

  test('what the carrier holds says nothing of who or what', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    world.befriend(carol, bob);

    const text = 'the plan is at eight';
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': text},
    );
    await world.meet(alice, carol);
    final held = carol.vault.heldBundles.values.single.bundle;
    final stored = utf8.decode([
      ...held.nonce,
      ...held.tag,
      ...held.body,
    ], allowMalformed: true);
    for (final secret in [text, bob.uid, alice.uid, 'm1']) {
      expect(stored, isNot(contains(secret)));
    }
    // And the carrier's own app never received it as mail.
    expect(carol.inbox, isEmpty);
  });

  test(
    'once delivered, every copy is deleted as carriers meet anyone',
    () async {
      final alice = await world.person('alice');
      final bob = await world.person('bob');
      final carol = await world.person('carol', carries: true);
      final dave = await world.person('dave', carries: true);
      world.befriend(alice, bob);
      for (final c in [carol, dave]) {
        world.befriend(alice, c);
        world.befriend(c, bob);
      }
      world.befriend(carol, dave);

      await alice.node.queue(
        messageId: 'm1',
        toUid: bob.uid,
        envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
      );
      await world.meet(alice, carol);
      await world.meet(alice, dave);
      expect(
        alice.vault.outgoingCarries['m1']!.copiesLeft,
        CarrierNode.copies - 2,
      );

      await world.meet(carol, bob);
      expect(bob.inbox, hasLength(1));
      // The burn waits before it goes out, so delivery is not timed exactly.
      await world.meet(carol, bob);
      expect(carol.vault.heldBundles, hasLength(1));

      world.advance(CarrierNode.burnQuiet);
      await world.meet(carol, bob);
      expect(carol.vault.heldBundles, isEmpty);

      // Dave never met Bob; he hears it from Carol, and deletes too.
      await world.meet(carol, dave);
      expect(dave.vault.heldBundles, isEmpty);

      // And the sender learns it was delivered, from the same burn.
      await world.meet(dave, alice);
      expect(alice.delivered, ['m1']);
      expect(alice.vault.outgoingCarries, isEmpty);
    },
  );

  test('a second copy is not delivered twice', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    final dave = await world.person('dave', carries: true);
    world.befriend(alice, bob);
    for (final c in [carol, dave]) {
      world.befriend(alice, c);
      world.befriend(c, bob);
    }
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    await world.meet(alice, carol);
    await world.meet(alice, dave);
    await world.meet(carol, bob);
    await world.meet(dave, bob);
    expect(bob.inbox, hasLength(1));
  });

  test(
    'the recipient always asks for decoys, so its real mail is hidden',
    () async {
      final alice = await world.person('alice');
      final bob = await world.person('bob');
      final eve = await world.person('eve');
      final carol = await world.person('carol', carries: true);
      world.befriend(alice, bob);
      world.befriend(alice, carol);
      world.befriend(eve, carol);
      world.befriend(carol, bob);
      world.befriend(alice, eve);

      // Carol carries one bundle for Bob and several for Eve.
      await alice.node.queue(
        messageId: 'forBob',
        toUid: bob.uid,
        envelope: {'t': 'msg', 'id': 'forBob', 'body': 'b'},
      );
      for (var i = 0; i < 4; i++) {
        await alice.node.queue(
          messageId: 'forEve$i',
          toUid: eve.uid,
          envelope: {'t': 'msg', 'id': 'forEve$i', 'body': 'e'},
        );
      }
      await world.meet(alice, carol);
      expect(carol.vault.heldBundles, hasLength(5));

      world.wire.clear();
      await world.meet(carol, bob);
      final asked = world.wire.where(
        (m) => m.to == carol.uid && m.envelope['t'] == 'cget',
      );
      final requested = (asked.single.envelope['tags'] as List).length;
      expect(requested, 1 + CarrierNode.decoys);
      expect(bob.inbox.map((m) => m.envelope['id']), ['forBob']);

      // With nothing for it at all, a phone still asks — or asking would
      // itself say "something here is mine".
      final frank = await world.person('frank');
      world.befriend(carol, frank);
      world.wire.clear();
      await world.meet(carol, frank);
      expect(
        world.wire.where((m) => m.to == carol.uid && m.envelope['t'] == 'cget'),
        hasLength(1),
      );
      expect(frank.inbox, isEmpty);
    },
  );

  test('a forged burn deletes nothing', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    final mallory = await world.person('mallory');
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    world.befriend(carol, mallory);

    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    await world.meet(alice, carol);
    final random = Random(3);
    await carol.node.handle(mallory.uid, {
      't': 'cinv',
      'burns': [
        for (var i = 0; i < 50; i++)
          base64Encode(List.generate(32, (_) => random.nextInt(256))),
      ],
    });
    expect(carol.vault.heldBundles, hasLength(1));
    // Nor were the junk burns kept to fill the phone.
    expect(carol.vault.knownBurns, isEmpty);
  });

  test('nothing is carried by someone who has not opted in', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: false);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    await world.meet(alice, carol);
    expect(carol.vault.heldBundles, isEmpty);
    expect(alice.vault.outgoingCarries['m1']!.copiesLeft, CarrierNode.copies);
  });

  test('a carrier refuses deposits from people it does not know', () async {
    final alice = await world.person('alice');
    final carol = await world.person('carol', carries: true);
    final sealed = await CarrierCrypto.seal(
      direction: Uint8List(32),
      plaintext: [1, 2, 3],
    );
    await carol.node.handle(alice.uid, {
      't': 'cdep',
      'b': sealed.bundle.toWire(),
    });
    expect(carol.vault.heldBundles, isEmpty);
  });

  test('copies are capped, so a message cannot spread without bound', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    world.befriend(alice, bob);
    final carriers = [
      for (var i = 0; i < 9; i++) await world.person('c$i', carries: true),
    ];
    for (final c in carriers) {
      world.befriend(alice, c);
    }
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    for (final c in carriers) {
      await world.meet(alice, c);
    }
    final holding = carriers.where((c) => c.vault.heldBundles.isNotEmpty);
    expect(holding, hasLength(CarrierNode.copies));
  });

  test('the recipient is never handed a copy as a carrier', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob', carries: true);
    world.befriend(alice, bob);
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    await world.meet(alice, bob);
    expect(bob.vault.heldBundles, isEmpty);
  });

  test('one contact cannot fill a carrier', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    for (var i = 0; i < CarrierNode.perDepositor + 10; i++) {
      await alice.node.queue(
        messageId: 'm$i',
        toUid: bob.uid,
        envelope: {'t': 'msg', 'id': 'm$i', 'body': 'x'},
      );
    }
    // Two meetings: one link moves at most perLink copies.
    await world.meet(alice, carol);
    await world.meet(alice, carol);
    expect(carol.vault.heldBundles, hasLength(CarrierNode.perDepositor));
  });

  test('a full carrier makes room by dropping the oldest', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true, budget: 3 * 1024);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    for (var i = 0; i < 5; i++) {
      await alice.node.queue(
        messageId: 'm$i',
        toUid: bob.uid,
        envelope: {'t': 'msg', 'id': 'm$i', 'body': 'x'},
      );
      await world.meet(alice, carol);
      world.advance(const Duration(minutes: 1));
    }
    expect(carol.vault.heldBundles, hasLength(3));
    final kept =
        carol.vault.heldBundles.values.map((h) => h.receivedAt).toList()
          ..sort();
    expect(kept.first, world.start.add(const Duration(minutes: 2)));
  });

  test('copies expire after their lifetime, delivered or not', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final carol = await world.person('carol', carries: true);
    world.befriend(alice, bob);
    world.befriend(alice, carol);
    await alice.node.queue(
      messageId: 'm1',
      toUid: bob.uid,
      envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
    );
    await world.meet(alice, carol);
    world.advance(CarrierNode.lifetime);
    await world.meet(carol, alice);
    expect(carol.vault.heldBundles, isEmpty);
    expect(alice.vault.outgoingCarries, isEmpty);
  });

  test(
    'delivered some other way, the carried copies are called back',
    () async {
      final alice = await world.person('alice');
      final bob = await world.person('bob');
      final carol = await world.person('carol', carries: true);
      world.befriend(alice, bob);
      world.befriend(alice, carol);
      await alice.node.queue(
        messageId: 'm1',
        toUid: bob.uid,
        envelope: {'t': 'msg', 'id': 'm1', 'body': 'hi'},
      );
      await world.meet(alice, carol);
      await alice.node.deliveredDirectly('m1');
      await world.meet(alice, carol);
      expect(carol.vault.heldBundles, isEmpty);
    },
  );

  test('a bundle nobody asked for is ignored', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final mallory = await world.person('mallory');
    world.befriend(alice, bob);
    world.befriend(mallory, bob);
    // Mallory somehow holds a genuine bundle for Bob and pushes it unasked.
    final sealed = await CarrierCrypto.seal(
      direction: await alice.directionTo(bob),
      plaintext: utf8.encode(jsonEncode({'t': 'msg', 'id': 'x', 'body': 'x'})),
    );
    await bob.node.handle(mallory.uid, {
      't': 'cbun',
      'b': sealed.bundle.toWire(),
    });
    expect(bob.inbox, isEmpty);
  });

  test(
    'a read receipt avoids the carrier that delivered the message',
    () async {
      final alice = await world.person('alice');
      final bob = await world.person('bob');
      final carol = await world.person('carol', carries: true);
      final dave = await world.person('dave', carries: true);
      world.befriend(alice, bob);
      for (final c in [carol, dave]) {
        world.befriend(bob, c);
      }
      await bob.node.queue(
        messageId: 'r1',
        toUid: alice.uid,
        envelope: {
          't': 'read',
          'ids': ['m1'],
        },
        avoid: carol.uid,
      );
      await world.meet(bob, carol);
      await world.meet(bob, dave);
      expect(carol.vault.heldBundles, isEmpty);
      expect(dave.vault.heldBundles, hasLength(1));
    },
  );

  test('a delayed receipt is not handed out before its time', () async {
    final alice = await world.person('alice');
    final bob = await world.person('bob');
    final dave = await world.person('dave', carries: true);
    world.befriend(alice, bob);
    world.befriend(bob, dave);
    await bob.node.queue(
      messageId: 'r1',
      toUid: alice.uid,
      envelope: {
        't': 'read',
        'ids': ['m1'],
      },
      delay: const Duration(minutes: 5),
    );
    await world.meet(bob, dave);
    expect(dave.vault.heldBundles, isEmpty);
    world.advance(const Duration(minutes: 5));
    await world.meet(bob, dave);
    expect(dave.vault.heldBundles, hasLength(1));
  });
}

// ---- the world -----------------------------------------------------------

class _Sent {
  _Sent(this.from, this.to, this.envelope);
  final String from;
  final String to;
  final Map<String, dynamic> envelope;
}

class _Mail {
  _Mail(this.from, this.envelope, this.via);
  final String from;
  final Map<String, dynamic> envelope;
  final String via;
}

class _World {
  final DateTime start = DateTime.utc(2026, 1, 1);
  Duration elapsed = Duration.zero;
  DateTime now() => start.add(elapsed);
  void advance(Duration d) => elapsed += d;

  final Map<String, _Person> people = {};
  final List<_Sent> wire = [];
  final Set<String> _links = {};

  String _link(String a, String b) => ([a, b]..sort()).join('|');

  Future<_Person> person(
    String name, {
    bool carries = false,
    int budget = 20 * 1024 * 1024,
  }) async {
    final keys = await X25519().newKeyPair();
    final pub = base64Encode((await keys.extractPublicKey()).bytes);
    final p = _Person(this, name, keys, pub, carries, budget);
    people[p.uid] = p;
    return p;
  }

  void befriend(_Person a, _Person b) {
    a.contacts[b.uid] = b;
    b.contacts[a.uid] = a;
  }

  Future<bool> send(
    String from,
    String to,
    Map<String, dynamic> envelope,
  ) async {
    if (!_links.contains(_link(from, to))) return false;
    // Round-trip through JSON, as the real links do.
    final copy = jsonDecode(jsonEncode(envelope)) as Map<String, dynamic>;
    wire.add(_Sent(from, to, copy));
    await people[to]!.node.handle(from, copy);
    return true;
  }

  /// Two phones link, each runs its carrier step, and the link drops.
  Future<void> meet(_Person a, _Person b) async {
    _links.add(_link(a.uid, b.uid));
    await a.node.linked(b.uid);
    await b.node.linked(a.uid);
    _links.remove(_link(a.uid, b.uid));
  }
}

class _Person {
  _Person(
    this.world,
    this.uid,
    this.keys,
    this.pub,
    this.carriesFlag,
    this.budget,
  ) {
    node = CarrierNode(
      selfUid: uid,
      vault: vault,
      directionTo: (u) async {
        final them = contacts[u];
        return them == null ? null : directionTo(them);
      },
      directionFrom: (u) async {
        final them = contacts[u];
        return them == null ? null : directionFrom(them);
      },
      contacts: () async => contacts.keys.toList(),
      carries: (u) async => contacts[u]?.carriesFlag ?? false,
      settings: () async =>
          CarrierSettings(carryForOthers: carriesFlag, budgetBytes: budget),
      send: (to, envelope) => world.send(uid, to, envelope),
      deliver: (from, envelope, {required via}) async =>
          inbox.add(_Mail(from, envelope, via)),
      onDelivered: (id) async => delivered.add(id),
      now: world.now,
      random: Random(uid.hashCode),
    );
  }

  final _World world;
  final String uid;
  final SimpleKeyPair keys;
  final String pub;
  final bool carriesFlag;
  final int budget;
  final Map<String, _Person> contacts = {};
  final MemoryCarrierVault vault = MemoryCarrierVault();
  final List<_Mail> inbox = [];
  final List<String> delivered = [];
  late final CarrierNode node;

  Future<Uint8List> _pair(_Person them) =>
      CarrierCrypto.pairKey(me: keys, myPublic: pub, theirPublic: them.pub);

  Future<Uint8List> directionTo(_Person them) async =>
      CarrierCrypto.directionKey(
        await _pair(them),
        fromPublic: pub,
        toPublic: them.pub,
      );

  Future<Uint8List> directionFrom(_Person them) async =>
      CarrierCrypto.directionKey(
        await _pair(them),
        fromPublic: them.pub,
        toPublic: pub,
      );
}
