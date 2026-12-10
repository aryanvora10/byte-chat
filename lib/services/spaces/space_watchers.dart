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

import 'dart:async';

import 'package:bytechat_server/client.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../crypto_service.dart';
import '../notification_service.dart';
import '../server/server_session.dart';
import 'spaces.dart';

/// Keeps an ear on every joined server whose space is not open.
///
/// Each watcher is a bare connection under that space's identity: it reads
/// nothing and acknowledges nothing, so mail stays sealed on the server
/// until its space is opened. It only says that something arrived — a
/// notification and a dot on the space — which is what being the
/// notification server means for a space in the background.
///
/// ByteChat cloud has no watcher: Firebase runs only while its space is
/// open.
class SpaceWatchers {
  SpaceWatchers(this.spaces) {
    spaces.addListener(_sync);
    _sync();
  }

  final Spaces spaces;
  final Map<String, _Watcher> _watchers = {};

  Future<void> _sync() async {
    final wanted = {
      for (final s in spaces.all)
        if (!s.isCloud && s.id != spaces.active?.id) s.id: s,
    };
    for (final id in _watchers.keys.toList()) {
      if (!wanted.containsKey(id)) await _watchers.remove(id)?.stop();
    }
    for (final space in wanted.values) {
      if (_watchers.containsKey(space.id)) continue;
      final saved = await ServerSession.savedFor(space.prefsScope);
      if (saved == null || !saved.member) continue;
      // The space may have been opened while that was read.
      if (space.id == spaces.active?.id || _watchers.containsKey(space.id)) {
        continue;
      }
      final watcher = _Watcher(space, saved.server, spaces);
      _watchers[space.id] = watcher;
      unawaited(watcher.start());
    }
  }

  Future<void> dispose() async {
    spaces.removeListener(_sync);
    for (final w in _watchers.values) {
      await w.stop();
    }
    _watchers.clear();
  }
}

class _Watcher {
  _Watcher(this.space, this.server, this.spaces);

  final Space space;
  final SavedServer server;
  final Spaces spaces;
  ServerClient? _client;
  StreamSubscription<Map<String, dynamic>>? _events;
  StreamSubscription<LinkState>? _states;
  Set<String> _told = {};
  Timer? _batch;
  int _fresh = 0;

  String get _toldKey => '${space.prefsScope}watcher_told';

  Future<void> start() async {
    final prefs = await SharedPreferences.getInstance();
    _told = (prefs.getStringList(_toldKey) ?? const []).toSet();
    final crypto = CryptoService(keyEntry: space.keyEntry);
    final client = ServerClient(
      identity: await crypto.keyPair(),
      serverKey: server.serverKey,
      addresses: server.addresses,
      onAddresses: (list) =>
          ServerSession.saveAddressesFor(space.prefsScope, list),
    );
    _client = client;
    _states = client.states.listen((state) {
      if (state == LinkState.online) {
        client.call('hello').catchError((Object _) => <String, dynamic>{});
      }
    });
    _events = client.events.listen(_onEvent);
    await client.start();
  }

  void _onEvent(Map<String, dynamic> event) {
    if (event['ev'] != 'mail') return;
    final id = event['id'];
    if (id is! String || !_told.add(id)) return;
    _fresh++;
    // Mail arrives in a burst on connecting; one notification for it.
    _batch?.cancel();
    _batch = Timer(const Duration(seconds: 2), _tell);
  }

  Future<void> _tell() async {
    final count = _fresh;
    _fresh = 0;
    if (count == 0) return;
    spaces.markUnseen(space.id);
    await NotificationService.showSpaceNews(
      spaceId: space.id,
      name: space.label.isEmpty ? server.name : space.title,
      count: count,
    );
    final prefs = await SharedPreferences.getInstance();
    final keep = _told.toList();
    await prefs.setStringList(
      _toldKey,
      keep.length > 500 ? keep.sublist(keep.length - 500) : keep,
    );
  }

  Future<void> stop() async {
    _batch?.cancel();
    await _events?.cancel();
    await _states?.cancel();
    try {
      await _client?.dispose();
    } catch (e) {
      debugPrint('Watcher for ${space.id} did not stop cleanly: $e');
    }
    _client = null;
  }
}
