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

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// One carried bundle as it travels and is stored: three opaque fields.
///
/// Nothing on it names anyone. See docs/carriers.md.
class CarriedBundle {
  const CarriedBundle({
    required this.nonce,
    required this.tag,
    required this.body,
  });

  final Uint8List nonce;
  final Uint8List tag;
  final Uint8List body;

  String get tagHex => hex(tag);

  Map<String, dynamic> toWire() => {
    'n': base64Encode(nonce),
    't': base64Encode(tag),
    'b': base64Encode(body),
  };

  /// Null for anything malformed. Sizes are checked before anything else is
  /// done with it: a bundle is something a stranger's phone made.
  static CarriedBundle? fromWire(Object? raw) {
    if (raw is! Map) return null;
    try {
      final n = raw['n'], t = raw['t'], b = raw['b'];
      if (n is! String || t is! String || b is! String) return null;
      // Base64 of the largest bucket, with slack: refuse before decoding.
      if (b.length > CarrierCrypto.buckets.last * 4 ~/ 3 + 8) return null;
      final nonce = base64Decode(n);
      final tag = base64Decode(t);
      final body = base64Decode(b);
      if (nonce.length != CarrierCrypto.nonceBytes) return null;
      if (tag.length != CarrierCrypto.tagBytes) return null;
      if (!CarrierCrypto.buckets.contains(body.length)) return null;
      return CarriedBundle(nonce: nonce, tag: tag, body: body);
    } catch (_) {
      return null;
    }
  }
}

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The cryptography of carrying. See docs/carriers.md for the reasoning.
class CarrierCrypto {
  CarrierCrypto._();

  static const int nonceBytes = 16;
  static const int tagBytes = 16;
  static const int burnBytes = 32;
  static const int _macBytes = 16;
  static const int _lengthBytes = 2;

  /// Fixed body sizes. Every text bundle is one of these, padded, so size
  /// says little about what is inside.
  static const List<int> buckets = [1024, 4096, 16384];

  static int get maxPlaintext => buckets.last - _macBytes - _lengthBytes;

  static final _x25519 = X25519();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _hmac = Hmac.sha256();
  static final _sha256 = Sha256();
  static final _aes = AesGcm.with256bits();

  /// The key two contacts share for carrying, computed by each on their own.
  ///
  /// From their two long-term keys, so a carrier — who has neither private
  /// key — cannot compute it. Ordered, so both arrive at the same key.
  static Future<Uint8List> pairKey({
    required SimpleKeyPair me,
    required String myPublic,
    required String theirPublic,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: me,
      remotePublicKey: SimplePublicKey(
        base64Decode(theirPublic),
        type: KeyPairType.x25519,
      ),
    );
    final ordered = myPublic.compareTo(theirPublic) < 0
        ? '$myPublic|$theirPublic'
        : '$theirPublic|$myPublic';
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: utf8.encode('bytechat/carry/pair/v1|$ordered'),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// The key for one direction. A's bundles to B and B's to A never share
  /// tags, keys or burns.
  static Future<Uint8List> directionKey(
    Uint8List pair, {
    required String fromPublic,
    required String toPublic,
  }) => _mac(pair, utf8.encode('dir|$fromPublic>$toPublic'));

  static Future<Uint8List> _mac(List<int> key, List<int> data) async {
    final mac = await _hmac.calculateMac(data, secretKey: SecretKey(key));
    return Uint8List.fromList(mac.bytes);
  }

  /// The secret whose release deletes a bundle everywhere. Only the two
  /// people sharing [direction] can compute it.
  static Future<Uint8List> burnFor(Uint8List direction, List<int> nonce) =>
      _mac(direction, [...utf8.encode('burn|'), ...nonce]);

  static Future<Uint8List> tagOf(List<int> burn) async {
    final hash = await _sha256.hash(burn);
    return Uint8List.fromList(hash.bytes.sublist(0, tagBytes));
  }

  /// Whether [burn] is the one that deletes a bundle tagged [tag]. Anyone can
  /// check this; only the sender and recipient can produce a burn that passes.
  static Future<bool> burnMatches(List<int> burn, List<int> tag) async =>
      burn.length == burnBytes && listEquals(await tagOf(burn), tag);

  /// Seals [plaintext] for the other end of [direction].
  static Future<({CarriedBundle bundle, Uint8List burn})> seal({
    required Uint8List direction,
    required List<int> plaintext,
    Random? random,
  }) async {
    if (plaintext.length > maxPlaintext) {
      throw ArgumentError('too large to carry');
    }
    final rng = random ?? Random.secure();
    final nonce = Uint8List.fromList(
      List.generate(nonceBytes, (_) => rng.nextInt(256)),
    );
    final burn = await burnFor(direction, nonce);
    final tag = await tagOf(burn);

    final size = buckets.firstWhere(
      (b) => b - _macBytes - _lengthBytes >= plaintext.length,
    );
    final padded = Uint8List(size - _macBytes)
      ..[0] = plaintext.length >> 8
      ..[1] = plaintext.length & 0xFF
      ..setRange(_lengthBytes, _lengthBytes + plaintext.length, plaintext);

    final key = await _mac(direction, [...utf8.encode('key|'), ...nonce]);
    final box = await _aes.encrypt(
      padded,
      secretKey: SecretKey(key),
      // The key is new for every bundle, so a fixed nonce never repeats
      // under one key.
      nonce: List.filled(12, 0),
      aad: [...nonce, ...tag],
    );
    return (
      bundle: CarriedBundle(
        nonce: nonce,
        tag: tag,
        body: Uint8List.fromList([...box.cipherText, ...box.mac.bytes]),
      ),
      burn: burn,
    );
  }

  /// Whether a bundle was sealed along [direction] — answered without
  /// opening it, from its nonce and tag alone.
  static Future<bool> isFor(Uint8List direction, CarriedBundle bundle) async =>
      listEquals(
        await tagOf(await burnFor(direction, bundle.nonce)),
        bundle.tag,
      );

  /// The plaintext, or null if this bundle was not sealed along [direction]
  /// or has been tampered with.
  static Future<Uint8List?> open(
    Uint8List direction,
    CarriedBundle bundle,
  ) async {
    try {
      final key = await _mac(direction, [
        ...utf8.encode('key|'),
        ...bundle.nonce,
      ]);
      final split = bundle.body.length - _macBytes;
      final padded = await _aes.decrypt(
        SecretBox(
          bundle.body.sublist(0, split),
          nonce: List.filled(12, 0),
          mac: Mac(bundle.body.sublist(split)),
        ),
        secretKey: SecretKey(key),
        aad: [...bundle.nonce, ...bundle.tag],
      );
      final length = (padded[0] << 8) | padded[1];
      if (length > padded.length - _lengthBytes) return null;
      return Uint8List.fromList(
        padded.sublist(_lengthBytes, _lengthBytes + length),
      );
    } catch (_) {
      return null;
    }
  }
}
