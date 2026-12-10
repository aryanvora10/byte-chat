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
import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/server_config.dart';

class PushApi {
  PushApi._();

  /// Short on purpose. This sits behind message delivery, and a phone with
  /// no route to the internet should cost a moment, not ten seconds.
  static const Duration _timeout = Duration(seconds: 4);

  /// How long to stop calling after the server has repeatedly failed to
  /// answer.
  ///
  /// Without this, a server that is down or a phone on a network with no way
  /// out pays the timeout again on every single send. Push is an
  /// optimisation; nothing here is worth slowing the app down for.
  static const Duration _backoff = Duration(minutes: 2);
  static const int _failuresBeforeBackoff = 3;

  static int _failures = 0;
  static DateTime? _mutedUntil;

  static bool get _muted {
    final until = _mutedUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _mutedUntil = null;
    _failures = 0;
    return false;
  }

  static void _noteFailure() {
    if (++_failures < _failuresBeforeBackoff) return;
    _mutedUntil = DateTime.now().add(_backoff);
    debugPrint(
      'Push server unreachable; pausing calls for ${_backoff.inMinutes}m',
    );
  }

  static Future<String?> _idToken({bool forceRefresh = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    try {
      return await user.getIdToken(forceRefresh);
    } catch (_) {
      return null;
    }
  }

  static String get _platform {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    return 'other';
  }

  static Future<Map<String, dynamic>?> _post(
    String path,
    Map<String, dynamic> body, {
    bool retryOnUnauthorised = true,
  }) async {
    if (!ServerConfig.hasPushServer || _muted) return null;

    final token = await _idToken(forceRefresh: !retryOnUnauthorised);
    if (token == null) return null;

    try {
      final response = await http
          .post(
            ServerConfig.endpoint(path),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(_timeout);

      if (response.statusCode == 401 && retryOnUnauthorised) {
        return _post(path, body, retryOnUnauthorised: false);
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        _failures = 0;
        if (response.body.isEmpty) return const {};
        final decoded = jsonDecode(response.body);
        return decoded is Map<String, dynamic> ? decoded : const {};
      }

      // 5xx is the server being broken rather than us being wrong, so it
      // counts towards backing off; a 4xx is worth reporting every time.
      if (response.statusCode >= 500) _noteFailure();
      debugPrint('Push server $path -> ${response.statusCode}');
      return null;
    } catch (e) {
      _noteFailure();
      debugPrint('Push server $path unreachable: $e');
      return null;
    }
  }

  static Future<void> registerDevice(String fcmToken) async {
    if (fcmToken.isEmpty) return;
    await _post('/v1/devices/register', {
      'token': fcmToken,
      'platform': _platform,
    });
  }

  static Future<void> unregisterDevice({String? fcmToken}) async {
    await _post('/v1/devices/unregister', {
      if (fcmToken != null && fcmToken.isNotEmpty) 'token': fcmToken,
    });
  }

  static Future<String?> notifyWaiting({
    required String peerUid,
    int pendingCount = 1,
  }) async {
    final result = await _post('/v1/notify/waiting', {
      'peerUid': peerUid,
      'pendingCount': pendingCount,
    });
    return result?['skipped'] as String?;
  }

  static Future<void> announceOnline() async {
    await _post('/v1/presence/online', const {});
  }
}
