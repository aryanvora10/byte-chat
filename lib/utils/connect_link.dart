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

import 'package:flutter/foundation.dart';

import 'helpers.dart';

/// What a ByteChat QR code says: a connect code, plus the key behind it.
///
///     bytechat:connect?v=1&u=<handle>&p=<pin>&k=<public key, base64url>
///
/// The handle and PIN do what typing them does. The key is what makes
/// scanning better than typing: it comes straight off the other person's
/// screen, so it can be checked against the key the server hands out for
/// that account. A server — or anyone in the middle — substituting its own
/// key is exactly what a mismatch would look like.
class ConnectLink {
  const ConnectLink({
    required this.username,
    required this.pin,
    required this.publicKey,
  });

  static const String scheme = 'bytechat';
  static const String _path = 'connect';
  static const String _version = '1';

  final String username;
  final String pin;

  /// Standard base64, as stored everywhere else in the app.
  final String publicKey;

  String encode() {
    final key = base64Url.encode(base64Decode(publicKey)).replaceAll('=', '');
    return '$scheme:$_path?v=$_version&u=$username&p=$pin&k=$key';
  }

  /// Null for anything that is not a well-formed ByteChat code.
  static ConnectLink? parse(String? raw) {
    if (raw == null) return null;
    final Uri uri;
    try {
      uri = Uri.parse(raw.trim());
    } catch (_) {
      return null;
    }
    if (uri.scheme != scheme || uri.path != _path) return null;
    final q = uri.queryParameters;
    if (q['v'] != _version) return null;

    final username = Username.normalize(q['u'] ?? '');
    if (Username.validate(username) != null) return null;
    final pin = q['p'] ?? '';
    if (!ConnectPin.isValid(pin)) return null;

    final List<int> key;
    try {
      key = base64Url.decode(base64Url.normalize(q['k'] ?? ''));
    } catch (_) {
      return null;
    }
    // An X25519 public key, and nothing else, is 32 bytes.
    if (key.length != 32) return null;

    return ConnectLink(
      username: username,
      pin: pin,
      publicKey: base64Encode(key),
    );
  }
}

/// What a scanned key means for the contact it belongs to.
enum QrTrust {
  /// It is the key we have, or would pin: mark it verified.
  verify,

  /// It is the new key a contact recently switched to — a reinstall, most
  /// likely. Seeing it on their own screen in person settles it.
  acceptChange,

  /// It is not the key the account publishes, or not the one we hold.
  mismatch,
}

class QrTrustRule {
  QrTrustRule._();

  /// Decides what a scanned key may do.
  ///
  /// Compared as bytes, so two encodings of one key can never disagree.
  static QrTrust decide({
    required String scanned,
    required String? pinned,
    required String? conflicting,
    required String? published,
  }) {
    final mine = _bytes(scanned);
    if (mine == null) return QrTrust.mismatch;

    // Someone we already know: what we hold is the reference, whatever the
    // server says now.
    if (_bytes(pinned) case final held?) {
      if (listEquals(mine, held)) return QrTrust.verify;
      final changed = _bytes(conflicting);
      if (changed != null && listEquals(mine, changed)) {
        return QrTrust.acceptChange;
      }
      return QrTrust.mismatch;
    }

    // Someone new. If the account publishes a key it must be this one; if
    // it publishes none, the code in front of us is the better source.
    final server = _bytes(published);
    if (server == null) return QrTrust.verify;
    return listEquals(mine, server) ? QrTrust.verify : QrTrust.mismatch;
  }

  static List<int>? _bytes(String? key) {
    if (key == null || key.isEmpty) return null;
    try {
      final bytes = base64Decode(key);
      return bytes.length == 32 ? bytes : null;
    } catch (_) {
      return null;
    }
  }
}
