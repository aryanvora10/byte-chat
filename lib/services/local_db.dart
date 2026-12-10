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
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../models/attachment.dart';
import '../models/contact.dart';
import '../models/message.dart';
import 'db_key.dart';

class LocalDb {
  /// [fileName] is per space; the first space keeps the original file.
  LocalDb({this.fileName = defaultFileName});

  static const _legacyPlainFileName = 'p2p_chat.db';
  static const _legacyEncFileName = 'p2p_chat.enc.db';
  static const String defaultFileName = 'bytechat.enc.db';
  final String fileName;

  /// Removes a space's database from the phone.
  static Future<void> deleteFile(String fileName) async {
    final dir = await getDatabasesPath();
    await deleteDatabase(p.join(dir, fileName));
  }

  static const _version = 11;

  Database? _db;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  Stream<void> get changes => _changes.stream;

  Future<Database> get _database async {
    final existing = _db;
    if (existing != null) return existing;

    final dir = await getDatabasesPath();
    final path = p.join(dir, fileName);
    final key = await DbKey.read();

    if (fileName == defaultFileName) {
      await _migrateLegacy(p.join(dir, _legacyPlainFileName), path, key);
      await _adoptRenamedFile(p.join(dir, _legacyEncFileName), path);
    }

    Database db;
    try {
      db = await _open(path, key);
    } catch (e) {
      debugPrint('Local vault unreadable ($e); starting a fresh one.');
      await deleteDatabase(path);
      await DbKey.reset();
      db = await _open(path, await DbKey.read());
    }
    _db = db;
    return db;
  }

  /// Deletions this device has asked a peer to carry out and that the peer
  /// has not yet confirmed. Kept apart from the messages themselves, so that
  /// clearing a chat or removing a placeholder cannot cancel a request that
  /// has not been delivered.
  static const _pendingDeletesTable = '''
    CREATE TABLE pending_deletes (
      id TEXT PRIMARY KEY,
      peer_uid TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''';

  /// Carried bundles, our own outgoing copies, known burns and owed read
  /// receipts. See docs/carriers.md. No screen lists any of this.
  static const carrierTables = [
    '''CREATE TABLE carried (
      tag TEXT PRIMARY KEY,
      nonce BLOB NOT NULL,
      body BLOB NOT NULL,
      depositor TEXT NOT NULL,
      received_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE carry_out (
      message_id TEXT PRIMARY KEY,
      to_uid TEXT NOT NULL,
      tag TEXT NOT NULL,
      nonce BLOB NOT NULL,
      body BLOB NOT NULL,
      burn BLOB NOT NULL,
      copies_left INTEGER NOT NULL,
      handed_to TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      release_at INTEGER NOT NULL,
      avoid TEXT
    )''',
    '''CREATE TABLE carry_burns (
      tag TEXT PRIMARY KEY,
      burn BLOB NOT NULL,
      expires_at INTEGER NOT NULL,
      release_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE carry_receipts (
      message_id TEXT PRIMARY KEY,
      from_uid TEXT NOT NULL,
      via TEXT NOT NULL
    )''',
  ];

  /// The database, for the carrier vault's own tables only.
  Future<Database> carrierDatabase() => _database;

  /// Whether a contact has said, in their profile, that they carry.
  Future<void> setContactCarrier(String uid, bool carries) async {
    final db = await _database;
    await db.update(
      'contacts',
      {'carrier': carries ? 1 : 0},
      where: 'uid = ?',
      whereArgs: [uid],
    );
  }

  /// What to do with one id in a peer's request to delete.
  ///
  /// The security rule of delete-for-everyone lives here: a peer may only
  /// remove a message *they* sent, in *their* conversation with us. Without
  /// it, anyone could wipe your side of a conversation, or reach into a
  /// conversation with somebody else by guessing an id.
  @visibleForTesting
  static RemoteDelete decideRemoteDelete({
    required String fromPeer,
    required String? rowPeer,
    required bool? rowOutgoing,
    required int? rowDeleted,
  }) {
    // Never seen it: it may still be on its way by a slower route.
    if (rowPeer == null) return RemoteDelete.suppress;
    if (rowPeer != fromPeer) return RemoteDelete.ignore;
    if (rowOutgoing ?? true) return RemoteDelete.ignore;
    if ((rowDeleted ?? 0) != 0) return RemoteDelete.ignore;
    return RemoteDelete.tombstone;
  }

  Future<Database> _open(String path, String key) {
    return openDatabase(
      path,
      password: key,
      version: _version,
      // Overwrites deleted content instead of leaving it in free pages until
      // something happens to reuse them. Pages are encrypted either way, but
      // "deleted" should not mean "recoverable by whoever holds the key".
      // rawQuery, not execute: Android rejects a PRAGMA that returns a row
      // through execSQL.
      onConfigure: (db) => db.rawQuery('PRAGMA secure_delete = ON'),
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE contacts (
            uid TEXT PRIMARY KEY,
            username TEXT,
            display_name TEXT,
            added_at INTEGER NOT NULL,
            public_key TEXT,
            key_verified INTEGER NOT NULL DEFAULT 0,
            key_conflict TEXT,
            about TEXT,
            mascot TEXT,
            profile_updated_at INTEGER,
            pinned_at INTEGER,
            muted INTEGER NOT NULL DEFAULT 0,
            avatar TEXT,
            avatar_progress INTEGER NOT NULL DEFAULT 0,
            carrier INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            peer_uid TEXT NOT NULL,
            body TEXT NOT NULL,
            sent_at INTEGER NOT NULL,
            outgoing INTEGER NOT NULL,
            status TEXT NOT NULL,
            path TEXT,
            read INTEGER NOT NULL DEFAULT 0,
            last_attempt_at INTEGER,
            received_at INTEGER,
            reply_to TEXT,
            starred INTEGER NOT NULL DEFAULT 0,
            deleted INTEGER NOT NULL DEFAULT 0,
            sticker TEXT,
            attachment TEXT,
            media_progress INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute(_pendingDeletesTable);
        for (final table in carrierTables) {
          await db.execute(table);
        }
        await db.execute(
          'CREATE INDEX idx_messages_peer ON messages (peer_uid, sent_at)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE messages ADD COLUMN read INTEGER NOT NULL DEFAULT 1',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE contacts '
            'ADD COLUMN key_verified INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute('ALTER TABLE contacts ADD COLUMN key_conflict TEXT');
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE messages ADD COLUMN last_attempt_at INTEGER',
          );
        }
        if (oldVersion < 5) {
          await db.execute(
            'ALTER TABLE messages ADD COLUMN received_at INTEGER',
          );
          await db.execute('ALTER TABLE messages ADD COLUMN reply_to TEXT');
        }
        if (oldVersion < 6) {
          await db.execute('ALTER TABLE contacts ADD COLUMN about TEXT');
          await db.execute('ALTER TABLE contacts ADD COLUMN mascot TEXT');
          await db.execute(
            'ALTER TABLE contacts ADD COLUMN profile_updated_at INTEGER',
          );
        }
        if (oldVersion < 7) {
          await db.execute('ALTER TABLE contacts ADD COLUMN pinned_at INTEGER');
          await db.execute(
            'ALTER TABLE contacts ADD COLUMN muted INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE messages '
            'ADD COLUMN starred INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 8) {
          await db.execute(
            'ALTER TABLE messages '
            'ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(_pendingDeletesTable);
        }
        if (oldVersion < 9) {
          await db.execute('ALTER TABLE messages ADD COLUMN sticker TEXT');
          await db.execute('ALTER TABLE messages ADD COLUMN attachment TEXT');
          await db.execute(
            'ALTER TABLE messages '
            'ADD COLUMN media_progress INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 10) {
          await db.execute('ALTER TABLE contacts ADD COLUMN avatar TEXT');
          await db.execute(
            'ALTER TABLE contacts '
            'ADD COLUMN avatar_progress INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 11) {
          await db.execute(
            'ALTER TABLE contacts ADD COLUMN carrier INTEGER NOT NULL DEFAULT 0',
          );
          for (final table in carrierTables) {
            await db.execute(table);
          }
        }
      },
    );
  }

  Future<void> _adoptRenamedFile(String oldPath, String newPath) async {
    if (!await databaseExists(oldPath)) return;
    if (await databaseExists(newPath)) return;
    try {
      await File(oldPath).rename(newPath);
      debugPrint('Vault carried over from the previous app name.');
    } catch (e) {
      debugPrint('Could not carry the vault over: $e');
    }
  }

  Future<void> _migrateLegacy(
    String legacyPath,
    String securePath,
    String key,
  ) async {
    if (!await databaseExists(legacyPath)) return;
    if (await databaseExists(securePath)) return;

    final tempPath = '$securePath.migrating';
    if (await File(tempPath).exists()) await File(tempPath).delete();

    try {
      final legacy = await openDatabase(legacyPath);
      try {
        final version = Sqflite.firstIntValue(
          await legacy.rawQuery('PRAGMA user_version'),
        );
        await legacy.execute('ATTACH DATABASE ? AS enc KEY ?', [tempPath, key]);
        await legacy.rawQuery("SELECT sqlcipher_export('enc')");
        await legacy.execute('PRAGMA enc.user_version = ${version ?? 0}');
        await legacy.execute('DETACH DATABASE enc');
      } finally {
        await legacy.close();
      }

      await File(tempPath).rename(securePath);
      await deleteDatabase(legacyPath);
      debugPrint('Local vault encrypted; plaintext copy removed.');
    } catch (e) {
      debugPrint('Could not encrypt the existing vault: $e');
      if (await File(tempPath).exists()) {
        await File(tempPath).delete().catchError((_) => File(tempPath));
      }
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> upsertContact(Contact contact) async {
    final db = await _database;
    final existing = await this.contact(contact.uid);
    final row = contact.toRow();
    if (existing != null) {
      row['public_key'] = existing.publicKey;
      row['key_verified'] = existing.keyVerified ? 1 : 0;
      row['key_conflict'] = existing.conflictingKey;
      // Set on this device, about this device. A profile arriving from the
      // peer must never silently unpin or unmute a conversation.
      row['pinned_at'] = existing.pinnedAt?.millisecondsSinceEpoch;
      row['muted'] = existing.muted ? 1 : 0;
      // Profile pictures arrive phone to phone only; nothing from the server
      // may replace or clear one.
      row['avatar'] = existing.avatar?.encode();
      row['avatar_progress'] = existing.avatarProgress;
      row['carrier'] = existing.carries ? 1 : 0;
      if (existing.profileUpdatedAt != null) {
        row['about'] = existing.about;
        row['mascot'] = existing.mascot;
        row['profile_updated_at'] =
            existing.profileUpdatedAt!.millisecondsSinceEpoch;
      }
    }
    await db.insert(
      'contacts',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notify();
  }

  Future<List<Contact>> contacts() async {
    final db = await _database;
    final rows = await db.query('contacts', orderBy: 'added_at DESC');
    return rows.map(Contact.fromRow).toList();
  }

  Future<Contact?> contact(String uid) async {
    final db = await _database;
    final rows = await db.query(
      'contacts',
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Contact.fromRow(rows.first);
  }

  /// Pins a conversation to the top of the list, or releases it.
  Future<void> setPinned(String uid, bool pinned) async {
    final db = await _database;
    await db.update(
      'contacts',
      {'pinned_at': pinned ? DateTime.now().millisecondsSinceEpoch : null},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  /// Silences notifications from one contact. Delivery is untouched.
  Future<void> setMuted(String uid, bool muted) async {
    final db = await _database;
    await db.update(
      'contacts',
      {'muted': muted ? 1 : 0},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  /// Read without opening the conversation, for the notification path.
  Future<bool> isMuted(String uid) async {
    final db = await _database;
    final rows = await db.query(
      'contacts',
      columns: ['muted'],
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.first['muted'] as int? ?? 0) == 1;
  }

  Future<void> pinKeyIfUnset(String uid, String publicKey) async {
    if (publicKey.isEmpty) return;
    final db = await _database;
    final updated = await db.update(
      'contacts',
      {'public_key': publicKey},
      where: 'uid = ? AND (public_key IS NULL OR public_key = ?)',
      whereArgs: [uid, ''],
    );
    if (updated > 0) _notify();
  }

  Future<void> flagKeyConflict(String uid, String seenKey) async {
    final db = await _database;
    final updated = await db.update(
      'contacts',
      {'key_conflict': seenKey, 'key_verified': 0},
      where: 'uid = ? AND (key_conflict IS NULL OR key_conflict != ?)',
      whereArgs: [uid, seenKey],
    );
    if (updated > 0) _notify();
  }

  /// Clears a key warning once the contact's published key is back to the
  /// one we pinned. Safe: the pinned key is the one we trusted, and whoever
  /// shows it still needs its private half to read or write anything.
  Future<void> clearRevertedConflict(String uid) async {
    final db = await _database;
    final updated = await db.update(
      'contacts',
      {'key_conflict': null},
      where: 'uid = ? AND key_conflict IS NOT NULL',
      whereArgs: [uid],
    );
    if (updated > 0) _notify();
  }

  Future<void> acceptKeyChange(String uid) async {
    final db = await _database;
    final existing = await contact(uid);
    final replacement = existing?.conflictingKey;
    if (replacement == null || replacement.isEmpty) return;
    await db.update(
      'contacts',
      {'public_key': replacement, 'key_conflict': null, 'key_verified': 0},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  Future<void> setKeyVerified(String uid, bool verified) async {
    final db = await _database;
    await db.update(
      'contacts',
      {'key_verified': verified ? 1 : 0},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  Future<void> applyProfile({
    required String uid,
    String? username,
    String? displayName,
    String? about,
    String? mascot,
  }) async {
    final db = await _database;
    final existing = await contact(uid);
    if (existing == null) return;

    final values = <String, Object?>{
      'profile_updated_at': DateTime.now().millisecondsSinceEpoch,
      if (username != null && username.isNotEmpty) 'username': username,
      if (displayName != null && displayName.isNotEmpty)
        'display_name': displayName,
      'about': ?about,
      'mascot': ?mascot,
    };
    await db.update('contacts', values, where: 'uid = ?', whereArgs: [uid]);
    _notify();
  }

  /// Wipes a conversation but keeps the peer.
  ///
  /// Local only, like everything else here. The other device keeps its own
  /// copy — there is no server holding a transcript to delete from, and no
  /// way to reach into someone else's phone.
  Future<void> clearMessagesWith(String uid) async {
    final db = await _database;
    await db.delete('messages', where: 'peer_uid = ?', whereArgs: [uid]);
    _notify();
  }

  Future<void> deleteContact(String uid) async {
    final db = await _database;
    await db.delete('contacts', where: 'uid = ?', whereArgs: [uid]);
    await db.delete('messages', where: 'peer_uid = ?', whereArgs: [uid]);
    // Without their key there is no way to send these, so they would sit in
    // the queue forever.
    await db.delete('pending_deletes', where: 'peer_uid = ?', whereArgs: [uid]);
    _notify();
  }

  Future<void> saveMessage(LocalMessage message) async {
    final db = await _database;
    await db.insert(
      'messages',
      message.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notify();
  }

  Future<LocalMessage?> message(String id) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return LocalMessage.fromRow(rows.first);
  }

  /// `deleted` values. A placeholder is shown; a suppressed row never is.
  static const int _placeholder = 1;
  static const int _suppressed = 2;

  /// Records that a message left this device by [path].
  ///
  /// An update, not a re-save. The message was read from the database before
  /// the send began, and writing that copy back afterwards resurrected
  /// anything deleted in the meantime — text included — and could also roll
  /// a delivery receipt that had already arrived back to "sent".
  Future<void> markHanded(String id, DeliveryPath path) async {
    final db = await _database;
    final updated = await db.rawUpdate(
      'UPDATE messages SET path = ?, last_attempt_at = ?, '
      "status = CASE WHEN status IN ('pending', 'sent') "
      "THEN 'sent' ELSE status END "
      'WHERE id = ? AND deleted = 0',
      [path.name, DateTime.now().millisecondsSinceEpoch, id],
    );
    if (updated > 0) _notify();
  }

  /// Wipes the text of a message and leaves a placeholder in its place.
  Future<void> _tombstone(DatabaseExecutor db, String id) => db.update(
    'messages',
    {
      'body': '',
      'deleted': _placeholder,
      'starred': 0,
      'read': 1,
      'reply_to': null,
      // The file key goes with the description. Without it the picture's
      // chunks on disk are noise, whether or not they have been swept yet.
      'sticker': null,
      'attachment': null,
      'media_progress': 0,
    },
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Deletes one of our own messages here and queues the request for the
  /// peer.
  ///
  /// A message that never left this device is removed outright rather than
  /// left as a placeholder — there is nothing for anyone to have seen. The
  /// request is still queued, because a send may already be under way.
  Future<void> deleteForEveryone(LocalMessage message) async {
    if (!message.outgoing) return;
    final db = await _database;
    await db.transaction((txn) async {
      if (message.status == MessageStatus.pending) {
        await txn.delete('messages', where: 'id = ?', whereArgs: [message.id]);
      } else {
        await _tombstone(txn, message.id);
      }
      await txn.insert('pending_deletes', {
        'id': message.id,
        'peer_uid': message.peerUid,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
    _notify();
  }

  /// Records how many chunks of a picture are held.
  Future<void> setMediaProgress(String id, int chunks) async {
    final db = await _database;
    final updated = await db.update(
      'messages',
      {'media_progress': chunks},
      where: 'id = ? AND deleted = 0 AND attachment IS NOT NULL',
      whereArgs: [id],
    );
    if (updated > 0) _notify();
  }

  /// Pictures from [peerUid] not yet fully here, oldest first.
  Future<List<LocalMessage>> incompleteMedia({String? peerUid}) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where:
          'outgoing = 0 AND deleted = 0 AND attachment IS NOT NULL'
          '${peerUid == null ? '' : ' AND peer_uid = ?'}',
      whereArgs: peerUid == null ? null : [peerUid],
      orderBy: 'COALESCE(received_at, sent_at) ASC',
    );
    return rows
        .map(LocalMessage.fromRow)
        .where((m) => m.attachment != null && !m.mediaReady)
        .toList();
  }

  /// A picture this device sent to [peerUid], or null.
  ///
  /// The check behind serving any chunk: only the person a picture was sent
  /// to may fetch it, and not after it was deleted. Ids are random, but they
  /// travel in the clear inside sealed messages to one peer, and a peer who
  /// learnt one must not be able to use it to pull a picture meant for
  /// someone else.
  Future<LocalMessage?> servableMedia(String id, String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where:
          'id = ? AND peer_uid = ? AND outgoing = 1 AND deleted = 0 '
          'AND attachment IS NOT NULL',
      whereArgs: [id, peerUid],
      limit: 1,
    );
    return rows.isEmpty ? null : LocalMessage.fromRow(rows.first);
  }

  /// A picture [peerUid] sent us, for checking a chunk against.
  Future<LocalMessage?> incomingMedia(String id, String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where:
          'id = ? AND peer_uid = ? AND outgoing = 0 AND deleted = 0 '
          'AND attachment IS NOT NULL',
      whereArgs: [id, peerUid],
      limit: 1,
    );
    return rows.isEmpty ? null : LocalMessage.fromRow(rows.first);
  }

  /// The photos and GIFs in a conversation, oldest first. Keyboard stickers
  /// are left out, as they are in any messenger's media view.
  Future<List<LocalMessage>> picturesWith(String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'peer_uid = ? AND deleted = 0 AND attachment IS NOT NULL',
      whereArgs: [peerUid],
      orderBy: 'COALESCE(received_at, sent_at) ASC',
    );
    return rows
        .map(LocalMessage.fromRow)
        .where((m) => m.attachment != null && !m.attachment!.sticker)
        .toList();
  }

  /// Every file id still owned by a message or a contact's picture.
  Future<Set<String>> mediaIds() async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      columns: ['id'],
      where: 'attachment IS NOT NULL AND deleted = 0',
    );
    return {
      for (final row in rows) row['id'] as String,
      for (final contact in await contacts()) ?contact.avatarFileId,
    };
  }

  /// Takes a contact's profile picture as their phone described it, or
  /// clears it when [avatar] is null. Unchanged if it is the same picture,
  /// so a re-sent profile does not start the download over.
  Future<void> setContactAvatar(String uid, AvatarRef? avatar) async {
    final existing = await contact(uid);
    if (existing == null) return;
    if (existing.avatar?.id == avatar?.id) return;
    final db = await _database;
    await db.update(
      'contacts',
      {'avatar': avatar?.encode(), 'avatar_progress': 0},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  Future<void> setAvatarProgress(
    String uid,
    String avatarId,
    int chunks,
  ) async {
    final existing = await contact(uid);
    // Only for the picture still current: a fetch that finishes after the
    // contact has moved on to a new picture must not mark that one done.
    if (existing?.avatar?.id != avatarId) return;
    final db = await _database;
    await db.update(
      'contacts',
      {'avatar_progress': chunks},
      where: 'uid = ?',
      whereArgs: [uid],
    );
    _notify();
  }

  /// Unconfirmed deletion requests, grouped by the peer they are for.
  Future<Map<String, List<String>>> pendingDeletes({String? peerUid}) async {
    final db = await _database;
    final rows = await db.query(
      'pending_deletes',
      where: peerUid == null ? null : 'peer_uid = ?',
      whereArgs: peerUid == null ? null : [peerUid],
      orderBy: 'created_at ASC',
    );
    final byPeer = <String, List<String>>{};
    for (final row in rows) {
      byPeer
          .putIfAbsent(row['peer_uid'] as String, () => [])
          .add(row['id'] as String);
    }
    return byPeer;
  }

  /// The confirmations [peerUid] has sent. Scoped to them, so one peer
  /// cannot clear requests meant for another.
  Future<void> confirmDeletes(String peerUid, List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await _database;
    final slots = List.filled(ids.length, '?').join(',');
    final removed = await db.rawDelete(
      'DELETE FROM pending_deletes WHERE peer_uid = ? AND id IN ($slots)',
      [peerUid, ...ids],
    );
    if (removed > 0) _notify();
  }

  /// Carries out a peer's request to delete. Returns how many placeholders
  /// it left — messages that had been on screen here.
  Future<int> applyRemoteDeletes(String peerUid, List<String> ids) async {
    if (ids.isEmpty) return 0;
    final db = await _database;
    var shown = 0;
    await db.transaction((txn) async {
      for (final id in ids) {
        final rows = await txn.query(
          'messages',
          columns: ['peer_uid', 'outgoing', 'deleted'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        final row = rows.isEmpty ? null : rows.first;
        switch (decideRemoteDelete(
          fromPeer: peerUid,
          rowPeer: row?['peer_uid'] as String?,
          rowOutgoing: row == null ? null : (row['outgoing'] as int) == 1,
          rowDeleted: row?['deleted'] as int?,
        )) {
          case RemoteDelete.tombstone:
            await _tombstone(txn, id);
            shown++;
          case RemoteDelete.suppress:
            // Reserves the id, so that if the message turns up later by a
            // slower route it is taken for a duplicate and dropped — and it
            // never appears, since nobody here ever saw it.
            await txn.insert('messages', {
              'id': id,
              'peer_uid': peerUid,
              'body': '',
              'sent_at': DateTime.now().millisecondsSinceEpoch,
              'outgoing': 0,
              'status': MessageStatus.sent.name,
              'read': 1,
              'deleted': _suppressed,
            });
          case RemoteDelete.ignore:
            break;
        }
      }
    });
    _notify();
    return shown;
  }

  /// Keeps a message in the starred list, or drops it from there.
  Future<void> setStarred(String id, bool starred) async {
    final db = await _database;
    await db.update(
      'messages',
      {'starred': starred ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
    _notify();
  }

  Future<List<LocalMessage>> starredMessages() async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'starred = 1',
      orderBy: 'COALESCE(received_at, sent_at) DESC',
    );
    return rows.map(LocalMessage.fromRow).toList();
  }

  /// Removes one message from this device.
  ///
  /// This device only. There is no server copy to delete and no way to reach
  /// into the other phone, so the peer keeps theirs — the UI says so rather
  /// than implying a reach this app does not have.
  Future<void> deleteMessage(String id) async {
    final db = await _database;
    await db.delete('messages', where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  /// Wraps [query] as a LIKE pattern that matches it literally.
  ///
  /// `%` and `_` are wildcards in LIKE, so without this a search for "100%"
  /// matches every message and "a_b" matches "axb". The backslash goes first,
  /// or escaping the wildcards would then have its own escapes mangled.
  @visibleForTesting
  static String likePattern(String query) {
    final escaped = query
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    return '%$escaped%';
  }

  /// Messages whose text contains [query], newest first.
  Future<List<LocalMessage>> searchMessages(
    String query, {
    String? peerUid,
    int limit = 300,
  }) async {
    final needle = query.trim();
    if (needle.isEmpty) return const [];
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: [
        "body LIKE ? ESCAPE '\\'",
        if (peerUid != null) 'peer_uid = ?',
      ].join(' AND '),
      whereArgs: [likePattern(needle), ?peerUid],
      orderBy: 'COALESCE(received_at, sent_at) DESC',
      limit: limit,
    );
    return rows.map(LocalMessage.fromRow).toList();
  }

  Future<bool> hasMessage(String id) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<LocalMessage>> messagesWith(String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'peer_uid = ? AND deleted < $_suppressed',
      whereArgs: [peerUid],
      orderBy: 'COALESCE(received_at, sent_at) ASC',
    );
    return rows.map(LocalMessage.fromRow).toList();
  }

  Future<LocalMessage?> lastMessageWith(String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'peer_uid = ? AND deleted < $_suppressed',
      whereArgs: [peerUid],
      orderBy: 'COALESCE(received_at, sent_at) DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return LocalMessage.fromRow(rows.first);
  }

  static const Duration ackTimeout = Duration(seconds: 30);

  Future<List<LocalMessage>> undeliveredMessages({String? peerUid}) async {
    final db = await _database;
    final statuses = [MessageStatus.pending.name, MessageStatus.sent.name];
    final rows = await db.query(
      'messages',
      where: peerUid == null
          ? 'outgoing = 1 AND deleted = 0 AND status IN (?, ?)'
          : 'outgoing = 1 AND deleted = 0 AND status IN (?, ?) '
                'AND peer_uid = ?',
      whereArgs: peerUid == null ? statuses : [...statuses, peerUid],
      orderBy: 'sent_at ASC',
    );
    return rows.map(LocalMessage.fromRow).toList();
  }

  Future<List<LocalMessage>> deliverableMessages({String? peerUid}) async {
    final db = await _database;
    final cutoff = DateTime.now().subtract(ackTimeout).millisecondsSinceEpoch;
    final args = <Object?>[
      MessageStatus.pending.name,
      MessageStatus.sent.name,
      cutoff,
    ];
    final rows = await db.query(
      'messages',
      where:
          'outgoing = 1 AND deleted = 0 AND ('
          'status = ? OR '
          '(status = ? AND (last_attempt_at IS NULL OR last_attempt_at < ?))'
          ')${peerUid == null ? '' : ' AND peer_uid = ?'}',
      whereArgs: peerUid == null ? args : [...args, peerUid],
      orderBy: 'sent_at ASC',
    );
    return rows.map(LocalMessage.fromRow).toList();
  }

  Future<List<String>> peersWithPendingMessages() async {
    final db = await _database;
    final rows = await db.rawQuery(
      // Includes peers owed a deletion, so their presence is watched and the
      // request goes out when they come back, like any queued message.
      'SELECT DISTINCT peer_uid FROM messages '
      'WHERE outgoing = 1 AND deleted = 0 AND status IN (?, ?) '
      'UNION SELECT DISTINCT peer_uid FROM pending_deletes',
      [MessageStatus.pending.name, MessageStatus.sent.name],
    );
    return rows.map((r) => r['peer_uid'] as String).toList();
  }

  Future<void> applyReceipt(List<String> ids, MessageStatus status) async {
    if (ids.isEmpty) return;
    final from = switch (status) {
      MessageStatus.delivered => [
        MessageStatus.pending.name,
        MessageStatus.sent.name,
      ],
      MessageStatus.read => [
        MessageStatus.pending.name,
        MessageStatus.sent.name,
        MessageStatus.delivered.name,
      ],
      _ => const <String>[],
    };
    if (from.isEmpty) return;

    final db = await _database;
    final idSlots = List.filled(ids.length, '?').join(',');
    final fromSlots = List.filled(from.length, '?').join(',');
    final updated = await db.rawUpdate(
      'UPDATE messages SET status = ? '
      'WHERE id IN ($idSlots) AND outgoing = 1 AND status IN ($fromSlots)',
      [status.name, ...ids, ...from],
    );
    if (updated > 0) _notify();
  }

  Future<List<String>> peersWithoutContacts() async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT m.peer_uid FROM messages m '
      'LEFT JOIN contacts c ON c.uid = m.peer_uid '
      'WHERE c.uid IS NULL',
    );
    return rows.map((r) => r['peer_uid'] as String).toList();
  }

  Future<int> unreadCountWith(String peerUid) async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM messages '
      'WHERE peer_uid = ? AND outgoing = 0 AND read = 0',
      [peerUid],
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// Marks the newest incoming message unread, so the chat shows a badge
  /// again. Only the newest: the badge is a reminder to come back, and
  /// resurrecting a whole history of read messages is not what is wanted.
  ///
  /// False when the peer has never sent anything, since there is then no
  /// message to mark and the caller should say so rather than appear to
  /// have done something.
  Future<bool> markConversationUnread(String peerUid) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      columns: ['id'],
      where: 'peer_uid = ? AND outgoing = 0 AND deleted = 0',
      whereArgs: [peerUid],
      orderBy: 'COALESCE(received_at, sent_at) DESC',
      limit: 1,
    );
    if (rows.isEmpty) return false;
    await db.update(
      'messages',
      {'read': 0},
      where: 'id = ?',
      whereArgs: [rows.first['id']],
    );
    _notify();
    return true;
  }

  Future<List<String>> markConversationRead(String peerUid) async {
    final db = await _database;
    final unread = await db.query(
      'messages',
      columns: ['id'],
      where: 'peer_uid = ? AND outgoing = 0 AND read = 0',
      whereArgs: [peerUid],
    );
    if (unread.isEmpty) return const [];

    await db.update(
      'messages',
      {'read': 1},
      where: 'peer_uid = ? AND outgoing = 0 AND read = 0',
      whereArgs: [peerUid],
    );
    _notify();
    return unread.map((row) => row['id'] as String).toList();
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    await _changes.close();
  }
}

/// The outcome of one id in a peer's request to delete.
enum RemoteDelete {
  /// Theirs, and shown here: wipe it and leave a placeholder.
  tombstone,

  /// Never arrived: reserve the id so a late copy is dropped, unseen.
  suppress,

  /// Not theirs to delete, or already gone.
  ignore,
}
