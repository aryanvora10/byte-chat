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
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../protocol/handshake.dart';
import 'models.dart';

/// Everything the server keeps, on disk or (for tests) in memory.
///
/// Plain JSON files written atomically: a temporary file, then a rename.
/// The identity key is in its own file, readable only by its owner. Mail
/// is sealed end to end, so nothing here can be read by whoever gets the
/// disk except who is a member and when they were last seen.
class ServerStore {
  ServerStore._(this.directory);

  /// Nothing written anywhere.
  factory ServerStore.memory() => ServerStore._(null);

  static Future<ServerStore> open(String path) async {
    final store = ServerStore._(Directory(path));
    await store._load();
    return store;
  }

  final Directory? directory;

  late SimpleKeyPair identity;
  late String publicKey;
  ServerConfig config = ServerConfig();
  final Map<String, Member> members = {};
  final Map<String, Invite> invites = {};
  final Map<String, List<Mail>> mail = {};

  /// Addresses last known to work, kept so a restart can say where it was.
  List<String> lastAddresses = [];

  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await _load();
  }

  Future<void> _load() async {
    _loaded = true;
    final dir = directory;
    if (dir == null) {
      identity = await Bsp.newKeyPair();
      publicKey = base64Encode(await Bsp.publicOf(identity));
      return;
    }
    await dir.create(recursive: true);

    final keyFile = File('${dir.path}/identity.json');
    if (await keyFile.exists()) {
      final json = jsonDecode(await keyFile.readAsString()) as Map;
      identity = await X25519().newKeyPairFromSeed(
        base64Decode(json['seed'] as String),
      );
    } else {
      identity = await Bsp.newKeyPair();
      final seed = await identity.extractPrivateKeyBytes();
      await _write(keyFile, {'seed': base64Encode(seed)});
      await _ownerOnly(keyFile);
    }
    publicKey = base64Encode(await Bsp.publicOf(identity));

    final configJson = await _read('config.json');
    if (configJson is Map<String, dynamic>) {
      config = ServerConfig.fromJson(configJson);
    }
    final membersJson = await _read('members.json');
    if (membersJson is List) {
      for (final m in membersJson) {
        final member = Member.fromJson(Map<String, dynamic>.from(m as Map));
        members[member.uid] = member;
      }
    }
    final invitesJson = await _read('invites.json');
    if (invitesJson is List) {
      for (final i in invitesJson) {
        final invite = Invite.fromJson(Map<String, dynamic>.from(i as Map));
        invites[invite.code] = invite;
      }
    }
    final addresses = await _read('addresses.json');
    if (addresses is List) lastAddresses = addresses.cast<String>();

    final mailDir = Directory('${dir.path}/mail');
    if (await mailDir.exists()) {
      await for (final entity in mailDir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final list = jsonDecode(await entity.readAsString()) as List;
          final items = [
            for (final m in list) Mail.fromJson(Map<String, dynamic>.from(m)),
          ];
          if (items.isNotEmpty) mail[items.first.to] = items;
        } catch (_) {}
      }
    }
  }

  Future<Object?> _read(String name) async {
    final file = File('${directory!.path}/$name');
    if (!await file.exists()) return null;
    try {
      return jsonDecode(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(File file, Object json) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(file.path);
  }

  static Future<void> _ownerOnly(File file) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }

  final Set<String> _dirty = {};
  Timer? _flush;
  Future<void> _pending = Future.value();

  void markConfig() => _mark('config');
  void markMembers() => _mark('members');
  void markInvites() => _mark('invites');
  void markAddresses() => _mark('addresses');
  void markMail(String uid) => _mark('mail:$uid');

  void _mark(String what) {
    if (directory == null) return;
    _dirty.add(what);
    _flush ??= Timer(const Duration(milliseconds: 200), () {
      _flush = null;
      _pending = _pending.then((_) => _save());
    });
  }

  /// Writes everything changed, now.
  Future<void> flush() async {
    _flush?.cancel();
    _flush = null;
    _pending = _pending.then((_) => _save());
    await _pending;
  }

  Future<void> _save() async {
    final dir = directory;
    if (dir == null) return;
    final dirty = _dirty.toList();
    _dirty.clear();
    for (final what in dirty) {
      try {
        switch (what) {
          case 'config':
            await _write(File('${dir.path}/config.json'), config.toJson());
          case 'members':
            await _write(File('${dir.path}/members.json'), [
              for (final m in members.values) m.toJson(),
            ]);
          case 'invites':
            await _write(File('${dir.path}/invites.json'), [
              for (final i in invites.values) i.toJson(),
            ]);
          case 'addresses':
            await _write(File('${dir.path}/addresses.json'), lastAddresses);
          default:
            final uid = what.substring('mail:'.length);
            final mailDir = Directory('${dir.path}/mail');
            await mailDir.create(recursive: true);
            final file = File('${mailDir.path}/$uid.json');
            final items = mail[uid] ?? const [];
            if (items.isEmpty) {
              if (await file.exists()) await file.delete();
            } else {
              await _write(file, [for (final m in items) m.toJson()]);
            }
        }
      } catch (_) {
        _dirty.add(what);
      }
    }
  }
}
