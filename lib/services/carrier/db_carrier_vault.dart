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

import 'package:sqflite_sqlcipher/sqflite.dart';

import 'carrier_crypto.dart';
import 'carrier_node.dart';

/// The carrier state in the encrypted database.
class DbCarrierVault implements CarrierVault {
  DbCarrierVault(this._database);

  final Future<Database> Function() _database;

  static Uint8List _unhex(String s) => Uint8List.fromList([
    for (var i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16),
  ]);

  static DateTime _at(Object? ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms as int);

  @override
  Future<List<HeldBundle>> held() async {
    final rows = await (await _database()).query('carried');
    return [
      for (final r in rows)
        HeldBundle(
          bundle: CarriedBundle(
            nonce: r['nonce'] as Uint8List,
            tag: _unhex(r['tag'] as String),
            body: r['body'] as Uint8List,
          ),
          depositor: r['depositor'] as String,
          receivedAt: _at(r['received_at']),
          expiresAt: _at(r['expires_at']),
        ),
    ];
  }

  /// Bytes held for others, for the storage figure in settings.
  Future<int> heldBytes() async {
    final rows = await (await _database()).rawQuery(
      'SELECT COALESCE(SUM(LENGTH(body)), 0) AS n FROM carried',
    );
    return rows.first['n'] as int? ?? 0;
  }

  @override
  Future<void> hold(HeldBundle h) async {
    await (await _database()).insert('carried', {
      'tag': h.bundle.tagHex,
      'nonce': h.bundle.nonce,
      'body': h.bundle.body,
      'depositor': h.depositor,
      'received_at': h.receivedAt.millisecondsSinceEpoch,
      'expires_at': h.expiresAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<void> dropHeld(String tagHex) async {
    await (await _database()).delete(
      'carried',
      where: 'tag = ?',
      whereArgs: [tagHex],
    );
  }

  @override
  Future<void> dropAllHeld() async {
    await (await _database()).delete('carried');
  }

  @override
  Future<List<OutgoingCarry>> outgoing() async {
    final rows = await (await _database()).query('carry_out');
    return [
      for (final r in rows)
        OutgoingCarry(
          messageId: r['message_id'] as String,
          toUid: r['to_uid'] as String,
          bundle: CarriedBundle(
            nonce: r['nonce'] as Uint8List,
            tag: _unhex(r['tag'] as String),
            body: r['body'] as Uint8List,
          ),
          burn: r['burn'] as Uint8List,
          copiesLeft: r['copies_left'] as int,
          handedTo: (jsonDecode(r['handed_to'] as String) as List)
              .cast<String>()
              .toSet(),
          expiresAt: _at(r['expires_at']),
          releaseAt: _at(r['release_at']),
          avoid: r['avoid'] as String?,
        ),
    ];
  }

  @override
  Future<void> saveOutgoing(OutgoingCarry c) async {
    await (await _database()).insert('carry_out', {
      'message_id': c.messageId,
      'to_uid': c.toUid,
      'tag': c.bundle.tagHex,
      'nonce': c.bundle.nonce,
      'body': c.bundle.body,
      'burn': c.burn,
      'copies_left': c.copiesLeft,
      'handed_to': jsonEncode(c.handedTo.toList()),
      'expires_at': c.expiresAt.millisecondsSinceEpoch,
      'release_at': c.releaseAt.millisecondsSinceEpoch,
      'avoid': c.avoid,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> dropOutgoing(String messageId) async {
    await (await _database()).delete(
      'carry_out',
      where: 'message_id = ?',
      whereArgs: [messageId],
    );
  }

  @override
  Future<List<KnownBurn>> burns() async {
    final rows = await (await _database()).query('carry_burns');
    return [
      for (final r in rows)
        KnownBurn(
          burn: r['burn'] as Uint8List,
          tag: _unhex(r['tag'] as String),
          expiresAt: _at(r['expires_at']),
          releaseAt: _at(r['release_at']),
        ),
    ];
  }

  @override
  Future<void> addBurn(KnownBurn b) async {
    await (await _database()).insert('carry_burns', {
      'tag': hex(b.tag),
      'burn': b.burn,
      'expires_at': b.expiresAt.millisecondsSinceEpoch,
      'release_at': b.releaseAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<void> oweReceipt(ReceiptOwed r) async {
    await (await _database()).insert('carry_receipts', {
      'message_id': r.messageId,
      'from_uid': r.fromUid,
      'via': r.via,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<ReceiptOwed?> takeReceipt(String messageId) async {
    final db = await _database();
    final rows = await db.query(
      'carry_receipts',
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    await db.delete(
      'carry_receipts',
      where: 'message_id = ?',
      whereArgs: [messageId],
    );
    final r = rows.first;
    return ReceiptOwed(
      messageId: messageId,
      fromUid: r['from_uid'] as String,
      via: r['via'] as String,
    );
  }

  @override
  Future<void> expire(DateTime now) async {
    final db = await _database();
    final cutoff = now.millisecondsSinceEpoch;
    for (final table in ['carried', 'carry_out', 'carry_burns']) {
      await db.delete(table, where: 'expires_at <= ?', whereArgs: [cutoff]);
    }
  }
}
