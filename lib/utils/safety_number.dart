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

import 'package:cryptography/cryptography.dart';

class SafetyNumber {
  const SafetyNumber._({required this.digits, required this.seed});

  final List<String> digits;

  final String seed;

  static final Sha256 _sha256 = Sha256();

  static Future<SafetyNumber?> between({
    required String? myPublicKey,
    required String? theirPublicKey,
  }) async {
    if (myPublicKey == null || myPublicKey.isEmpty) return null;
    if (theirPublicKey == null || theirPublicKey.isEmpty) return null;

    final List<int> mine;
    final List<int> theirs;
    try {
      mine = base64Decode(myPublicKey);
      theirs = base64Decode(theirPublicKey);
    } on FormatException {
      return null;
    }

    final first = _lessThan(mine, theirs) ? mine : theirs;
    final second = identical(first, mine) ? theirs : mine;

    final digest = await _sha256.hash([
      ...utf8.encode('bytechat/safety/v1'),
      ...first,
      ...second,
    ]);
    final bytes = digest.bytes;

    final groups = <String>[];
    for (var i = 0; i < 8; i++) {
      final offset = i * 4;
      final value =
          (bytes[offset] << 24) |
          (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      groups.add((value.abs() % 100000).toString().padLeft(5, '0'));
    }

    final seed = bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    return SafetyNumber._(digits: groups, seed: seed);
  }

  static bool _lessThan(List<int> a, List<int> b) {
    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      if (a[i] != b[i]) return a[i] < b[i];
    }
    return a.length < b.length;
  }
}
