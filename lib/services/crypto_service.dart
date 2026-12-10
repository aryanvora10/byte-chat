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
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SealedMessage {
  const SealedMessage({
    required this.ephemeralPublicKey,
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  factory SealedMessage.fromMap(Map<String, dynamic> map) => SealedMessage(
    ephemeralPublicKey: map['epk'] as String,
    nonce: map['nonce'] as String,
    cipherText: map['ct'] as String,
    mac: map['mac'] as String,
  );

  final String ephemeralPublicKey;
  final String nonce;
  final String cipherText;
  final String mac;

  Map<String, dynamic> toMap() => {
    'epk': ephemeralPublicKey,
    'nonce': nonce,
    'ct': cipherText,
    'mac': mac,
  };
}

class CryptoService {
  /// [keyEntry] names the identity in secure storage. Each space has its
  /// own, so two servers cannot tell they are talking to the same phone.
  CryptoService({String keyEntry = defaultKeyEntry})
    : _privateKeyEntry = keyEntry;

  /// An identity held in memory rather than secure storage, for tests.
  @visibleForTesting
  CryptoService.withIdentity(SimpleKeyPair identity)
    : _cached = identity,
      _privateKeyEntry = defaultKeyEntry;

  static const String defaultKeyEntry = 'x25519_private_key';
  final String _privateKeyEntry;

  /// Forgets a space's identity for good.
  static Future<void> deleteIdentity(String keyEntry) =>
      const FlutterSecureStorage().delete(key: keyEntry);

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  final X25519 _x25519 = X25519();
  final Cipher _cipher = AesGcm.with256bits();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  SimpleKeyPair? _cached;

  Future<SimpleKeyPair> keyPair() async {
    final cached = _cached;
    if (cached != null) return cached;

    final stored = await _storage.read(key: _privateKeyEntry);
    if (stored != null) {
      final pair = await _x25519.newKeyPairFromSeed(base64Decode(stored));
      _cached = pair;
      return pair;
    }

    final pair = await _x25519.newKeyPair();
    final seed = await pair.extractPrivateKeyBytes();
    await _storage.write(key: _privateKeyEntry, value: base64Encode(seed));
    _cached = pair;
    return pair;
  }

  Future<String> publicKey() async {
    final pair = await keyPair();
    final pub = await pair.extractPublicKey();
    return base64Encode(pub.bytes);
  }

  Future<SealedMessage> seal({
    required String plainText,
    required String recipientPublicKey,
  }) async {
    final recipient = SimplePublicKey(
      base64Decode(recipientPublicKey),
      type: KeyPairType.x25519,
    );

    final ephemeral = await _x25519.newKeyPair();
    final shared = await _x25519.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: recipient,
    );
    final key = await _deriveKey(shared);

    final box = await _cipher.encrypt(utf8.encode(plainText), secretKey: key);
    final ephemeralPub = await ephemeral.extractPublicKey();

    return SealedMessage(
      ephemeralPublicKey: base64Encode(ephemeralPub.bytes),
      nonce: base64Encode(box.nonce),
      cipherText: base64Encode(box.cipherText),
      mac: base64Encode(box.mac.bytes),
    );
  }

  Future<String> open(SealedMessage sealed) async {
    final ephemeral = SimplePublicKey(
      base64Decode(sealed.ephemeralPublicKey),
      type: KeyPairType.x25519,
    );

    final shared = await _x25519.sharedSecretKey(
      keyPair: await keyPair(),
      remotePublicKey: ephemeral,
    );
    final key = await _deriveKey(shared);

    final box = SecretBox(
      base64Decode(sealed.cipherText),
      nonce: base64Decode(sealed.nonce),
      mac: Mac(base64Decode(sealed.mac)),
    );

    final clear = await _cipher.decrypt(box, secretKey: key);
    return utf8.decode(clear);
  }

  Future<SecretKey> _deriveKey(SecretKey shared) {
    return _hkdf.deriveKey(
      secretKey: shared,
      nonce: Uint8List.fromList(utf8.encode('bytechat/seal/v1')),
    );
  }
}
