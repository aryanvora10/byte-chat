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

import 'package:cryptography/cryptography.dart';

/// The keys one radio session runs on: one per direction.
class RadioSessionKeys {
  const RadioSessionKeys({required this.send, required this.receive});

  final SecretKey send;
  final SecretKey receive;
}

/// What two contacts share without ever exchanging it.
class RadioPairKey {
  const RadioPairKey({required this.key, required this.weAreLower});

  final SecretKey key;

  /// Whether our identity key sorts first. Both sides compute the same
  /// ordering, which settles direction labels and crossed handshakes.
  final bool weAreLower;
}

/// Byte-level cryptography for the radio, where every byte costs airtime.
///
/// **Sealed** frames carry the handshake, encrypted to a pinned identity key
/// through a one-off X25519 exchange, under a label of their own so they can
/// never be replayed into chat. Wire: `epk ‖ nonce ‖ mac ‖ ct`.
///
/// **Session** frames carry everything after it. Their keys come from four
/// inputs, and each is there for a reason:
///
/// * an X25519 exchange between two **ephemeral** keys, thrown away when the
///   session ends — this is the forward secrecy: a private key stolen later
///   opens the recorded handshake, but cannot recompute this;
/// * the **pair key**, from the two identity keys — only these two contacts
///   hold it;
/// * both **challenges**, which each travelled sealed to one identity — so
///   the session proves possession of both private keys at the time.
///
/// Wire: `counter ‖ mac ‖ ct`, where the 4-byte counter is the nonce and is
/// accepted once, so a recorded frame cannot be replayed.
///
/// **Tags** route frames without naming anyone. Each is an HMAC under the
/// pair key of the current time window and the direction, so a listener sees
/// short values that differ for every pair of people and change every
/// window, and cannot tie them to an account or to each other.
///
/// Every frame binds its clear header as associated data, so a tag or frame
/// type cannot be altered in flight.
class RadioCrypto {
  RadioCrypto(this._identity);

  final Future<SimpleKeyPair> Function() _identity;

  static const int challengeLength = 12;
  static const int ephemeralLength = 32;
  static const int _epkLength = 32;
  static const int _nonceLength = 12;
  static const int _macLength = 16;
  static const int _counterLength = 4;
  static const int tagBytes = 4;

  static const int sealedOverhead = _epkLength + _nonceLength + _macLength;
  static const int sessionOverhead = _counterLength + _macLength;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _hmac = Hmac.sha256();

  static const _sealLabel = 'bytechat/radio/seal/v3';
  static const _pairLabel = 'bytechat/radio/pair/v3';
  static const _sessionLabel = 'bytechat/radio/session/v3';
  static const _tagLabel = 'bytechat/radio/tag/v3';

  Future<Uint8List> seal({
    required List<int> clear,
    required String recipientPublicKey,
    required List<int> aad,
  }) async {
    final ephemeral = await _x25519.newKeyPair();
    final shared = await _x25519.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(
        base64Decode(recipientPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: utf8.encode(_sealLabel),
    );
    final box = await _aes.encrypt(clear, secretKey: key, aad: aad);
    final epk = await ephemeral.extractPublicKey();
    return Uint8List.fromList([
      ...epk.bytes,
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  /// Null when the frame was not sealed to us, or was altered.
  Future<Uint8List?> open({
    required List<int> packed,
    required List<int> aad,
  }) async {
    if (packed.length < sealedOverhead) return null;
    try {
      var at = 0;
      List<int> take(int n) => packed.sublist(at, at += n);
      final epk = take(_epkLength);
      final nonce = take(_nonceLength);
      final mac = take(_macLength);
      final ct = packed.sublist(at);

      final shared = await _x25519.sharedSecretKey(
        keyPair: await _identity(),
        remotePublicKey: SimplePublicKey(epk, type: KeyPairType.x25519),
      );
      final key = await _hkdf.deriveKey(
        secretKey: shared,
        nonce: utf8.encode(_sealLabel),
      );
      final clear = await _aes.decrypt(
        SecretBox(ct, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } catch (_) {
      return null;
    }
  }

  /// The key this device shares with the holder of [theirPublicKey], from a
  /// static X25519 exchange. Both sides arrive at it independently.
  Future<RadioPairKey> pairWith(String theirPublicKey) async {
    final identity = await _identity();
    final mine = base64Encode((await identity.extractPublicKey()).bytes);
    final shared = await _x25519.sharedSecretKey(
      keyPair: identity,
      remotePublicKey: SimplePublicKey(
        base64Decode(theirPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final weAreLower = mine.compareTo(theirPublicKey) < 0;
    final ordered = weAreLower
        ? '$mine|$theirPublicKey'
        : '$theirPublicKey|$mine';
    return RadioPairKey(
      key: await _hkdf.deriveKey(
        secretKey: shared,
        nonce: utf8.encode('$_pairLabel|$ordered'),
      ),
      weAreLower: weAreLower,
    );
  }

  /// The routing tag for one direction of a pair in one time window.
  static Future<String> tag(
    SecretKey pairKey,
    int window, {
    required bool fromLower,
  }) async {
    final mac = await _hmac.calculateMac(
      utf8.encode('$_tagLabel|$window|${fromLower ? 'lo' : 'hi'}'),
      secretKey: pairKey,
    );
    return mac.bytes
        .take(tagBytes)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static Future<SimpleKeyPair> newEphemeral() => _x25519.newKeyPair();

  static Future<List<int>> publicBytes(SimpleKeyPair pair) async =>
      (await pair.extractPublicKey()).bytes;

  /// Derives a session. [ephemeral] is our own one-off key, [remoteEphemeral]
  /// theirs; the rest is the same on both sides.
  static Future<
    ({SecretKey initiatorToResponder, SecretKey responderToInitiator})
  >
  deriveSession({
    required SimpleKeyPair ephemeral,
    required List<int> remoteEphemeral,
    required List<int> initiatorEphemeral,
    required List<int> responderEphemeral,
    required SecretKey pairKey,
    required List<int> initiatorChallenge,
    required List<int> responderChallenge,
  }) async {
    final exchanged = await _x25519.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(
        remoteEphemeral,
        type: KeyPairType.x25519,
      ),
    );
    final ikm = SecretKey([
      ...await exchanged.extractBytes(),
      ...await pairKey.extractBytes(),
      ...initiatorChallenge,
      ...responderChallenge,
    ]);
    // Both ephemeral keys go into the label, so the session is bound to this
    // exact exchange and not merely to its secrets.
    final transcript =
        '${base64Encode(initiatorEphemeral)}|${base64Encode(responderEphemeral)}';
    Future<SecretKey> leg(String direction) => _hkdf.deriveKey(
      secretKey: ikm,
      nonce: utf8.encode('$_sessionLabel|$transcript|$direction'),
    );
    return (
      initiatorToResponder: await leg('i2r'),
      responderToInitiator: await leg('r2i'),
    );
  }

  static List<int> _nonceFor(int counter) => [
    0, 0, 0, 0, 0, 0, 0, 0, //
    (counter >> 24) & 0xFF,
    (counter >> 16) & 0xFF,
    (counter >> 8) & 0xFF,
    counter & 0xFF,
  ];

  static Future<Uint8List> encrypt({
    required SecretKey key,
    required int counter,
    required List<int> clear,
    required List<int> aad,
  }) async {
    final nonce = _nonceFor(counter);
    final box = await _aes.encrypt(
      clear,
      secretKey: key,
      nonce: nonce,
      aad: aad,
    );
    return Uint8List.fromList([
      ...nonce.sublist(8),
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  /// Null when [key] did not produce this frame. The caller checks the
  /// counter against what it has already accepted.
  static Future<({int counter, Uint8List clear})?> decrypt({
    required SecretKey key,
    required List<int> packed,
    required List<int> aad,
  }) async {
    if (packed.length < sessionOverhead) return null;
    final counter =
        (packed[0] << 24) | (packed[1] << 16) | (packed[2] << 8) | packed[3];
    try {
      final clear = await _aes.decrypt(
        SecretBox(
          packed.sublist(sessionOverhead),
          nonce: _nonceFor(counter),
          mac: Mac(packed.sublist(_counterLength, sessionOverhead)),
        ),
        secretKey: key,
        aad: aad,
      );
      return (counter: counter, clear: Uint8List.fromList(clear));
    } catch (_) {
      return null;
    }
  }
}
