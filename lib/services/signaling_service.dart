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

import 'package:cloud_firestore/cloud_firestore.dart';

enum SignalType { offer, answer, candidate }

class Signal {
  const Signal({
    required this.id,
    required this.from,
    required this.type,
    required this.payload,
  });

  final String id;
  final String from;
  final SignalType type;
  final Map<String, dynamic> payload;
}

/// The offers, answers and candidates that open a direct link.
abstract class SignalingService {
  Future<void> send({
    required String to,
    required String from,
    required SignalType type,
    required Map<String, dynamic> payload,
  });
  Stream<List<Signal>> incoming(String uid);
  Future<void> consume(String signalId);
  Future<void> clearFor(String uid);
}

class FirebaseSignalingService implements SignalingService {
  FirebaseSignalingService();

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _signals =>
      _db.collection('signals');

  @override
  Future<void> send({
    required String to,
    required String from,
    required SignalType type,
    required Map<String, dynamic> payload,
  }) async {
    await _signals.add({
      'to': to,
      'from': from,
      'type': type.name,
      'payload': jsonEncode(payload),
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Stream<List<Signal>> incoming(String uid) {
    return _signals.where('to', isEqualTo: uid).snapshots().map((snap) {
      return snap.docChanges
          .where((change) => change.type == DocumentChangeType.added)
          .map((change) {
            final doc = change.doc;
            final data = doc.data() ?? <String, dynamic>{};
            return Signal(
              id: doc.id,
              from: data['from'] as String? ?? '',
              type: SignalType.values.firstWhere(
                (t) => t.name == data['type'],
                orElse: () => SignalType.candidate,
              ),
              payload:
                  jsonDecode(data['payload'] as String? ?? '{}')
                      as Map<String, dynamic>,
            );
          })
          .toList();
    });
  }

  @override
  Future<void> consume(String signalId) async {
    try {
      await _signals.doc(signalId).delete();
    } catch (_) {}
  }

  @override
  Future<void> clearFor(String uid) async {
    final snap = await _signals.where('to', isEqualTo: uid).get();
    final batch = _db.batch();
    for (final doc in snap.docs) {
      batch.delete(doc.reference);
    }
    await batch.commit();
  }
}
