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

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/backend.dart';
import '../crypto_service.dart';
import '../local_db.dart';
import '../media/media_store.dart';
import '../server/server_session.dart';

/// One place to chat: ByteChat cloud, or one self-hosted server. Each has
/// its own identity, contacts, chats and pictures; nothing crosses between
/// them.
@immutable
class Space {
  const Space({required this.id, required this.kind, required this.label});

  factory Space.fromJson(Map<String, dynamic> json) => Space(
    id: json['id'] as String,
    kind: BackendMode.values.byName(json['kind'] as String),
    label: json['label'] as String? ?? '',
  );

  /// The first space keeps the storage names the app used before there
  /// were spaces, so an existing install loses nothing.
  static const String firstId = 'main';

  final String id;
  final BackendMode kind;
  final String label;

  bool get isFirst => id == firstId;
  bool get isCloud => kind == BackendMode.cloud;

  String get dbFile =>
      isFirst ? LocalDb.defaultFileName : 'bytechat-$id.enc.db';

  /// The identity key. ByteChat cloud always uses the phone's original
  /// key: it is the one the cloud account published, and every cloud
  /// contact pinned it. A cloud space given a key of its own — as one added
  /// after a server space once was — looked like a stranger to all of them,
  /// over the network and over radio alike. Server spaces after the first
  /// get keys of their own, so servers cannot link them.
  String get keyEntry => isFirst || isCloud
      ? CryptoService.defaultKeyEntry
      : 'x25519_private_key_$id';
  String get mediaFolder => isFirst ? 'media' : 'media-$id';
  String get prefsScope => isFirst ? '' : 'space.$id.';

  /// Its name: what the owner called it, else the server's own name (set
  /// on joining), else what it is.
  String get title =>
      label.isNotEmpty ? label : (isCloud ? 'ByteChat cloud' : 'new server');

  Space copyWith({String? label}) =>
      Space(id: id, kind: kind, label: label ?? this.label);

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'label': label,
  };
}

/// Every space on this phone, and the one in use.
class Spaces extends ChangeNotifier {
  Spaces._(this._list, this._activeId);

  static const String _listKey = 'spaces';
  static const String _activeKey = 'active_space';

  final List<Space> _list;
  String? _activeId;

  List<Space> get all => List.unmodifiable(_list);
  Space? get active =>
      _list.where((s) => s.id == _activeId).firstOrNull ?? _list.firstOrNull;
  BackendMode? get mode => active?.kind;
  bool get hasCloud => _list.any((s) => s.isCloud);

  /// Spaces with something new, shown as a dot on the switcher.
  final Set<String> _unseen = {};
  bool unseen(String id) => _unseen.contains(id);

  void markUnseen(String id) {
    if (id == active?.id || !_unseen.add(id)) return;
    notifyListeners();
  }

  static Future<Spaces> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_listKey);
    final list = <Space>[];
    if (raw != null) {
      try {
        for (final s in jsonDecode(raw) as List) {
          list.add(Space.fromJson(Map<String, dynamic>.from(s as Map)));
        }
      } catch (_) {}
    }
    if (list.isEmpty) {
      // Before spaces, the app had one mode; that becomes the first space.
      final mode = await BackendMode.saved();
      if (mode != null) {
        list.add(Space(id: Space.firstId, kind: mode, label: ''));
      }
    }
    // Server spaces from before they were named after their server.
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      if (s.isCloud || s.label.isNotEmpty) continue;
      final saved = await ServerSession.savedFor(s.prefsScope);
      if (saved != null) list[i] = s.copyWith(label: saved.server.name);
    }
    final spaces = Spaces._(list, prefs.getString(_activeKey));
    await spaces._save();
    return spaces;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _listKey,
      jsonEncode([for (final s in _list) s.toJson()]),
    );
    final active = this.active;
    if (active == null) {
      await prefs.remove(_activeKey);
    } else {
      await prefs.setString(_activeKey, active.id);
    }
    await BackendMode.save(active?.kind);
  }

  /// Adds a space and switches to it. One cloud space at most: the cloud
  /// is one service.
  Future<Space> add(BackendMode kind, {String label = ''}) async {
    if (kind == BackendMode.cloud) {
      final existing = _list.where((s) => s.isCloud).firstOrNull;
      if (existing != null) {
        await activate(existing.id);
        return existing;
      }
    }
    final random = Random.secure();
    final id = _list.isEmpty
        ? Space.firstId
        : List.generate(8, (_) => random.nextInt(16).toRadixString(16)).join();
    final space = Space(id: id, kind: kind, label: label);
    _list.add(space);
    _activeId = id;
    _unseen.remove(id);
    await _save();
    notifyListeners();
    return space;
  }

  Future<void> activate(String id) async {
    if (_activeId == id && active?.id == id) return;
    if (!_list.any((s) => s.id == id)) return;
    _activeId = id;
    _unseen.remove(id);
    await _save();
    notifyListeners();
  }

  Future<void> rename(String id, String label) async {
    final i = _list.indexWhere((s) => s.id == id);
    if (i < 0) return;
    _list[i] = _list[i].copyWith(label: label.trim());
    await _save();
    notifyListeners();
  }

  /// Removes a space and everything of it on this phone: chats, pictures,
  /// identity and settings. Accounts elsewhere are not touched.
  Future<void> remove(String id, {bool wipe = true}) async {
    final space = _list.where((s) => s.id == id).firstOrNull;
    if (space == null) return;
    _list.remove(space);
    _unseen.remove(id);
    if (_activeId == id) _activeId = _list.firstOrNull?.id;
    await _save();
    notifyListeners();
    if (wipe) await _wipe(space);
  }

  static Future<void> _wipe(Space space) async {
    try {
      await LocalDb.deleteFile(space.dbFile);
    } catch (_) {}
    try {
      await MediaStore.deleteFolder(space.mediaFolder);
    } catch (_) {}
    // The original identity (first space, cloud) is the cloud account's;
    // it is kept, as the cloud account is.
    if (space.keyEntry != CryptoService.defaultKeyEntry) {
      try {
        await CryptoService.deleteIdentity(space.keyEntry);
      } catch (_) {}
    }
    if (!space.isFirst) {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith(space.prefsScope)) await prefs.remove(key);
      }
    }
  }
}
