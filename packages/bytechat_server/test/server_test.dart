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
import 'dart:io';

import 'package:bytechat_server/bytechat_server.dart';
import 'package:cryptography/cryptography.dart';
import 'package:test/test.dart';

/// A phone: its identity and its connection to the server.
class Phone {
  Phone._(this.identity, this.publicKey, this.uid);

  static Future<Phone> make() async {
    final identity = await Bsp.newKeyPair();
    final pub = base64Encode(await Bsp.publicOf(identity));
    return Phone._(identity, pub, SelfUid.of(pub));
  }

  final SimpleKeyPair identity;
  final String publicKey;
  final String uid;
  late ServerClient client;
  final List<Map<String, dynamic>> events = [];
  final List<List<String>> addressUpdates = [];

  Future<void> connect(ByteServer server, {List<String>? addresses}) async {
    client = ServerClient(
      identity: identity,
      serverKey: server.publicKey,
      addresses: addresses ?? ['127.0.0.1:${server.port}'],
      discover: false,
      onAddresses: addressUpdates.add,
    );
    client.events.listen(events.add);
    await client.start();
    await until(() => client.online, what: 'phone online');
    await client.call('hello');
  }

  Future<void> join(String username, {String? invite}) async {
    final r = await client.call('join', {
      'username': username,
      'displayName': username.toUpperCase(),
      'invite': ?invite,
    });
    expect(r['member'], isNotNull);
  }

  Future<void> disconnect() => client.stop();
}

Future<void> until(
  bool Function() done, {
  String what = 'condition',
  Duration within = const Duration(seconds: 10),
}) async {
  final end = DateTime.now().add(within);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Matcher fails(String code) =>
    throwsA(isA<ServerError>().having((e) => e.code, 'code', code));

void main() {
  late ByteServer server;
  late Phone alice, bob;

  setUp(() async {
    final store = ServerStore.memory();
    await store.ensureLoaded();
    store.config
      ..discovery = false
      ..policy = JoinPolicy.open;
    server = ByteServer(store);
    await server.start(port: 0);
    alice = await Phone.make();
    bob = await Phone.make();
  });

  tearDown(() async {
    for (final p in [alice, bob]) {
      try {
        await p.client.dispose();
      } catch (_) {}
    }
    await server.dispose();
  });

  test('joining, and finding each other by handle and PIN', () async {
    await alice.connect(server);
    await bob.connect(server);
    await alice.join('alice');
    await bob.join('bob');

    final me = (await bob.client.call('me'))['me'] as Map;
    final pin = me['pin'] as String;
    expect(pin, matches(RegExp(r'^\d{6}$')));

    final found =
        (await alice.client.call('lookup', {
              'username': '@Bob',
              'pin': pin,
            }))['profile']
            as Map;
    expect(found['uid'], bob.uid);
    expect(found['publicKey'], bob.publicKey);
    // The server cannot pair a uid with someone else's key unnoticed.
    expect(
      SelfUid.matches(found['uid'] as String, found['publicKey'] as String),
      isTrue,
    );

    final wrong = await alice.client.call('lookup', {
      'username': 'bob',
      'pin': '000000',
    });
    expect(wrong['profile'], isNull);
    final nobody = await alice.client.call('lookup', {
      'username': 'zed',
      'pin': pin,
    });
    expect(nobody['profile'], isNull);
  });

  test('a handle can be held by one member only', () async {
    await alice.connect(server);
    await bob.connect(server);
    await alice.join('same');
    await expectLater(
      bob.client.call('join', {'username': 'same'}),
      fails('taken'),
    );
    await expectLater(
      bob.client.call('join', {'username': 'x'}),
      fails('bad-username'),
    );
  });

  test(
    'invite-only: no invite, no entry; an invite works its number of times',
    () async {
      server.updateConfig((c) => c.policy = JoinPolicy.invite);
      final invite = server.createInvite(maxUses: 1);
      await alice.connect(server);
      await bob.connect(server);
      await expectLater(
        alice.client.call('join', {'username': 'alice'}),
        fails('invite-required'),
      );
      await alice.join('alice', invite: invite.code.toLowerCase());
      await expectLater(
        bob.client.call('join', {'username': 'bob', 'invite': invite.code}),
        fails('bad-invite'),
      );
    },
  );

  test('approval: a pending member can do nothing until approved', () async {
    server.updateConfig((c) => c.policy = JoinPolicy.approval);
    await alice.connect(server);
    final r = await alice.client.call('join', {'username': 'alice'});
    expect(r['member'], 'pending');
    await expectLater(alice.client.call('me'), fails('pending'));
    server.approve(alice.uid);
    await until(() => alice.events.any((e) => e['ev'] == 'status'));
    expect((await alice.client.call('me'))['me']['status'], 'active');
  });

  test('strangers who never joined get nothing', () async {
    await alice.connect(server);
    await expectLater(
      alice.client.call('lookup', {'username': 'x', 'pin': '123456'}),
      fails('not-member'),
    );
    await expectLater(
      alice.client.call('mail', {'to': 'k', 'id': '1', 'body': 'x'}),
      fails('not-member'),
    );
  });

  test(
    'mail waits for an offline member, and goes once acknowledged',
    () async {
      await alice.connect(server);
      await bob.connect(server);
      await alice.join('alice');
      await bob.join('bob');
      await bob.disconnect();

      final r = await alice.client.call('mail', {
        'to': bob.uid,
        'id': 'm1',
        'body': 'sealed-1',
      });
      expect(r['stored'], isTrue);
      expect(server.queuedFor(bob.uid), 1);

      bob.events.clear();
      await bob.connect(server);
      await until(() => bob.events.any((e) => e['ev'] == 'mail'));
      final mail = bob.events.firstWhere((e) => e['ev'] == 'mail');
      expect(mail['from'], alice.uid);
      expect(mail['body'], 'sealed-1');

      // Not acknowledged: offered again on the next connection.
      await bob.disconnect();
      bob.events.clear();
      await bob.connect(server);
      await until(() => bob.events.any((e) => e['ev'] == 'mail'));

      await bob.client.call('ack', {
        'ids': ['m1'],
      });
      expect(server.queuedFor(bob.uid), 0);
      await bob.disconnect();
      bob.events.clear();
      await bob.connect(server);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(bob.events.where((e) => e['ev'] == 'mail'), isEmpty);
    },
  );

  test(
    'a member online gets mail at once; live-only mail is not kept',
    () async {
      await alice.connect(server);
      await bob.connect(server);
      await alice.join('alice');
      await bob.join('bob');
      await alice.client.call('mail', {
        'to': bob.uid,
        'id': 'p1',
        'body': 'chunk',
        'store': false,
      });
      await until(() => bob.events.any((e) => e['id'] == 'p1'));
      expect(server.queuedFor(bob.uid), 0);

      await bob.disconnect();
      await until(() => !server.onlineUids.contains(bob.uid));
      await expectLater(
        alice.client.call('mail', {
          'to': bob.uid,
          'id': 'p2',
          'body': 'chunk',
          'store': false,
        }),
        fails('offline'),
      );
    },
  );

  test('a full mailbox refuses more', () async {
    server.updateConfig((c) => c.quotaMb = 1);
    await alice.connect(server);
    await bob.connect(server);
    await alice.join('alice');
    await bob.join('bob');
    await bob.disconnect();
    final body = 'x' * (150 * 1024);
    for (var i = 0; i < 6; i++) {
      await alice.client.call('mail', {
        'to': bob.uid,
        'id': 'b$i',
        'body': body,
      });
    }
    await expectLater(
      alice.client.call('mail', {'to': bob.uid, 'id': 'b9', 'body': body}),
      fails('full'),
    );
    await expectLater(
      alice.client.call('mail', {
        'to': bob.uid,
        'id': 'big',
        'body': 'x' * (300 * 1024),
      }),
      fails('too-large'),
    );
  });

  test('presence: watchers hear who comes and goes', () async {
    await alice.connect(server);
    await bob.connect(server);
    await alice.join('alice');
    await bob.join('bob');
    final r = await alice.client.call('watch', {
      'uids': [bob.uid],
    });
    expect((r['presence'] as List).single['online'], isTrue);

    await bob.disconnect();
    await until(
      () => alice.events.any(
        (e) => e['ev'] == 'presence' && e['online'] == false,
      ),
    );
    await bob.connect(server);
    await until(
      () =>
          alice.events.any((e) => e['ev'] == 'presence' && e['online'] == true),
    );
  });

  test('signals reach an online member, marked with the real sender', () async {
    await alice.connect(server);
    await bob.connect(server);
    await alice.join('alice');
    await bob.join('bob');
    await alice.client.call('signal', {
      'to': bob.uid,
      'from': 'someone-else',
      'type': 'offer',
      'payload': {'sdp': 'v=0'},
    });
    await until(() => bob.events.any((e) => e['ev'] == 'signal'));
    final s = bob.events.firstWhere((e) => e['ev'] == 'signal');
    expect(s['from'], alice.uid);
    expect(s['payload']['sdp'], 'v=0');
  });

  test('the newest connection of a member replaces the older', () async {
    await alice.connect(server);
    await alice.join('alice');
    final first = alice.client;
    await alice.connect(server);
    await until(() => first.state != LinkState.online);
    await first.dispose();
    expect(server.onlineUids, {alice.uid});
  });

  test('a removed member is disconnected and forgotten', () async {
    await alice.connect(server);
    await alice.join('alice');
    await server.remove(alice.uid);
    await until(() => alice.events.any((e) => e['status'] == 'removed'));
    expect(server.members, isEmpty);
  });

  test('a phone holding the wrong server key never connects', () async {
    final other = await Bsp.newKeyPair();
    alice.client = ServerClient(
      identity: alice.identity,
      serverKey: base64Encode(await Bsp.publicOf(other)),
      addresses: ['127.0.0.1:${server.port}'],
      discover: false,
    );
    await alice.client.start();
    await until(() => alice.client.state == LinkState.waiting);
    expect(alice.client.online, isFalse);
  });

  test('dead addresses are skipped: the one that answers wins', () async {
    // A port nothing listens on, an unresolvable name, then the server.
    final dead = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close();
    await alice.connect(
      server,
      addresses: [
        '127.0.0.1:$deadPort',
        'no-such-host.invalid:47800',
        '127.0.0.1:${server.port}',
      ],
    );
    expect(alice.client.via, '127.0.0.1:${server.port}');
    // The working address moves to the front for next time.
    expect(alice.client.addresses.first, '127.0.0.1:${server.port}');
  });

  test('when the server moves, connected phones are told', () async {
    await alice.connect(server);
    await alice.join('alice');
    await server.setAddresses([
      '198.51.100.20:47800',
      'home.example.org:47800',
    ]);
    await until(
      () =>
          alice.addressUpdates.any((l) => l.contains('home.example.org:47800')),
    );
    expect(alice.client.addresses.first, '198.51.100.20:47800');
  });

  test('a phone reconnects by itself when the server comes back', () async {
    await alice.connect(server);
    await alice.join('alice');
    final port = server.port;
    await server.stop();
    await until(() => !alice.client.online);
    await server.start(port: port);
    await until(() => alice.client.online, within: const Duration(seconds: 20));
    expect((await alice.client.call('me'))['me']['username'], 'alice');
  });

  test('the server keeps its key and members across restarts', () async {
    final dir = await Directory.systemTemp.createTemp('bytechat_server');
    try {
      final store = await ServerStore.open(dir.path);
      store.config
        ..discovery = false
        ..policy = JoinPolicy.open;
      final s = ByteServer(store);
      await s.start(port: 0);
      await alice.connect(s);
      await alice.join('alice');
      await alice.client.dispose();
      await s.dispose();

      final again = await ServerStore.open(dir.path);
      expect(again.publicKey, store.publicKey);
      expect(again.members[alice.uid]?.username, 'alice');
      if (!Platform.isWindows) {
        final mode = (await File(
          '${dir.path}/identity.json',
        ).stat()).modeString();
        expect(mode, 'rw-------');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('a phone finds the server on the local network by itself', () async {
    final store = ServerStore.memory();
    await store.ensureLoaded();
    store.config.policy = JoinPolicy.open;
    final local = ByteServer(store);
    try {
      await local.start(port: 0);
    } catch (_) {
      return;
    }
    try {
      final found = await ServerClient.discoverOnNetwork(
        serverKey: local.publicKey,
        wait: const Duration(milliseconds: 800),
      );
      if (found.isEmpty) {
        markTestSkipped('No local broadcast on this machine');
        return;
      }
      // Only stale addresses known: discovery still gets it there.
      final client = ServerClient(
        identity: alice.identity,
        serverKey: local.publicKey,
        addresses: ['192.0.2.1:1'],
      );
      alice.client = client;
      await client.start();
      await until(() => client.online, within: const Duration(seconds: 15));
    } finally {
      await local.dispose();
    }
  });
}
