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
import 'dart:typed_data';

import 'package:bytechat/services/nearby/nearby_crypto.dart';
import 'package:bytechat/services/nearby/nearby_links.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

/// One phone: an identity, the links engine, and everything it observed.
class Phone {
  Phone._(this.name, this.identity, this.publicKey);

  static Future<Phone> make(String name) async {
    final identity = await X25519().newKeyPair();
    final pub = base64Encode((await identity.extractPublicKey()).bytes);
    return Phone._(name, identity, pub);
  }

  final String name;
  final SimpleKeyPair identity;
  final String publicKey;
  late NearbyLinks links;
  final List<String> linked = [];
  final List<String> unlinked = [];
  final List<String> strangers = [];
  final List<String> dropped = [];
  final List<({String peerUid, Map<String, dynamic> payload})> inbox = [];

  /// Every frame this phone put on the air, as an eavesdropper would see it.
  final List<Uint8List> sent = [];

  void wire(
    Future<bool> Function(String, Uint8List) out,
    Future<void> Function(String) drop, {
    Duration timeout = const Duration(seconds: 10),
  }) {
    links = NearbyLinks(
      crypto: NearbyCrypto(() async => identity),
      sendBytes: (endpoint, bytes) {
        sent.add(bytes);
        return out(endpoint, bytes);
      },
      drop: (endpoint) {
        dropped.add(endpoint);
        return drop(endpoint);
      },
      handshakeTimeout: timeout,
    );
    links.linked.listen(linked.add);
    links.unlinked.listen(unlinked.add);
    links.strangers.listen(strangers.add);
    links.inbound.listen(inbox.add);
  }
}

/// A Bluetooth connection between two phones. Each side names the other by
/// an endpoint id of its own, as Nearby does.
class Air {
  final Map<(Phone, String), (Phone, String)> _route = {};
  bool Function(Phone from, String endpoint, Uint8List bytes)? tap;

  void connect(Phone a, String aSeesB, Phone b, String bSeesA) {
    _route[(a, aSeesB)] = (b, bSeesA);
    _route[(b, bSeesA)] = (a, aSeesB);
  }

  Future<bool> send(Phone from, String endpoint, Uint8List bytes) async {
    final to = _route[(from, endpoint)];
    if (to == null) return false;
    if (tap != null && !tap!(from, endpoint, bytes)) return true;
    scheduleMicrotask(() => to.$1.links.received(to.$2, bytes));
    return true;
  }

  /// Delivers bytes as if [from] sent them, past the tap.
  void deliver(Phone from, String endpoint, Uint8List bytes) {
    final to = _route[(from, endpoint)];
    if (to == null) return;
    scheduleMicrotask(() => to.$1.links.received(to.$2, bytes));
  }

  /// How long a hang-up takes to reach the other phone.
  Duration hangUpDelay = Duration.zero;

  Future<void> drop(Phone from, String endpoint) async {
    final to = _route.remove((from, endpoint));
    if (to == null) return;
    _route.remove(to);
    from.links.closed(endpoint);
    if (hangUpDelay == Duration.zero) {
      to.$1.links.closed(to.$2);
    } else {
      Future<void>.delayed(hangUpDelay, () => to.$1.links.closed(to.$2));
    }
  }

  void attach(Phone phone, {Duration? timeout}) => phone.wire(
    (e, b) => send(phone, e, b),
    (e) => drop(phone, e),
    timeout: timeout ?? const Duration(seconds: 10),
  );

  Future<void> open(Phone a, String aSeesB, Phone b, String bSeesA) async {
    connect(a, aSeesB, b, bSeesA);
    await Future.wait([a.links.opened(aSeesB), b.links.opened(bSeesA)]);
  }
}

Future<void> until(
  bool Function() done, {
  String? what,
  Duration within = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(within);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${what ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> quiet() => Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  late Phone alice, bob, carol;
  late Air air;

  setUp(() async {
    alice = await Phone.make('alice');
    bob = await Phone.make('bob');
    carol = await Phone.make('carol');
    air = Air()
      ..attach(alice)
      ..attach(bob)
      ..attach(carol);
  });

  void befriend(Phone a, Phone b) {
    a.links.setPeerKeys({...a.links.peerKeysForTest, b.name: b.publicKey});
  }

  test('two contacts recognise each other and talk both ways', () async {
    befriend(alice, bob);
    befriend(bob, alice);
    await air.open(alice, 'e-bob', bob, 'e-alice');
    await until(() => alice.linked.isNotEmpty && bob.linked.isNotEmpty);
    expect(alice.linked, ['bob']);
    expect(bob.linked, ['alice']);

    expect(
      await alice.links.send('bob', {'t': 'msg', 'body': 'hi bob'}),
      isTrue,
    );
    expect(
      await bob.links.send('alice', {'t': 'msg', 'body': 'hi alice'}),
      isTrue,
    );
    await until(() => alice.inbox.isNotEmpty && bob.inbox.isNotEmpty);
    expect(bob.inbox.single.peerUid, 'alice');
    expect(bob.inbox.single.payload['body'], 'hi bob');
    expect(alice.inbox.single.peerUid, 'bob');
    expect(alice.inbox.single.payload['body'], 'hi alice');
  });

  test('strangers are dropped and learn nothing', () async {
    befriend(alice, bob);
    befriend(bob, alice);
    await air.open(alice, 'e-carol', carol, 'e-alice');
    // At once, not when the handshake timer runs out.
    await until(
      () => alice.strangers.isNotEmpty && carol.strangers.isNotEmpty,
      within: const Duration(seconds: 2),
    );
    expect([...alice.dropped, ...carol.dropped], isNotEmpty);
    expect(alice.linked, isEmpty);
    expect(carol.linked, isEmpty);
    expect(alice.links.linkedUids, isEmpty);
    expect(await carol.links.send('alice', {'t': 'msg'}), isFalse);

    // Nothing alice sent carries her uid or her public key.
    for (final frame in alice.sent) {
      final text = latin1.decode(frame);
      expect(text, isNot(contains('alice')));
      expect(text, isNot(contains(alice.publicKey)));
    }
  });

  test('a contact only one side has added is not recognised', () async {
    befriend(alice, bob); // bob has not added alice
    await air.open(alice, 'e-bob', bob, 'e-alice');
    await until(() => alice.strangers.isNotEmpty && bob.strangers.isNotEmpty);
    expect(alice.linked, isEmpty);
    expect(bob.linked, isEmpty);
  });

  test('knowing a public key is not enough to pass as its owner', () async {
    // Carol has bob's public key, as anyone can, and is alice's... nothing.
    // She lists alice and bob as contacts and connects to alice.
    befriend(alice, bob);
    befriend(bob, alice);
    befriend(carol, alice);
    befriend(carol, bob);
    await air.open(alice, 'e-x', carol, 'e-alice');
    await until(() => alice.strangers.isNotEmpty);
    expect(alice.linked, isEmpty);
  });

  test(
    'a relay in the middle can pass proofs on but not read or forge',
    () async {
      befriend(alice, bob);
      befriend(bob, alice);
      // Mallory sits between them: each believes the other is her endpoint.
      air.connect(alice, 'e-mallory', bob, 'e-mallory2');
      final seen = <Uint8List>[];
      air.tap = (from, endpoint, bytes) {
        seen.add(bytes);
        return true;
      };
      await Future.wait([
        alice.links.opened('e-mallory'),
        bob.links.opened('e-mallory2'),
      ]);
      await until(() => alice.linked.isNotEmpty && bob.linked.isNotEmpty);

      await alice.links.send('bob', {'t': 'msg', 'body': 'the secret word'});
      await until(() => bob.inbox.isNotEmpty);
      for (final frame in seen) {
        expect(latin1.decode(frame), isNot(contains('secret word')));
      }

      // Mallory forges a frame into alice's link, claiming to be bob.
      final forged = Uint8List.fromList([
        0x4D,
        ...(ByteData(8)..setUint64(0, 99)).buffer.asUint8List(),
        ...List.filled(40, 7),
      ]);
      await alice.links.received('e-mallory', forged);
      await quiet();
      expect(alice.inbox, isEmpty);
    },
  );

  test('a relay that swaps in its own keys is not recognised', () async {
    befriend(alice, bob);
    befriend(bob, alice);
    final mallory = await X25519().newKeyPair();
    final fake = base64Encode((await mallory.extractPublicKey()).bytes);
    air.connect(alice, 'e-m', bob, 'e-m2');
    air.tap = (from, endpoint, bytes) {
      if (bytes[0] != 0x48) return true;
      final hello = jsonDecode(utf8.decode(bytes.sublist(1))) as Map;
      hello['e'] = fake;
      air.deliver(
        from,
        endpoint,
        Uint8List.fromList([0x48, ...utf8.encode(jsonEncode(hello))]),
      );
      return false;
    };
    await Future.wait([alice.links.opened('e-m'), bob.links.opened('e-m2')]);
    await until(() => alice.strangers.isNotEmpty || bob.strangers.isNotEmpty);
    await quiet();
    expect(alice.linked, isEmpty);
    expect(bob.linked, isEmpty);
  });

  test('a replayed message is not delivered twice', () async {
    befriend(alice, bob);
    befriend(bob, alice);
    Uint8List? captured;
    air.tap = (from, endpoint, bytes) {
      if (from == alice && bytes[0] == 0x4D) captured = bytes;
      return true;
    };
    await air.open(alice, 'e-bob', bob, 'e-alice');
    await until(() => bob.linked.isNotEmpty);
    await alice.links.send('bob', {'t': 'msg', 'body': 'once'});
    await until(() => bob.inbox.length == 1);
    await bob.links.received('e-alice', captured!);
    await quiet();
    expect(bob.inbox, hasLength(1));
  });

  test('proof lists are padded and never repeat between connections', () async {
    final crypto = NearbyCrypto(() async => alice.identity);
    final keys = [
      bob.publicKey,
      carol.publicKey,
      (await Phone.make('d')).publicKey,
    ];
    Future<List<Uint8List>> round() async => crypto.proofsFor(
      keys,
      myNonce: NearbyCrypto.randomBytes(16),
      theirNonce: NearbyCrypto.randomBytes(16),
      myEphemeral: NearbyCrypto.randomBytes(32),
      theirEphemeral: NearbyCrypto.randomBytes(32),
    );
    final first = await round();
    final second = await round();
    expect(first, hasLength(NearbyCrypto.proofBucket));
    final a = first.map(base64Encode).toSet();
    final b = second.map(base64Encode).toSet();
    expect(a.intersection(b), isEmpty);

    final many = [
      for (var i = 0; i < 17; i++) (await Phone.make('$i')).publicKey,
    ];
    final padded = await crypto.proofsFor(
      many,
      myNonce: NearbyCrypto.randomBytes(16),
      theirNonce: NearbyCrypto.randomBytes(16),
      myEphemeral: NearbyCrypto.randomBytes(32),
      theirEphemeral: NearbyCrypto.randomBytes(32),
    );
    expect(padded, hasLength(32));
  });

  test(
    'a proof is bound to who sent it, so reflecting one back fails',
    () async {
      final pair = await NearbyCrypto(
        () async => alice.identity,
      ).pairKey(bob.publicKey);
      final n1 = NearbyCrypto.randomBytes(16),
          n2 = NearbyCrypto.randomBytes(16);
      final e1 = NearbyCrypto.randomBytes(32),
          e2 = NearbyCrypto.randomBytes(32);
      final forward = await NearbyCrypto.proof(
        pair,
        senderNonce: n1,
        receiverNonce: n2,
        senderEphemeral: e1,
        receiverEphemeral: e2,
      );
      final back = await NearbyCrypto.proof(
        pair,
        senderNonce: n2,
        receiverNonce: n1,
        senderEphemeral: e2,
        receiverEphemeral: e1,
      );
      expect(forward, isNot(back));
    },
  );

  test(
    'both phones dialling at once leaves one link, the same on both',
    () async {
      befriend(alice, bob);
      befriend(bob, alice);
      air.connect(alice, 'a1', bob, 'b1');
      air.connect(alice, 'a2', bob, 'b2');
      // The two phones finish the two links in opposite orders, and a
      // hang-up takes a while to arrive, so a rule like "keep the newest"
      // would leave each phone dropping the link the other kept.
      air.hangUpDelay = const Duration(milliseconds: 200);
      air.tap = (from, endpoint, bytes) {
        final slow =
            (from == bob && endpoint == 'b2') ||
            (from == alice && endpoint == 'a1');
        if (!slow) return true;
        Future<void>.delayed(
          const Duration(milliseconds: 120),
          () => air.deliver(from, endpoint, bytes),
        );
        return false;
      };
      await Future.wait([
        alice.links.opened('a1'),
        bob.links.opened('b1'),
        alice.links.opened('a2'),
        bob.links.opened('b2'),
      ]);
      await until(
        () => alice.dropped.isNotEmpty || bob.dropped.isNotEmpty,
        what: 'a duplicate to be dropped',
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(alice.links.linkedUids, {'bob'});
      expect(bob.links.linkedUids, {'alice'});
      expect(alice.unlinked, isEmpty);
      expect(bob.unlinked, isEmpty);

      // Whichever link survived, it still works both ways.
      expect(await alice.links.send('bob', {'body': 'still here'}), isTrue);
      expect(await bob.links.send('alice', {'body': 'me too'}), isTrue);
      await until(() => alice.inbox.isNotEmpty && bob.inbox.isNotEmpty);
    },
  );

  test('a connection that never finishes the handshake is dropped', () async {
    final slow = await Phone.make('slow');
    air.attach(alice, timeout: const Duration(milliseconds: 100));
    befriend(alice, bob);
    // slow connects but never says anything.
    slow.wire((e, b) async => true, (e) async {});
    air.connect(alice, 'e-slow', slow, 'e-alice');
    await alice.links.opened('e-slow');
    await until(() => alice.strangers.contains('e-slow'));
    expect(alice.dropped, contains('e-slow'));
  });

  test('removing a contact closes their link', () async {
    befriend(alice, bob);
    befriend(bob, alice);
    await air.open(alice, 'e-bob', bob, 'e-alice');
    await until(() => alice.linked.isNotEmpty);
    alice.links.setPeerKeys({});
    await until(() => alice.unlinked.contains('bob'));
    expect(alice.links.isLinked('bob'), isFalse);
    await until(() => bob.unlinked.contains('alice'));
  });
}
