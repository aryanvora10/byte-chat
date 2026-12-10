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

import 'identity.dart';

/// The handshake between a phone and a self-hosted server, and the frames
/// after it.
///
/// Shaped like Noise IK: the phone knows the server's static key in
/// advance (from the link code), and the server learns the phone's.
///
///     HELLO   0x01 ‖ ce ‖ AEAD(k0, C ‖ time)        k0 from DH(ce, S)
///     WELCOME 0x02 ‖ se ‖ AEAD(s2c, welcome json)
///     DATA    0x03 ‖ counter ‖ AEAD(dir, json)
///
/// Session keys come from three exchanges at once:
///
/// * DH(ce, se) — two one-off keys: forward secrecy;
/// * DH(ce, S)  — only the real server can compute it, so the phone knows
///   which server it reached, whatever address it dialled;
/// * DH(C, se)  — only the real owner of C can compute it, so the server
///   knows which member connected. A replayed HELLO gets a WELCOME no one
///   can read, and its sender can never produce a valid frame.
///
/// The phone's identity key travels encrypted in the HELLO, so someone
/// watching the network sees that a phone connected, not which one.
class Bsp {
  Bsp._();

  static const int hello = 0x01;
  static const int welcome = 0x02;
  static const int data = 0x03;

  static const int keyLength = 32;
  static const int macLength = 16;

  /// How far a HELLO's clock may be from the server's.
  static const Duration helloWindow = Duration(minutes: 10);

  /// Largest frame either side will accept.
  static const int maxFrame = 512 * 1024;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _label = utf8.encode('bytechat/bsp/v1');

  static Future<SimpleKeyPair> newKeyPair() => _x25519.newKeyPair();

  static Future<Uint8List> publicOf(SimpleKeyPair pair) async =>
      Uint8List.fromList((await pair.extractPublicKey()).bytes);

  static Future<List<int>> _dh(SimpleKeyPair mine, List<int> theirs) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519),
    );
    return shared.extractBytes();
  }

  static Future<SecretKey> _helloKey(
    List<int> shared,
    List<int> serverKey,
    List<int> ephemeral,
  ) => _hkdf.deriveKey(
    secretKey: SecretKey(shared),
    nonce: _label,
    info: [...utf8.encode('hello'), ...serverKey, ...ephemeral],
  );

  static Future<LinkCipher> _session({
    required List<int> ikm,
    required List<int> transcript,
    required bool client,
  }) async {
    final salt = sha256([..._label, ...transcript]);
    Future<SecretKey> dir(String name) => _hkdf.deriveKey(
      secretKey: SecretKey(ikm),
      nonce: salt,
      info: utf8.encode(name),
    );
    final c2s = await dir('c2s');
    final s2c = await dir('s2c');
    return client
        ? LinkCipher(send: c2s, receive: s2c)
        : LinkCipher(send: s2c, receive: c2s);
  }

  static Uint8List _nonce(int counter) {
    final n = Uint8List(12);
    ByteData.sublistView(n).setUint64(4, counter);
    return n;
  }

  static Future<Uint8List> _seal(
    SecretKey key,
    int counter,
    List<int> clear,
    List<int> aad,
  ) async {
    final box = await _aes.encrypt(
      clear,
      secretKey: key,
      nonce: _nonce(counter),
      aad: aad,
    );
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  static Future<List<int>> _open(
    SecretKey key,
    int counter,
    List<int> sealed,
    List<int> aad,
  ) {
    if (sealed.length < macLength) {
      throw const FormatException('Frame too short');
    }
    final split = sealed.length - macLength;
    return _aes.decrypt(
      SecretBox(
        sealed.sublist(0, split),
        nonce: _nonce(counter),
        mac: Mac(sealed.sublist(split)),
      ),
      secretKey: key,
      aad: aad,
    );
  }
}

/// The phone's half of the handshake.
class ClientHandshake {
  ClientHandshake._(
    this._identity,
    this._serverKey,
    this._ephemeral,
    this.hello,
  );

  final SimpleKeyPair _identity;
  final List<int> _serverKey;
  final SimpleKeyPair _ephemeral;

  /// The first frame to send.
  final Uint8List hello;

  static Future<ClientHandshake> start({
    required SimpleKeyPair identity,
    required String serverKey,
    DateTime? now,
  }) async {
    final server = base64Decode(serverKey);
    final identityPublic = await Bsp.publicOf(identity);
    final ephemeral = await Bsp.newKeyPair();
    final ce = await Bsp.publicOf(ephemeral);
    final k0 = await Bsp._helloKey(
      await Bsp._dh(ephemeral, server),
      server,
      ce,
    );
    final time = ByteData(8)
      ..setInt64(0, (now ?? DateTime.now()).millisecondsSinceEpoch);
    final sealed = await Bsp._seal(
      k0,
      0,
      [...identityPublic, ...time.buffer.asUint8List()],
      [Bsp.hello],
    );
    final hello = Uint8List.fromList([Bsp.hello, ...ce, ...sealed]);
    return ClientHandshake._(identity, server, ephemeral, hello);
  }

  /// Reads the server's WELCOME. Throws if it did not come from the server
  /// whose key the phone holds.
  Future<({LinkCipher cipher, Map<String, dynamic> welcome})> finish(
    List<int> frame,
  ) async {
    if (frame.length < 1 + Bsp.keyLength + Bsp.macLength ||
        frame[0] != Bsp.welcome) {
      throw const FormatException('Not a welcome');
    }
    final se = frame.sublist(1, 1 + Bsp.keyLength);
    final ikm = [
      ...await Bsp._dh(_ephemeral, se),
      ...await Bsp._dh(_ephemeral, _serverKey),
      ...await Bsp._dh(_identity, se),
    ];
    final cipher = await Bsp._session(
      ikm: ikm,
      transcript: [..._serverKey, ...hello, ...se],
      client: true,
    );
    final clear = await Bsp._open(
      cipher.receive,
      0,
      frame.sublist(1 + Bsp.keyLength),
      [Bsp.welcome],
    );
    cipher._received = 0;
    return (
      cipher: cipher,
      welcome: jsonDecode(utf8.decode(clear)) as Map<String, dynamic>,
    );
  }
}

/// A HELLO the server has read: who it claims to be, and how to answer.
class ServerAccept {
  ServerAccept._(this.clientKey, this._cipher, this._ephemeralPublic);

  /// The connecting phone's identity key, base64. Not yet proven: the
  /// phone proves it by sending a valid frame, which needs its private key.
  final String clientKey;
  final LinkCipher _cipher;
  final List<int> _ephemeralPublic;

  /// Reads a HELLO. Null if it is malformed, not for this server, or stale.
  static Future<ServerAccept?> read(
    List<int> frame, {
    required SimpleKeyPair server,
    DateTime? now,
  }) async {
    try {
      if (frame.length != 1 + 32 + 32 + 8 + Bsp.macLength ||
          frame[0] != Bsp.hello) {
        return null;
      }
      final serverPublic = await Bsp.publicOf(server);
      final ce = frame.sublist(1, 33);
      final k0 = await Bsp._helloKey(
        await Bsp._dh(server, ce),
        serverPublic,
        ce,
      );
      final clear = await Bsp._open(k0, 0, frame.sublist(33), [Bsp.hello]);
      final clientKey = clear.sublist(0, 32);
      final sent = DateTime.fromMillisecondsSinceEpoch(
        ByteData.sublistView(Uint8List.fromList(clear.sublist(32))).getInt64(0),
      );
      final skew = (now ?? DateTime.now()).difference(sent).abs();
      if (skew > Bsp.helloWindow) return null;

      final ephemeral = await Bsp.newKeyPair();
      final se = await Bsp.publicOf(ephemeral);
      final ikm = [
        ...await Bsp._dh(ephemeral, ce),
        ...await Bsp._dh(server, ce),
        ...await Bsp._dh(ephemeral, clientKey),
      ];
      final cipher = await Bsp._session(
        ikm: ikm,
        transcript: [...serverPublic, ...frame, ...se],
        client: false,
      );
      return ServerAccept._(base64Encode(clientKey), cipher, se);
    } catch (_) {
      return null;
    }
  }

  /// The WELCOME frame, and the cipher for everything after it.
  Future<({Uint8List frame, LinkCipher cipher})> answer(
    Map<String, dynamic> welcome,
  ) async {
    final sealed = await Bsp._seal(
      _cipher.send,
      0,
      utf8.encode(jsonEncode(welcome)),
      [Bsp.welcome],
    );
    _cipher._sent = 0;
    return (
      frame: Uint8List.fromList([Bsp.welcome, ..._ephemeralPublic, ...sealed]),
      cipher: _cipher,
    );
  }
}

/// Seals and opens DATA frames in one direction each, with counters that
/// only go up: a frame replayed, reordered or forged is refused.
class LinkCipher {
  LinkCipher({required this.send, required this.receive});

  final SecretKey send;
  final SecretKey receive;
  int _sent = -1;
  int _received = -1;

  Future<Uint8List> seal(Map<String, dynamic> message) async {
    final counter = ++_sent;
    final head = ByteData(8)..setUint64(0, counter);
    final sealed = await Bsp._seal(
      send,
      counter,
      utf8.encode(jsonEncode(message)),
      [Bsp.data],
    );
    return Uint8List.fromList([
      Bsp.data,
      ...head.buffer.asUint8List(),
      ...sealed,
    ]);
  }

  Future<Map<String, dynamic>> open(List<int> frame) async {
    if (frame.length > Bsp.maxFrame) {
      throw const FormatException('Frame too large');
    }
    if (frame.length < 9 + Bsp.macLength || frame[0] != Bsp.data) {
      throw const FormatException('Not a data frame');
    }
    final counter = ByteData.sublistView(
      Uint8List.fromList(frame.sublist(1, 9)),
    ).getUint64(0);
    if (counter <= _received) {
      throw const FormatException('Replayed or reordered frame');
    }
    final clear = await Bsp._open(receive, counter, frame.sublist(9), [
      Bsp.data,
    ]);
    _received = counter;
    return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
  }
}

/// Random bytes as base64url, for ids and invite codes.
String randomToken([int bytes = 16]) {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(bytes, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}
