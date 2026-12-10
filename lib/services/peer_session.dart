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

import 'package:flutter/foundation.dart';

import 'crypto_service.dart';
import 'local_db.dart';
import 'message_service.dart';
import 'nearby_transport.dart';
import 'peer_service.dart';
import 'radio/radio_transport.dart';
import 'backend/backend.dart';
import 'signaling_service.dart';

class PeerSession {
  PeerSession._({
    required this.peers,
    required this.backend,
    required this.nearby,
    required this.radio,
    required this.messages,
  });

  final PeerService peers;
  final Backend backend;
  final NearbyTransport nearby;
  final RadioTransport radio;
  final MessageService messages;

  static Future<PeerSession> start({
    required String uid,
    required String username,
    required String displayName,
    required LocalDb db,
    required CryptoService crypto,
    required SignalingService signaling,
    required Backend backend,
  }) async {
    final peers = PeerService(
      signaling: signaling,
      selfUid: uid,
      iceServers: backend.iceServers,
    );
    final nearby = NearbyTransport(crypto: crypto, selfUid: uid);
    final radio = RadioTransport(crypto: crypto, selfUid: uid);
    final messages = MessageService(
      db: db,
      peers: peers,
      backend: backend,
      nearby: nearby,
      radio: radio,
      crypto: crypto,
      selfUid: uid,
    );
    await messages.start();

    unawaited(nearby.start());

    return PeerSession._(
      peers: peers,
      backend: backend,
      nearby: nearby,
      radio: radio,
      messages: messages,
    );
  }

  Future<void> dispose() async {
    await radio.dispose();
    await nearby.dispose();
    await messages.dispose();
    await backend.dispose();
  }
}

class SessionController extends ChangeNotifier {
  SessionController({
    required LocalDb db,
    required CryptoService crypto,
    required SignalingService signaling,
    required Backend Function(String uid) createBackend,
  }) : _db = db,
       _crypto = crypto,
       _signaling = signaling,
       _createBackend = createBackend;

  final Backend Function(String uid) _createBackend;

  final LocalDb _db;
  final CryptoService _crypto;
  final SignalingService _signaling;

  PeerSession? _session;
  String? _uid;
  bool _opening = false;

  Future<void> retryNearby() async {
    final session = _session;
    if (session == null) return;
    await session.nearby.stop();
    await session.nearby.start();
  }

  bool get isReady => _session != null;

  MessageService get messages => _session!.messages;
  PeerService get peers => _session!.peers;
  NearbyTransport get nearby => _session!.nearby;
  RadioTransport get radio => _session!.radio;
  Backend get backend => _session!.backend;

  Future<void> open(
    String uid, {
    required String username,
    required String displayName,
  }) async {
    if (_uid == uid && (_session != null || _opening)) return;
    await close();

    _uid = uid;
    _opening = true;
    try {
      _session = await PeerSession.start(
        uid: uid,
        username: username,
        displayName: displayName,
        db: _db,
        crypto: _crypto,
        signaling: _signaling,
        backend: _createBackend(uid),
      );
    } finally {
      _opening = false;
    }
    notifyListeners();
  }

  Future<void> close() async {
    final session = _session;
    _session = null;
    _uid = null;
    if (session != null) {
      await session.dispose();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    _session = null;
    super.dispose();
  }
}
