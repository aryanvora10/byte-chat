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

import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/attachment.dart';
import 'media_cipher.dart';

/// Pictures on disk, always encrypted. See [MediaCipher] for the format.
///
/// A complete picture is `<message id>`; one still arriving is
/// `<message id>.part`, which only ever grows by verified chunks in order.
class MediaStore {
  MediaStore._(this._dir);

  /// A store over [dir], for tests.
  @visibleForTesting
  MediaStore.at(Directory dir) : _dir = dir;

  final Directory _dir;

  static final Map<String, Future<MediaStore>> _opening = {};

  /// The folder of the space in use. Each space has its own: a sweep in one
  /// space deletes whatever its own database does not mention, and must
  /// never reach another space's pictures.
  static String folder = 'media';

  /// The store of the space in use, like the database it belongs to.
  static Future<MediaStore> get instance =>
      _opening.putIfAbsent(folder, () => _open(folder));

  /// Removes a space's pictures from the phone.
  static Future<void> deleteFolder(String name) async {
    _opening.remove(name);
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, name));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  static Future<MediaStore> _open(String name) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, name));
    await dir.create(recursive: true);
    return MediaStore._(dir);
  }

  /// Decrypted pictures, kept so scrolling past one does not decrypt it again.
  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  int _cached = 0;
  static const int _cacheBudget = 48 * 1024 * 1024;

  File _done(String id) => File(p.join(_dir.path, id));
  File _part(String id) => File(p.join(_dir.path, '$id.part'));

  /// Ids are generated as UUIDs here and on the other phone, and arrive from
  /// it inside messages. Anything else must never become a path.
  static bool _safe(String id) => RegExp(r'^[A-Za-z0-9-]{8,128}$').hasMatch(id);

  /// Encrypts a picture of our own and keeps it. Returns the key.
  Future<String> keepOwn(String id, Uint8List plain) async {
    if (!_safe(id)) throw ArgumentError('bad media id');
    final key = MediaCipher.newKey();
    final chunks = await Isolate.run(
      () => MediaCipher.encrypt(id: id, key: key, plain: plain),
    );
    final temp = File('${_done(id).path}.tmp');
    final sink = temp.openWrite();
    for (final chunk in chunks) {
      sink.add(chunk);
    }
    await sink.close();
    await temp.rename(_done(id).path);
    _remember(id, plain);
    return key;
  }

  /// Chunk [index] exactly as stored, for sending.
  Future<Uint8List?> readChunk(
    String id,
    Attachment attachment,
    int index,
  ) async {
    if (!_safe(id) || index < 0 || index >= attachment.chunks) return null;
    final file = _done(id);
    if (!await file.exists()) return null;
    final handle = await file.open();
    try {
      await handle.setPosition(index * MediaCipher.stride);
      final length = MediaCipher.chunkLength(attachment, index);
      final bytes = await handle.read(length);
      return bytes.length == length ? bytes : null;
    } finally {
      await handle.close();
    }
  }

  /// Where to resume an arriving picture: the database's count of chunks
  /// held, with the partial file cut back to match. A crash between writing
  /// a chunk and recording it otherwise leaves the two disagreeing.
  Future<int> resumeFrom(String id, int recorded) async {
    if (!_safe(id)) return 0;
    final part = _part(id);
    if (!await part.exists()) return 0;
    final want = recorded * MediaCipher.stride;
    final have = await part.length();
    if (have < want) {
      // Less on disk than recorded: start again rather than trust either.
      await part.delete();
      return 0;
    }
    if (have > want) {
      final handle = await part.open(mode: FileMode.append);
      await handle.truncate(want);
      await handle.close();
    }
    return recorded;
  }

  /// Adds chunk [index] of an arriving picture, if it is genuinely that
  /// chunk. Returns false for anything forged, damaged, or out of turn.
  ///
  /// [cipherId] is the id the sender encrypted under, when it differs from
  /// the name kept here — a contact's profile picture is filed under their
  /// account but was sealed under the picture's own id.
  Future<bool> addChunk(
    String id,
    Attachment attachment,
    int index,
    Uint8List chunk, {
    String? cipherId,
  }) async {
    if (!_safe(id) || index < 0 || index >= attachment.chunks) return false;
    if (chunk.length != MediaCipher.chunkLength(attachment, index)) {
      return false;
    }
    final clear = await MediaCipher.decryptChunk(
      id: cipherId ?? id,
      key: attachment.key,
      index: index,
      count: attachment.chunks,
      chunk: chunk,
    );
    if (clear == null) return false;

    final part = _part(id);
    final expected = index * MediaCipher.stride;
    final have = await part.exists() ? await part.length() : 0;
    if (have != expected) return false;
    await part.writeAsBytes(chunk, mode: FileMode.append, flush: true);

    if (index == attachment.chunks - 1) {
      await part.rename(_done(id).path);
    }
    return true;
  }

  /// The picture, decrypted, or null if it is not all here or not intact.
  Future<Uint8List?> load(
    String id,
    Attachment attachment, {
    String? cipherId,
  }) async {
    final hit = _cache.remove(id);
    if (hit != null) {
      _cache[id] = hit;
      return hit;
    }
    if (!_safe(id)) return null;
    final file = _done(id);
    if (!await file.exists()) return null;
    final stored = await file.readAsBytes();
    final sealedAs = cipherId ?? id;
    final plain = await Isolate.run(
      () => MediaCipher.decryptAll(
        id: sealedAs,
        attachment: attachment,
        stored: stored,
      ),
    );
    if (plain != null) _remember(id, plain);
    return plain;
  }

  void _remember(String id, Uint8List plain) {
    if (plain.length > _cacheBudget ~/ 4) return;
    _cache.remove(id);
    _cache[id] = plain;
    _cached += plain.length;
    while (_cached > _cacheBudget && _cache.isNotEmpty) {
      final oldest = _cache.keys.first;
      _cached -= _cache.remove(oldest)!.length;
    }
  }

  /// Deletes every file not belonging to a message in [keep].
  ///
  /// The one place files are removed. Deleting a message, clearing a chat,
  /// removing a contact and a deletion arriving from the other phone all
  /// reach the disk through here, so none of them can leave a file behind.
  ///
  /// Files touched in the last couple of minutes are left alone. A picture
  /// is encrypted to disk before its message is written to the database, and
  /// a sweep landing in between would otherwise delete it as an orphan.
  Future<void> sweep(Set<String> keep) async {
    final settled = DateTime.now().subtract(const Duration(minutes: 2));
    await for (final entity in _dir.list()) {
      if (entity is! File) continue;
      try {
        if ((await entity.lastModified()).isAfter(settled)) continue;
      } catch (_) {
        continue;
      }
      final name = p.basename(entity.path);
      final id = name.endsWith('.part')
          ? name.substring(0, name.length - 5)
          : name.endsWith('.tmp')
          ? null
          : name;
      if (id != null && keep.contains(id)) continue;
      final cachedId = id ?? name;
      final dropped = _cache.remove(cachedId);
      if (dropped != null) _cached -= dropped.length;
      try {
        await entity.delete();
      } catch (_) {}
    }
  }
}
