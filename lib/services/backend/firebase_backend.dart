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
import 'package:firebase_messaging/firebase_messaging.dart';

import '../../utils/helpers.dart';
import '../crypto_service.dart';
import '../local_db.dart';
import '../push_api.dart';
import 'backend.dart';

/// ByteChat cloud: Firestore for profiles, presence and waiting flags, FCM
/// for pushes. Exactly what the message service did inline before.
class FirebaseBackend extends Backend {
  FirebaseBackend({
    required this.selfUid,
    required CryptoService crypto,
    required LocalDb db,
  }) : _crypto = crypto,
       _db = db;

  final String selfUid;
  final CryptoService _crypto;
  final LocalDb _db;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  @override
  BackendMode get mode => BackendMode.cloud;

  static const String _turnUrl = String.fromEnvironment('TURN_URL');
  static const String _turnUsername = String.fromEnvironment('TURN_USERNAME');
  static const String _turnCredential = String.fromEnvironment(
    'TURN_CREDENTIAL',
  );

  @override
  List<Map<String, dynamic>> iceServers() => [
    {
      'urls': ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'],
    },
    if (_turnUrl.isNotEmpty)
      {
        'urls': [_turnUrl],
        'username': _turnUsername,
        'credential': _turnCredential,
      },
  ];

  static Map<String, dynamic>? _normalise(Map<String, dynamic>? data) {
    if (data == null) return null;
    return {
      ...data,
      'lastSeen': (data['lastSeen'] as Timestamp?)?.toDate(),
      'isOnline': data['isOnline'] as bool? ?? false,
    };
  }

  @override
  Future<Map<String, dynamic>?> profile(String uid) async {
    final ref = _firestore.collection('users').doc(uid);
    try {
      final doc = await ref.get().timeout(const Duration(seconds: 3));
      return _normalise(doc.data());
    } catch (_) {
      try {
        final cached = await ref.get(const GetOptions(source: Source.cache));
        return _normalise(cached.data());
      } catch (_) {
        return null;
      }
    }
  }

  @override
  Stream<bool> watchOnline(String uid) => _firestore
      .collection('users')
      .doc(uid)
      .snapshots()
      .map((doc) => doc.data()?['isOnline'] as bool? ?? false);

  @override
  Future<void> markWaiting(String peerUid, {required int pending}) async {
    // Not awaited. A Firestore write completes only when the server has it,
    // so offline this never returned. The write is queued and goes out
    // once online.
    unawaited(
      _firestore
          .collection('pending')
          .doc('${selfUid}_$peerUid')
          .set({
            'from': selfUid,
            'to': peerUid,
            'updatedAt': FieldValue.serverTimestamp(),
          })
          .catchError((Object _) {}),
    );
    // Telling the push server is a courtesy to the far end, never something
    // to wait on.
    unawaited(PushApi.notifyWaiting(peerUid: peerUid, pendingCount: pending));
  }

  @override
  Future<void> clearWaiting(String peerUid) async {
    unawaited(
      _firestore
          .collection('pending')
          .doc('${selfUid}_$peerUid')
          .delete()
          .catchError((Object _) {}),
    );
  }

  @override
  Stream<String> waitingSenders() => _firestore
      .collection('pending')
      .where('to', isEqualTo: selfUid)
      .snapshots()
      .handleError((Object _) {})
      .expand(
        (snapshot) => [
          for (final doc in snapshot.docs)
            if (doc.data()['from'] case final String from
                when from.isNotEmpty && from != selfUid)
              from,
        ],
      );

  @override
  Future<List<String>> waitingNow() async {
    try {
      final flags = await _firestore
          .collection('pending')
          .where('to', isEqualTo: selfUid)
          .get();
      return [
        for (final doc in flags.docs)
          if (doc.data()['from'] case final String from
              when from.isNotEmpty && from != selfUid)
            from,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Drains anything left in the retired relay collection. Nothing writes
  /// there any more; this only empties it.
  @override
  Stream<({String peerUid, Map<String, dynamic> payload})> inbound() {
    late StreamController<({String peerUid, Map<String, dynamic> payload})>
    controller;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? sub;
    controller = StreamController(
      onListen: () {
        sub = _firestore
            .collection('relay')
            .where('to', isEqualTo: selfUid)
            .snapshots()
            .listen((snap) async {
              for (final doc in snap.docs) {
                try {
                  final data = doc.data();
                  final sealed = SealedMessage.fromMap(
                    Map<String, dynamic>.from(data['sealed'] as Map),
                  );
                  final clear = await _crypto.open(sealed);
                  controller.add((
                    peerUid: data['from'] as String? ?? '',
                    payload: jsonDecode(clear) as Map<String, dynamic>,
                  ));
                } catch (_) {
                } finally {
                  await doc.reference.delete().catchError((_) {});
                }
              }
            }, onError: (_) {});
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Stream<({String? type, String? peerUid})> wakes() =>
      FirebaseMessaging.onMessage.map(
        (remote) => (
          type: remote.data['type'] as String?,
          peerUid: remote.data['peerUid'] as String?,
        ),
      );

  /// Unused here; kept so the type checker sees the db is wired the same
  /// way for both backends.
  LocalDb get db => _db;

  /// Presence as the rest of the app reads it.
  static bool live(Map<String, dynamic>? profile) => Presence.isLive(
    isOnline: profile?['isOnline'] as bool? ?? false,
    lastSeen: profile?['lastSeen'] as DateTime?,
  );
}
