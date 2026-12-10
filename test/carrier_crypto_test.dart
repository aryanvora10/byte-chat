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
import 'dart:typed_data';

import 'package:bytechat/services/carrier/carrier_crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

/// The cryptographic promises in docs/carriers.md, each tested on its own.
void main() {
  late SimpleKeyPair alice, bob, carol;
  late String alicePub, bobPub, carolPub;

  Future<String> pub(SimpleKeyPair k) async =>
      base64Encode((await k.extractPublicKey()).bytes);

  setUpAll(() async {
    alice = await X25519().newKeyPair();
    bob = await X25519().newKeyPair();
    carol = await X25519().newKeyPair();
    alicePub = await pub(alice);
    bobPub = await pub(bob);
    carolPub = await pub(carol);
  });

  Future<Uint8List> dir(
    SimpleKeyPair me,
    String mePub,
    String them, {
    required bool sending,
  }) async {
    final pair = await CarrierCrypto.pairKey(
      me: me,
      myPublic: mePub,
      theirPublic: them,
    );
    return CarrierCrypto.directionKey(
      pair,
      fromPublic: sending ? mePub : them,
      toPublic: sending ? them : mePub,
    );
  }

  test(
    'both people arrive at the same key without exchanging anything',
    () async {
      final a = await CarrierCrypto.pairKey(
        me: alice,
        myPublic: alicePub,
        theirPublic: bobPub,
      );
      final b = await CarrierCrypto.pairKey(
        me: bob,
        myPublic: bobPub,
        theirPublic: alicePub,
      );
      expect(a, b);
    },
  );

  test('the recipient recognises and opens a bundle meant for it', () async {
    final out = await dir(alice, alicePub, bobPub, sending: true);
    final into = await dir(bob, bobPub, alicePub, sending: false);
    final sealed = await CarrierCrypto.seal(
      direction: out,
      plaintext: utf8.encode('hello'),
    );
    expect(await CarrierCrypto.isFor(into, sealed.bundle), isTrue);
    expect(
      utf8.decode((await CarrierCrypto.open(into, sealed.bundle))!),
      'hello',
    );
  });

  test(
    'anyone else — a carrier included — can neither match nor open it',
    () async {
      final out = await dir(alice, alicePub, bobPub, sending: true);
      final sealed = await CarrierCrypto.seal(
        direction: out,
        plaintext: utf8.encode('hello'),
      );
      // Carol shares keys with Alice and with Bob, but not *this* pair's key.
      for (final carolDir in [
        await dir(carol, carolPub, alicePub, sending: false),
        await dir(carol, carolPub, bobPub, sending: false),
        await dir(carol, carolPub, bobPub, sending: true),
      ]) {
        expect(await CarrierCrypto.isFor(carolDir, sealed.bundle), isFalse);
        expect(await CarrierCrypto.open(carolDir, sealed.bundle), isNull);
      }
    },
  );

  test('the two directions never match each other', () async {
    // Alice's mail to Bob does not look like Bob's mail to Alice.
    final aliceToBob = await dir(alice, alicePub, bobPub, sending: true);
    final bobFromAlice = await dir(bob, bobPub, alicePub, sending: false);
    final aliceFromBob = await dir(alice, alicePub, bobPub, sending: false);
    final sealed = await CarrierCrypto.seal(
      direction: aliceToBob,
      plaintext: [1, 2, 3],
    );
    expect(await CarrierCrypto.isFor(bobFromAlice, sealed.bundle), isTrue);
    expect(await CarrierCrypto.isFor(aliceFromBob, sealed.bundle), isFalse);
  });

  test('the burn deletes only its own bundle', () async {
    final out = await dir(alice, alicePub, bobPub, sending: true);
    final one = await CarrierCrypto.seal(direction: out, plaintext: [1]);
    final two = await CarrierCrypto.seal(direction: out, plaintext: [2]);
    expect(await CarrierCrypto.burnMatches(one.burn, one.bundle.tag), isTrue);
    expect(await CarrierCrypto.burnMatches(one.burn, two.bundle.tag), isFalse);
  });

  test(
    'the recipient can compute the burn; a carrier cannot forge one',
    () async {
      final out = await dir(alice, alicePub, bobPub, sending: true);
      final into = await dir(bob, bobPub, alicePub, sending: false);
      final sealed = await CarrierCrypto.seal(direction: out, plaintext: [9]);
      final fromRecipient = await CarrierCrypto.burnFor(
        into,
        sealed.bundle.nonce,
      );
      expect(
        await CarrierCrypto.burnMatches(fromRecipient, sealed.bundle.tag),
        isTrue,
      );
      // Everything a carrier holds — nonce, tag, body — is no help.
      final guess = await CarrierCrypto.burnFor(
        await dir(carol, carolPub, bobPub, sending: false),
        sealed.bundle.nonce,
      );
      expect(
        await CarrierCrypto.burnMatches(guess, sealed.bundle.tag),
        isFalse,
      );
    },
  );

  test('knowing the burn does not open the bundle', () async {
    // Burns are gossiped to everyone. If the body key could be had from the
    // burn, every carrier that kept a copy could read it once delivered. So
    // play the carrier: hold the burn, nonce, tag and body, and try the ways
    // an implementation might have turned the burn into the key.
    final out = await dir(alice, alicePub, bobPub, sending: true);
    final sealed = await CarrierCrypto.seal(
      direction: out,
      plaintext: utf8.encode('secret'),
    );
    final b = sealed.bundle;
    final burn = sealed.burn;
    final hmac = Hmac.sha256();
    Future<List<int>> mac(List<int> key, List<int> data) async =>
        (await hmac.calculateMac(data, secretKey: SecretKey(key))).bytes;

    final candidates = <List<int>>[
      burn,
      (await Sha256().hash(burn)).bytes,
      await mac(burn, [...utf8.encode('key|'), ...b.nonce]),
      await mac(burn, utf8.encode('key')),
      await (await Hkdf(
        hmac: hmac,
        outputLength: 32,
      ).deriveKey(secretKey: SecretKey(burn), nonce: b.nonce)).extractBytes(),
    ];
    final split = b.body.length - 16;
    for (final key in candidates) {
      await expectLater(
        AesGcm.with256bits().decrypt(
          SecretBox(
            b.body.sublist(0, split),
            nonce: List.filled(12, 0),
            mac: Mac(b.body.sublist(split)),
          ),
          secretKey: SecretKey(key),
          aad: [...b.nonce, ...b.tag],
        ),
        throwsA(anything),
      );
    }
  });

  test('every bundle is one of a few fixed sizes', () async {
    final out = await dir(alice, alicePub, bobPub, sending: true);
    for (final n in [0, 1, 500, 1006, 1007, 4000, 16000]) {
      final sealed = await CarrierCrypto.seal(
        direction: out,
        plaintext: List.filled(n, 65),
      );
      expect(
        CarrierCrypto.buckets,
        contains(sealed.bundle.body.length),
        reason: '$n',
      );
    }
    expect(
      () => CarrierCrypto.seal(
        direction: out,
        plaintext: List.filled(CarrierCrypto.maxPlaintext + 1, 0),
      ),
      throwsArgumentError,
    );
  });

  test('a tampered bundle does not open', () async {
    final out = await dir(alice, alicePub, bobPub, sending: true);
    final into = await dir(bob, bobPub, alicePub, sending: false);
    final sealed = await CarrierCrypto.seal(
      direction: out,
      plaintext: [1, 2, 3],
    );
    final body = Uint8List.fromList(sealed.bundle.body)..[5] ^= 1;
    final bent = CarriedBundle(
      nonce: sealed.bundle.nonce,
      tag: sealed.bundle.tag,
      body: body,
    );
    expect(await CarrierCrypto.open(into, bent), isNull);
  });

  test('malformed bundles are refused before they are decoded', () {
    final ok = {
      'n': base64Encode(List.filled(16, 1)),
      't': base64Encode(List.filled(16, 2)),
      'b': base64Encode(List.filled(1024, 3)),
    };
    expect(CarriedBundle.fromWire(ok), isNotNull);
    expect(
      CarriedBundle.fromWire({...ok, 'b': base64Encode(List.filled(1000, 3))}),
      isNull,
    );
    expect(
      CarriedBundle.fromWire({...ok, 'n': base64Encode(List.filled(8, 1))}),
      isNull,
    );
    expect(CarriedBundle.fromWire({...ok, 'b': 'A' * 100000}), isNull);
    expect(CarriedBundle.fromWire('nonsense'), isNull);
  });
}
