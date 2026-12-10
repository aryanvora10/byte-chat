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

import 'package:cryptography/cryptography.dart';

import 'identity.dart';

/// Proves who wrote a message left in a server mailbox.
///
/// Mail bodies are sealed to the recipient, which hides them from the
/// server but says nothing about the sender: a sealed box is anonymous.
/// Without this, the server could leave a message in Bob's box "from"
/// Alice. The tag is an HMAC under a key only Alice and Bob can derive,
/// over everything that says who, to whom and what.
class MailAuth {
  MailAuth._();

  static final _x25519 = X25519();
  static final _hmac = Hmac.sha256();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const _label = 'bytechat/mail/v1';

  static Future<SecretKey> _pairKey(
    SimpleKeyPair mine,
    String theirPublicKey,
  ) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(
        base64Decode(theirPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final mineB64 = base64Encode((await mine.extractPublicKey()).bytes);
    final ordered = mineB64.compareTo(theirPublicKey) < 0
        ? '$mineB64|$theirPublicKey'
        : '$theirPublicKey|$mineB64';
    return _hkdf.deriveKey(
      secretKey: shared,
      nonce: utf8.encode('$_label|$ordered'),
    );
  }

  static List<int> _input(String from, String to, String id, String body) =>
      utf8.encode(jsonEncode([_label, from, to, id, body]));

  static Future<String> tag({
    required SimpleKeyPair mine,
    required String theirPublicKey,
    required String from,
    required String to,
    required String id,
    required String body,
  }) async {
    final mac = await _hmac.calculateMac(
      _input(from, to, id, body),
      secretKey: await _pairKey(mine, theirPublicKey),
    );
    return base64Encode(mac.bytes);
  }

  static Future<bool> verify({
    required SimpleKeyPair mine,
    required String theirPublicKey,
    required String from,
    required String to,
    required String id,
    required String body,
    required String tag,
  }) async {
    try {
      final expected = await MailAuth.tag(
        mine: mine,
        theirPublicKey: theirPublicKey,
        from: from,
        to: to,
        id: id,
        body: body,
      );
      final a = base64Decode(expected), b = base64Decode(tag);
      if (a.length != b.length) return false;
      var diff = 0;
      for (var i = 0; i < a.length; i++) {
        diff |= a[i] ^ b[i];
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }
}

/// Finding a server on the local network, whatever its address today.
///
/// A phone broadcasts a query on [port]; servers answer it directly. The
/// answer is only a hint — the handshake decides whether the phone reached
/// the right server — so it needs no signature.
class Discovery {
  Discovery._();

  static const int port = 47801;
  static final _query = utf8.encode('BSPQ1');
  static final _answer = utf8.encode('BSPA1');

  /// 8 bytes naming one server, so others need not answer; omitted to ask
  /// every server on the network.
  static List<int> serverTag(String serverKey) =>
      sha256(base64Decode(serverKey)).sublist(0, 8);

  static Uint8List query({String? serverKey}) => Uint8List.fromList([
    ..._query,
    if (serverKey != null) ...serverTag(serverKey),
  ]);

  /// Whether a query is for the server with [serverKey].
  static bool isQueryFor(List<int> packet, String serverKey) {
    if (packet.length < _query.length) return false;
    for (var i = 0; i < _query.length; i++) {
      if (packet[i] != _query[i]) return false;
    }
    if (packet.length == _query.length) return true;
    if (packet.length != _query.length + 8) return false;
    final tag = serverTag(serverKey);
    for (var i = 0; i < 8; i++) {
      if (packet[_query.length + i] != tag[i]) return false;
    }
    return true;
  }

  static Uint8List answer({
    required String serverKey,
    required String name,
    required int port,
  }) => Uint8List.fromList([
    ..._answer,
    ...utf8.encode(jsonEncode({'k': serverKey, 'n': name, 'p': port})),
  ]);

  static ({String serverKey, String name, int port})? readAnswer(
    List<int> packet,
  ) {
    if (packet.length < _answer.length || packet.length > 2048) return null;
    for (var i = 0; i < _answer.length; i++) {
      if (packet[i] != _answer[i]) return null;
    }
    try {
      final json =
          jsonDecode(utf8.decode(packet.sublist(_answer.length)))
              as Map<String, dynamic>;
      final key = json['k'] as String;
      if (base64Decode(key).length != 32) return null;
      final p = json['p'] as int;
      if (p <= 0 || p > 65535) return null;
      return (serverKey: key, name: json['n'] as String? ?? '', port: p);
    } catch (_) {
      return null;
    }
  }
}

/// Where a server might be. Written as `host:port`, `[v6]:port`, or a full
/// `ws://` / `wss://` URL for a tunnel or reverse proxy.
class ServerAddress {
  ServerAddress._(this.text, this.uri);

  static const String path = '/bsp';
  static const int defaultPort = 47800;

  final String text;
  final Uri uri;

  String get host => uri.host;

  static ServerAddress? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text.length > 300) return null;
    try {
      if (text.startsWith('ws://') || text.startsWith('wss://')) {
        final uri = Uri.parse(text);
        if (uri.host.isEmpty) return null;
        return ServerAddress._(
          text,
          uri.path.isEmpty ? uri.replace(path: path) : uri,
        );
      }
      String host;
      int port = defaultPort;
      if (text.startsWith('[')) {
        final end = text.indexOf(']');
        if (end < 0) return null;
        host = text.substring(1, end);
        final rest = text.substring(end + 1);
        if (rest.startsWith(':')) port = int.parse(rest.substring(1));
      } else {
        final parts = text.split(':');
        if (parts.length > 2) {
          // A bare IPv6 address.
          host = text;
        } else {
          host = parts[0];
          if (parts.length == 2) port = int.parse(parts[1]);
        }
      }
      if (host.isEmpty || port <= 0 || port > 65535) return null;
      return ServerAddress._(
        text,
        Uri(scheme: 'ws', host: host, port: port, path: path),
      );
    } catch (_) {
      return null;
    }
  }

  static String of(InternetAddress address, int port) =>
      address.type == InternetAddressType.IPv6
      ? '[${address.address}]:$port'
      : '${address.address}:$port';

  @override
  String toString() => text;
}
