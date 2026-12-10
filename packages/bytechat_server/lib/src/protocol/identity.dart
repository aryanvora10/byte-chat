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

import 'package:cryptography/dart.dart';

/// Hex, lowercase.
String hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List sha256(List<int> data) =>
    Uint8List.fromList(const DartSha256().hashSync(data).bytes);

/// Who someone is on a self-hosted server: a uid that *is* their key.
///
/// The uid is a hash of the identity public key, so a server cannot hand
/// out one person's uid with another person's key: anyone can check the
/// pair with [matches]. Same length and alphabet as a Firebase uid, so the
/// rest of the app treats both alike.
class SelfUid {
  SelfUid._();

  static const String _label = 'bytechat/uid/v1|';

  static String of(String publicKeyBase64) {
    final digest = sha256([
      ...utf8.encode(_label),
      ...base64Decode(publicKeyBase64),
    ]);
    return 'k${hexOf(digest).substring(0, 27)}';
  }

  static bool matches(String uid, String publicKeyBase64) {
    try {
      return of(publicKeyBase64) == uid;
    } catch (_) {
      return false;
    }
  }

  static bool looksLike(String uid) => RegExp(r'^k[0-9a-f]{27}$').hasMatch(uid);
}

/// A short, readable fingerprint of a server's key, for people to compare.
String serverFingerprint(String serverKeyBase64) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final digest = sha256(base64Decode(serverKeyBase64));
  final out = StringBuffer();
  var bits = 0, value = 0, count = 0;
  for (final byte in digest) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5 && count < 16) {
      bits -= 5;
      out.write(alphabet[(value >> bits) & 31]);
      count++;
      if (count % 4 == 0 && count < 16) out.write('-');
    }
    if (count >= 16) break;
  }
  return out.toString();
}

/// Everything a phone needs to join a server, as one string or QR code.
///
/// The key is what matters: it is how the phone knows it reached *this*
/// server, whatever address it reached it at. Addresses are only places to
/// try first, and the invite only says the owner let you in.
class ServerLinkCode {
  const ServerLinkCode({
    required this.serverKey,
    required this.name,
    this.addresses = const [],
    this.invite,
  });

  static const String prefix = 'bcs1.';

  final String serverKey;
  final String name;
  final List<String> addresses;
  final String? invite;

  String get fingerprint => serverFingerprint(serverKey);

  String encode() {
    final json = jsonEncode({
      'k': serverKey,
      'n': name,
      'a': addresses,
      if (invite != null) 'i': invite,
    });
    return prefix + base64Url.encode(utf8.encode(json)).replaceAll('=', '');
  }

  /// Reads a code pasted from anywhere: tolerates whitespace, line breaks
  /// and a `bytechat://server/` wrapper.
  static ServerLinkCode? parse(String raw) {
    var text = raw.replaceAll(RegExp(r'\s'), '');
    final at = text.indexOf(prefix);
    if (at < 0) return null;
    text = text.substring(at + prefix.length);
    try {
      final padded = text.padRight((text.length + 3) ~/ 4 * 4, '=');
      final json =
          jsonDecode(utf8.decode(base64Url.decode(padded)))
              as Map<String, dynamic>;
      final key = json['k'] as String;
      if (base64Decode(key).length != 32) return null;
      final addresses = [
        for (final a in (json['a'] as List? ?? const []))
          if (a is String && a.length < 300) a,
      ];
      return ServerLinkCode(
        serverKey: key,
        name: (json['n'] as String? ?? 'server').trim(),
        addresses: addresses.take(32).toList(),
        invite: json['i'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}
