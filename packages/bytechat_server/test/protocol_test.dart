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
import 'dart:io';
import 'dart:typed_data';

import 'package:bytechat_server/bytechat_server.dart';
import 'package:cryptography/cryptography.dart';
import 'package:test/test.dart';

Future<String> pub(SimpleKeyPair k) async =>
    base64Encode(await Bsp.publicOf(k));

void main() {
  group('uids', () {
    test('a uid is its key, and cannot be paired with another', () async {
      final a = await pub(await Bsp.newKeyPair());
      final b = await pub(await Bsp.newKeyPair());
      final uid = SelfUid.of(a);
      expect(SelfUid.looksLike(uid), isTrue);
      expect(uid, hasLength(28));
      expect(SelfUid.matches(uid, a), isTrue);
      expect(SelfUid.matches(uid, b), isFalse);
      expect(SelfUid.of(a), uid);
    });
  });

  group('link codes', () {
    test('round trip, and survive being pasted badly', () async {
      final key = await pub(await Bsp.newKeyPair());
      final code = ServerLinkCode(
        serverKey: key,
        name: 'home',
        addresses: ['192.168.1.4:47800', 'wss://chat.example.org/bsp'],
        invite: 'ABCDE-FGHJK',
      ).encode();
      final mangled =
          'bytechat://server/ ${code.substring(0, 20)}\n${code.substring(20)} ';
      final back = ServerLinkCode.parse(mangled)!;
      expect(back.serverKey, key);
      expect(back.name, 'home');
      expect(back.addresses, hasLength(2));
      expect(back.invite, 'ABCDE-FGHJK');
      expect(
        back.fingerprint,
        matches(RegExp(r'^[A-Z2-9]{4}(-[A-Z2-9]{4}){3}$')),
      );
    });

    test('garbage is refused', () {
      expect(ServerLinkCode.parse('hello'), isNull);
      expect(ServerLinkCode.parse('bcs1.!!!!'), isNull);
      final badKey = base64Url.encode(utf8.encode(jsonEncode({'k': 'AAAA'})));
      expect(ServerLinkCode.parse('bcs1.$badKey'), isNull);
    });
  });

  group('handshake', () {
    late SimpleKeyPair server, client;
    late String serverKey;
    setUp(() async {
      server = await Bsp.newKeyPair();
      client = await Bsp.newKeyPair();
      serverKey = await pub(server);
    });

    test(
      'both sides end with matching keys, and each knows the other',
      () async {
        final hs = await ClientHandshake.start(
          identity: client,
          serverKey: serverKey,
        );
        final accept = (await ServerAccept.read(hs.hello, server: server))!;
        expect(accept.clientKey, await pub(client));
        final answer = await accept.answer({'hi': 1});
        final done = await hs.finish(answer.frame);
        expect(done.welcome['hi'], 1);

        final up = await done.cipher.seal({'op': 'x'});
        expect((await answer.cipher.open(up))['op'], 'x');
        final down = await answer.cipher.seal({'ev': 'y'});
        expect((await done.cipher.open(down))['ev'], 'y');
      },
    );

    test('the phone hides who it is from anyone watching', () async {
      final hs = await ClientHandshake.start(
        identity: client,
        serverKey: serverKey,
      );
      final raw = await Bsp.publicOf(client);
      final hello = hs.hello;
      for (var i = 0; i + raw.length <= hello.length; i++) {
        var same = true;
        for (var j = 0; j < raw.length && same; j++) {
          same = hello[i + j] == raw[j];
        }
        expect(same, isFalse, reason: 'identity key visible at $i');
      }
    });

    test(
      'a server without the private key cannot pass as the server',
      () async {
        final impostor = await Bsp.newKeyPair();
        final hs = await ClientHandshake.start(
          identity: client,
          serverKey: serverKey,
        );
        // The impostor cannot even read the hello…
        expect(await ServerAccept.read(hs.hello, server: impostor), isNull);
        // …and a welcome built under its own key does not open.
        final forHim = await ClientHandshake.start(
          identity: client,
          serverKey: await pub(impostor),
        );
        final accept = (await ServerAccept.read(
          forHim.hello,
          server: impostor,
        ))!;
        final welcome = await accept.answer({});
        await expectLater(hs.finish(welcome.frame), throwsA(anything));
      },
    );

    test('a replayed hello gets nowhere', () async {
      final hs = await ClientHandshake.start(
        identity: client,
        serverKey: serverKey,
      );
      final accept = (await ServerAccept.read(hs.hello, server: server))!;
      final answer = await accept.answer({});
      // The eavesdropper has the hello but not the client's keys, so any
      // frame it makes is under the wrong key.
      final eve = await ClientHandshake.start(
        identity: await Bsp.newKeyPair(),
        serverKey: serverKey,
      );
      final eveAccept = (await ServerAccept.read(eve.hello, server: server))!;
      final eveAnswer = await eveAccept.answer({});
      final eveDone = await eve.finish(eveAnswer.frame);
      final forged = await eveDone.cipher.seal({'op': 'mail'});
      await expectLater(answer.cipher.open(forged), throwsA(anything));
    });

    test('a stale hello is refused', () async {
      final hs = await ClientHandshake.start(
        identity: client,
        serverKey: serverKey,
        now: DateTime.now().subtract(const Duration(minutes: 11)),
      );
      expect(await ServerAccept.read(hs.hello, server: server), isNull);
    });

    test('frames cannot be replayed or altered', () async {
      final hs = await ClientHandshake.start(
        identity: client,
        serverKey: serverKey,
      );
      final accept = (await ServerAccept.read(hs.hello, server: server))!;
      final answer = await accept.answer({});
      final done = await hs.finish(answer.frame);
      final one = await done.cipher.seal({'n': 1});
      await answer.cipher.open(one);
      await expectLater(answer.cipher.open(one), throwsA(anything));
      final two = await done.cipher.seal({'n': 2});
      final bent = Uint8List.fromList(two)..[two.length - 1] ^= 1;
      await expectLater(answer.cipher.open(bent), throwsA(anything));
    });
  });

  group('mail authenticity', () {
    test('only the real sender can tag a message', () async {
      final alice = await Bsp.newKeyPair();
      final bob = await Bsp.newKeyPair();
      final mallory = await Bsp.newKeyPair();
      final tag = await MailAuth.tag(
        mine: alice,
        theirPublicKey: await pub(bob),
        from: 'a',
        to: 'b',
        id: '1',
        body: 'sealed',
      );
      Future<bool> check({
        String from = 'a',
        String body = 'sealed',
        String? key,
      }) => MailAuth.verify(
        mine: bob,
        theirPublicKey: key ?? '',
        from: from,
        to: 'b',
        id: '1',
        body: body,
        tag: tag,
      );
      expect(await check(key: await pub(alice)), isTrue);
      expect(await check(key: await pub(alice), from: 'x'), isFalse);
      expect(await check(key: await pub(alice), body: 'other'), isFalse);
      // A server forging "from alice" has only alice's public key.
      final forged = await MailAuth.tag(
        mine: mallory,
        theirPublicKey: await pub(bob),
        from: 'a',
        to: 'b',
        id: '1',
        body: 'sealed',
      );
      expect(
        await MailAuth.verify(
          mine: bob,
          theirPublicKey: await pub(alice),
          from: 'a',
          to: 'b',
          id: '1',
          body: 'sealed',
          tag: forged,
        ),
        isFalse,
      );
    });
  });

  group('network helpers', () {
    test('STUN answers with the address it saw', () {
      final request = Uint8List(20);
      final view = ByteData.sublistView(request)
        ..setUint16(0, 0x0001)
        ..setUint16(2, 0)
        ..setUint32(4, 0x2112A442);
      for (var i = 8; i < 20; i++) {
        view.setUint8(i, i * 7);
      }
      for (final from in [
        InternetAddress('203.0.113.9'),
        InternetAddress('2001:db8::42'),
      ]) {
        final reply = Stun.answer(request, from, 51234)!;
        final seen = Stun.mapped(reply)!;
        expect(seen.address, from);
        expect(seen.port, 51234);
      }
      expect(Stun.answer(Uint8List(10), InternetAddress('1.2.3.4'), 1), isNull);
    });

    test('discovery answers only queries for this server', () async {
      final a = await pub(await Bsp.newKeyPair());
      final b = await pub(await Bsp.newKeyPair());
      expect(Discovery.isQueryFor(Discovery.query(), a), isTrue);
      expect(Discovery.isQueryFor(Discovery.query(serverKey: a), a), isTrue);
      expect(Discovery.isQueryFor(Discovery.query(serverKey: b), a), isFalse);
      final answer = Discovery.readAnswer(
        Discovery.answer(serverKey: a, name: 'home', port: 4000),
      )!;
      expect(answer.serverKey, a);
      expect(answer.port, 4000);
      expect(Discovery.readAnswer(utf8.encode('BSPA1{nonsense')), isNull);
    });

    test('addresses in every form people write them', () {
      expect(
        ServerAddress.parse('10.0.0.5')!.uri.toString(),
        'ws://10.0.0.5:47800/bsp',
      );
      expect(ServerAddress.parse('host.lan:9000')!.uri.port, 9000);
      expect(
        ServerAddress.parse('[2001:db8::1]:9000')!.uri.host,
        '2001:db8::1',
      );
      expect(
        ServerAddress.parse('wss://x.example.org')!.uri.toString(),
        'wss://x.example.org/bsp',
      );
      expect(
        ServerAddress.parse('wss://x.example.org/custom')!.uri.path,
        '/custom',
      );
      expect(ServerAddress.parse(''), isNull);
      expect(ServerAddress.parse('host:99999'), isNull);
    });

    test('UPnP descriptions are read', () {
      expect(
        UpnpGateway.ssdpLocation(
          'HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=120\r\n'
          'Location: http://192.168.1.1:5000/rootDesc.xml\r\n\r\n',
        ),
        Uri.parse('http://192.168.1.1:5000/rootDesc.xml'),
      );
      const xml = '''<root><device><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType><controlURL>/l3f</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:2</serviceType>
<controlURL>/ctl/IPConn</controlURL></service></serviceList></device></root>''';
      final service = UpnpGateway.controlService(
        xml,
        Uri.parse('http://192.168.1.1:5000/rootDesc.xml'),
      )!;
      expect(service.type, 'urn:schemas-upnp-org:service:WANIPConnection:2');
      expect(service.control.toString(), 'http://192.168.1.1:5000/ctl/IPConn');
      expect(
        UpnpGateway.soapValue(
          '<s:Body><u:R><NewExternalIPAddress>198.51.100.7</NewExternalIPAddress></u:R></s:Body>',
          'NewExternalIPAddress',
        ),
        '198.51.100.7',
      );
    });
  });
}
