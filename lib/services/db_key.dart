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

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class DbKey {
  DbKey._();

  static const String _entry = 'sqlcipher_db_key';
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static String? _cached;

  static Future<String> read() async {
    final cached = _cached;
    if (cached != null) return cached;

    final stored = await _storage.read(key: _entry);
    if (stored != null && stored.isNotEmpty) {
      _cached = stored;
      return stored;
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final key = base64Encode(bytes);
    await _storage.write(key: _entry, value: key);
    _cached = key;
    return key;
  }

  static Future<void> reset() async {
    _cached = null;
    await _storage.delete(key: _entry);
  }
}
