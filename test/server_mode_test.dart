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

import 'package:bytechat/models/contact.dart';
import 'package:bytechat/services/crypto_service.dart';
import 'package:bytechat/services/local_db.dart';
import 'package:bytechat/services/server/server_backend.dart';
import 'package:bytechat/services/server/server_services.dart';
import 'package:bytechat/services/server/server_session.dart';
import 'package:bytechat_server/bytechat_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Just enough of the database for the backend: contacts and changes.
class _Contacts implements LocalDb {
  final Map<String, Contact> byUid = {};
  final StreamController<void> _changes = StreamController.broadcast();

  void add(String uid, String publicKey) {
    byUid[uid] = Contact(
      uid: uid,
      username: uid,
      displayName: uid,
      addedAt: DateTime.now(),
      publicKey: publicKey,
    );
    _changes.add(null);
  }

  @override
  Future<List<Contact>> contacts() async => byUid.values.toList();

  @override
  Future<Contact?> contact(String uid) async => byUid[uid];

  @override
  Stream<void> get changes => _changes.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A server that answers a lookup with its own key under someone's uid —
/// the swap a compromised server would try.
class _LyingSession extends ServerSession {
  _LyingSession(super.crypto, this.victimUid, this.ownKey);

  final String victimUid;
  final String ownKey;

  @override
  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic> args = const {},
  ]) async => {
    'ok': true,
    'profile': {
      'uid': victimUid,
      'publicKey': ownKey,
      'username': 'bob',
      'displayName': 'Bob',
    },
  };
}

class _Phone {
  _Phone(this.name, this.crypto, this.session, this.db);

  static Future<_Phone> make(String name) async {
    final crypto = CryptoService.withIdentity(await Bsp.newKeyPair());
    final session = ServerSession(crypto);
    await session.load();
    return _Phone(name, crypto, session, _Contacts());
  }

  final String name;
  final CryptoService crypto;
  final ServerSession session;
  final _Contacts db;
  late ServerBackend backend;
  final inbox = <({String peerUid, Map<String, dynamic> payload})>[];
  bool gone = false;

  String get uid => session.uid!;

  Future<void> joinAt(ByteServer server) async {
    await session.choose(
      ServerLinkCode(
        serverKey: server.publicKey,
        name: 'test',
        addresses: ['127.0.0.1:${server.port}'],
      ),
    );
    await until(() => session.online, '$name online');
    await session.join(username: name, displayName: name.toUpperCase());
    expect(session.joined, isTrue);
    backend = ServerBackend(
      session: session,
      selfUid: uid,
      crypto: crypto,
      db: db,
    );
    backend.inbound().listen(inbox.add);
  }
}

Future<void> until(bool Function() done, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 15));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('Timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding blocks real HTTP; these tests talk to a real server.
  HttpOverrides.global = null;

  late ByteServer server;
  late _Phone alice, bob;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore.memory();
    await store.ensureLoaded();
    store.config
      ..discovery = false
      ..policy = JoinPolicy.open;
    server = ByteServer(store);
    await server.start(port: 0);
    // Both phones load before either joins: they share one mocked
    // preferences store, as two apps never would.
    alice = await _Phone.make('alice');
    bob = await _Phone.make('bob');
    await alice.joinAt(server);
    await bob.joinAt(server);
  });

  tearDown(() async {
    for (final phone in [alice, bob]) {
      if (phone.gone) continue;
      await phone.backend.dispose();
      phone.session.dispose();
    }
    await server.dispose();
  });

  test('uids on a self-hosted server are the phones\' own keys', () async {
    expect(alice.uid, SelfUid.of(await alice.crypto.publicKey()));
    expect(alice.uid, isNot(bob.uid));
  });

  test('finding someone by handle and PIN, with their key checked', () async {
    final users = ServerUserService(alice.session);
    final pin = bob.session.me!['pin'] as String;
    final found = await users.lookupByConnectCode(username: 'bob', pin: pin);
    expect(found?.uid, bob.uid);
    expect(found?.publicKey, await bob.crypto.publicKey());
    expect(
      await users.lookupByConnectCode(username: 'bob', pin: '000000'),
      isNull,
    );
  });

  test('a server cannot pass its own key off as someone else\'s', () async {
    final lying = _LyingSession(
      alice.crypto,
      bob.uid,
      base64Encode(await Bsp.publicOf(await Bsp.newKeyPair())),
    );
    final users = ServerUserService(lying);
    expect(
      await users.lookupByConnectCode(username: 'bob', pin: '123456'),
      isNull,
    );
    expect(await users.getUser(bob.uid), isNull);
    lying.dispose();
  });

  test('a message left on the server arrives sealed and attributed', () async {
    alice.db.add(bob.uid, await bob.crypto.publicKey());
    bob.db.add(alice.uid, await alice.crypto.publicKey());
    final ok = await alice.backend.deposit(
      peerUid: bob.uid,
      publicKey: await bob.crypto.publicKey(),
      id: 'm-1',
      envelope: {'t': 'msg', 'id': 'm-1', 'body': 'meet at nine'},
      keep: true,
    );
    expect(ok, isTrue);
    await until(() => bob.inbox.isNotEmpty, 'mail delivered');
    expect(bob.inbox.single.peerUid, alice.uid);
    expect(bob.inbox.single.payload['body'], 'meet at nine');
    // Acknowledged, so the server lets it go.
    await until(() => server.queuedFor(bob.uid) == 0, 'mail acknowledged');
  });

  test('mail from someone not yet a contact is checked against the server '
      'key for their uid', () async {
    // Bob has never heard of alice.
    await alice.backend.deposit(
      peerUid: bob.uid,
      publicKey: await bob.crypto.publicKey(),
      id: 'm-2',
      envelope: {'t': 'msg', 'id': 'm-2', 'body': 'hi, new here'},
      keep: true,
    );
    await until(() => bob.inbox.isNotEmpty, 'stranger mail delivered');
    expect(bob.inbox.single.peerUid, alice.uid);
  });

  test('mail that does not prove its sender is dropped', () async {
    bob.db.add(alice.uid, await alice.crypto.publicKey());
    // A third key forges "from alice". It can seal to bob — anyone can —
    // but not tag with the key only alice and bob share.
    final mallory = CryptoService.withIdentity(await Bsp.newKeyPair());
    final sealed = await mallory.seal(
      plainText: jsonEncode({'t': 'msg', 'id': 'x', 'body': 'send money'}),
      recipientPublicKey: await bob.crypto.publicKey(),
    );
    final tag = await MailAuth.tag(
      mine: await mallory.keyPair(),
      theirPublicKey: await bob.crypto.publicKey(),
      from: alice.uid,
      to: bob.uid,
      id: 'x',
      body: jsonEncode(sealed.toMap()),
    );
    await bob.backend.takeMail({
      'ev': 'mail',
      'id': 'x',
      'from': alice.uid,
      'body': jsonEncode({'sealed': sealed.toMap(), 'auth': tag}),
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(bob.inbox, isEmpty);
  });

  test(
    'live-only traffic reaches an online peer and is never stored',
    () async {
      // Contacts are watched, so their presence is known before it is needed.
      alice.db.add(bob.uid, await bob.crypto.publicKey());
      await until(() => alice.backend.liveVia(bob.uid), 'bob seen online');
      final ok = await alice.backend.deposit(
        peerUid: bob.uid,
        publicKey: await bob.crypto.publicKey(),
        id: 'chunk-1',
        envelope: {'t': 'mchunk', 'n': 0},
        keep: false,
      );
      expect(ok, isTrue);
      await until(() => bob.inbox.isNotEmpty, 'live chunk');
      expect(server.queuedFor(bob.uid), 0);

      await bob.backend.dispose();
      bob.session.dispose();
      bob.gone = true;
      await until(() => !alice.backend.liveVia(bob.uid), 'bob seen offline');
      expect(
        await alice.backend.deposit(
          peerUid: bob.uid,
          publicKey: await bob.crypto.publicKey(),
          id: 'chunk-2',
          envelope: {'t': 'mchunk', 'n': 1},
          keep: false,
        ),
        isFalse,
      );
    },
  );

  test('direct links get STUN from the server itself', () {
    final ice = alice.backend.iceServers();
    expect(ice.single['urls'], ['stun:127.0.0.1:${server.port}']);
  });
}
