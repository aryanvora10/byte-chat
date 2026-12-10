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

import 'package:cryptography/cryptography.dart';

/// The two keys of one Bluetooth session, one per direction.
class NearbySessionKeys {
  const NearbySessionKeys({required this.send, required this.receive});

  final SecretKey send;
  final SecretKey receive;
}

/// Cryptography for Bluetooth links between nearby phones.
///
/// A phone advertises only a random name. When two phones connect, neither
/// says who it is. Each sends a fresh nonce and a one-off X25519 key, then a
/// list of **proofs**, one per contact:
///
///     proof = HMAC(pairKey, label ‖ myNonce ‖ theirNonce ‖ myEph ‖ theirEph)
///
/// where `pairKey` comes from the two identity keys and only those two
/// contacts can compute it. A phone that finds a proof matching one of its
/// contacts has recognised that contact, and the contact has proved it holds
/// the identity key. A stranger sees a padded list of random-looking bytes
/// that changes every connection, and learns nothing, not even whether the
/// two phones have met before.
///
/// Public keys are published, so a tag computed from a public key alone (as
/// some mesh apps do) lets anyone recognise anyone. The pair key needs one
/// of the two private keys.
///
/// Everything after the proofs travels under session keys from both
/// ephemeral keys *and* the pair key: forward secret, and bound to the
/// contacts, so a relay in the middle that passed the proofs along still
/// cannot read or forge a single message.
class NearbyCrypto {
  NearbyCrypto(this._identity);

  final Future<SimpleKeyPair> Function() _identity;

  static const int nonceLength = 16;
  static const int ephemeralLength = 32;
  static const int proofLength = 12;

  /// Proof lists are padded to a multiple of this, so their length says
  /// little about how many contacts a phone has.
  static const int proofBucket = 16;
  static const int maxProofs = 2048;

  static final _x25519 = X25519();
  static final _hmac = Hmac.sha256();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final AesGcm _aes = AesGcm.with256bits();
  static final Random _random = Random.secure();

  static const _pairLabel = 'bytechat/nearby/pair/v1';
  static const _proofLabel = 'bytechat/nearby/proof/v1';
  static const _sessionLabel = 'bytechat/nearby/session/v1';

  final Map<String, Future<SecretKey>> _pairs = {};

  static Uint8List randomBytes(int length) =>
      Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

  static Future<SimpleKeyPair> newEphemeral() => _x25519.newKeyPair();

  static Future<Uint8List> publicBytes(SimpleKeyPair pair) async =>
      Uint8List.fromList((await pair.extractPublicKey()).bytes);

  /// The key only this phone and the owner of [theirPublicKey] can derive.
  Future<SecretKey> pairKey(String theirPublicKey) =>
      _pairs.putIfAbsent(theirPublicKey, () async {
        final identity = await _identity();
        final mine = base64Encode((await identity.extractPublicKey()).bytes);
        final shared = await _x25519.sharedSecretKey(
          keyPair: identity,
          remotePublicKey: SimplePublicKey(
            base64Decode(theirPublicKey),
            type: KeyPairType.x25519,
          ),
        );
        final ordered = mine.compareTo(theirPublicKey) < 0
            ? '$mine|$theirPublicKey'
            : '$theirPublicKey|$mine';
        return _hkdf.deriveKey(
          secretKey: shared,
          nonce: utf8.encode('$_pairLabel|$ordered'),
        );
      });

  /// Forgets cached pair keys, for when contacts change.
  void forget() => _pairs.clear();

  static Future<Uint8List> proof(
    SecretKey pairKey, {
    required List<int> senderNonce,
    required List<int> receiverNonce,
    required List<int> senderEphemeral,
    required List<int> receiverEphemeral,
  }) async {
    final mac = await _hmac.calculateMac([
      ...utf8.encode(_proofLabel),
      ...senderNonce,
      ...receiverNonce,
      ...senderEphemeral,
      ...receiverEphemeral,
    ], secretKey: pairKey);
    return Uint8List.fromList(mac.bytes.sublist(0, proofLength));
  }

  /// One proof per contact, padded with random ones and shuffled.
  Future<List<Uint8List>> proofsFor(
    Iterable<String> contactKeys, {
    required List<int> myNonce,
    required List<int> theirNonce,
    required List<int> myEphemeral,
    required List<int> theirEphemeral,
  }) async {
    final out = <Uint8List>[];
    for (final key in contactKeys) {
      if (out.length >= maxProofs) break;
      try {
        out.add(
          await proof(
            await pairKey(key),
            senderNonce: myNonce,
            receiverNonce: theirNonce,
            senderEphemeral: myEphemeral,
            receiverEphemeral: theirEphemeral,
          ),
        );
      } catch (_) {
        // A malformed stored key; that contact simply cannot be recognised.
      }
    }
    final padded = max(
      proofBucket,
      ((out.length + proofBucket - 1) ~/ proofBucket) * proofBucket,
    );
    while (out.length < padded) {
      out.add(randomBytes(proofLength));
    }
    out.shuffle(_random);
    return out;
  }

  /// Which contact, if any, sent [proofs]. [contacts] maps uid → public key.
  Future<String?> identify(
    List<List<int>> proofs,
    Map<String, String> contacts, {
    required List<int> theirNonce,
    required List<int> myNonce,
    required List<int> theirEphemeral,
    required List<int> myEphemeral,
  }) async {
    final seen = {for (final p in proofs) base64Encode(p)};
    for (final MapEntry(key: uid, value: key) in contacts.entries) {
      try {
        final expected = await proof(
          await pairKey(key),
          senderNonce: theirNonce,
          receiverNonce: myNonce,
          senderEphemeral: theirEphemeral,
          receiverEphemeral: myEphemeral,
        );
        if (seen.contains(base64Encode(expected))) return uid;
      } catch (_) {}
    }
    return null;
  }

  /// Session keys from the ephemeral exchange, bound to the pair key and to
  /// both sides' nonces. Each side's send key is the other's receive key.
  static Future<NearbySessionKeys> session({
    required SecretKey pairKey,
    required SimpleKeyPair myEphemeral,
    required List<int> myEphemeralPublic,
    required List<int> theirEphemeral,
    required List<int> myNonce,
    required List<int> theirNonce,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: myEphemeral,
      remotePublicKey: SimplePublicKey(
        theirEphemeral,
        type: KeyPairType.x25519,
      ),
    );
    final weAreLower = _compare(myNonce, theirNonce) < 0;
    final lowNonce = weAreLower ? myNonce : theirNonce;
    final highNonce = weAreLower ? theirNonce : myNonce;
    final lowEph = weAreLower ? myEphemeralPublic : theirEphemeral;
    final highEph = weAreLower ? theirEphemeral : myEphemeralPublic;
    // HMAC keyed by the pair key over the ephemeral secret: neither alone
    // is enough to compute it.
    final mixed = await _hmac.calculateMac([
      ...utf8.encode(_sessionLabel),
      ...await shared.extractBytes(),
      ...lowNonce,
      ...highNonce,
      ...lowEph,
      ...highEph,
    ], secretKey: pairKey);
    final root = SecretKey(mixed.bytes);
    Future<SecretKey> direction(String name) => _hkdf.deriveKey(
      secretKey: root,
      nonce: utf8.encode('$_sessionLabel|$name'),
    );
    final lowToHigh = await direction('lo>hi');
    final highToLow = await direction('hi>lo');
    return weAreLower
        ? NearbySessionKeys(send: lowToHigh, receive: highToLow)
        : NearbySessionKeys(send: highToLow, receive: lowToHigh);
  }

  static Uint8List _counterNonce(int counter) {
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint64(4, counter);
    return nonce;
  }

  /// `ct ‖ mac`, with the counter as nonce. Each direction has its own key,
  /// so a counter is never reused under one key.
  static Future<Uint8List> encrypt(
    SecretKey key,
    int counter,
    List<int> clear,
  ) async {
    final box = await _aes.encrypt(
      clear,
      secretKey: key,
      nonce: _counterNonce(counter),
      aad: utf8.encode('$_sessionLabel|$counter'),
    );
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  static Future<List<int>> decrypt(
    SecretKey key,
    int counter,
    List<int> sealed,
  ) {
    if (sealed.length < 16) {
      throw const FormatException('Too short to be a sealed frame');
    }
    final split = sealed.length - 16;
    return _aes.decrypt(
      SecretBox(
        sealed.sublist(0, split),
        nonce: _counterNonce(counter),
        mac: Mac(sealed.sublist(split)),
      ),
      secretKey: key,
      aad: utf8.encode('$_sessionLabel|$counter'),
    );
  }

  static int _compare(List<int> a, List<int> b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (a[i] != b[i]) return a[i] - b[i];
    }
    return a.length - b.length;
  }

  static int compareBytes(List<int> a, List<int> b) => _compare(a, b);
}
