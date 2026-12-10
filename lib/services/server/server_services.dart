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
import 'dart:math';

import 'package:bytechat_server/client.dart';

import '../../models/user_model.dart';
import '../auth_service.dart';
import '../signaling_service.dart';
import '../user_service.dart';
import 'server_session.dart';

/// Signed in, on a self-hosted server, means joined and approved. There
/// is no password: the identity key on the phone is the account.
class ServerAuthService extends AuthService {
  ServerAuthService(this.session) {
    session.addListener(notifyListeners);
  }

  final ServerSession session;

  @override
  String? get currentUid => session.joined ? session.uid : null;

  /// Leaving deletes the account on the server; the phone keeps its chats.
  @override
  Future<void> signOut() => session.leave();

  @override
  Future<void> updateDisplayName(String newName) =>
      session.updateMe({'displayName': newName});

  @override
  Future<void> updateAbout(String about) => session.updateMe({'about': about});

  @override
  void dispose() {
    session.removeListener(notifyListeners);
    super.dispose();
  }
}

class ServerUserService implements UserService {
  ServerUserService(this.session);

  final ServerSession session;

  UserModel _model(Map<String, dynamic> p) =>
      UserModel.fromMap({...p, 'email': ''});

  UserModel? _meModel() {
    final me = session.me;
    if (me == null) return null;
    return _model({...me, 'isOnline': session.online});
  }

  @override
  Stream<UserModel?> userStream(String uid) async* {
    if (uid == session.uid) {
      // Our own record: from the phone at once, then as it changes.
      yield _meModel();
      final changes = StreamController<UserModel?>();
      void push() => changes.add(_meModel());
      session.addListener(push);
      try {
        yield* changes.stream;
      } finally {
        session.removeListener(push);
        await changes.close();
      }
      return;
    }
    yield await getUser(uid);
  }

  @override
  Future<UserModel?> getUser(String uid) async {
    if (uid == session.uid) return _meModel();
    try {
      final r = await session.call('profile', {'uid': uid});
      final p = r['profile'];
      if (p is! Map) return null;
      final profile = Map<String, dynamic>.from(p);
      if (!SelfUid.matches(uid, profile['publicKey'] as String? ?? '')) {
        return null;
      }
      return _model(profile);
    } catch (_) {
      return null;
    }
  }

  ConnectCode? _code() {
    final me = session.me;
    final username = me?['username'] as String?;
    final pin = me?['pin'] as String?;
    if (username == null || pin == null) return null;
    return ConnectCode(username: username, pin: pin);
  }

  @override
  Stream<ConnectCode?> myConnectCode(String uid) async* {
    yield _code();
    final changes = StreamController<ConnectCode?>();
    void push() => changes.add(_code());
    session.addListener(push);
    try {
      yield* changes.stream.distinct(
        (a, b) => a?.username == b?.username && a?.pin == b?.pin,
      );
    } finally {
      session.removeListener(push);
      await changes.close();
    }
  }

  @override
  Future<UserModel?> lookupByConnectCode({
    required String username,
    required String pin,
  }) async {
    final r = await session.call('lookup', {'username': username, 'pin': pin});
    final p = r['profile'];
    if (p is! Map) return null;
    final profile = Map<String, dynamic>.from(p);
    final uid = profile['uid'] as String? ?? '';
    // A key that does not hash to the uid is the server lying about who
    // this is. Refused.
    if (!SelfUid.matches(uid, profile['publicKey'] as String? ?? '')) {
      return null;
    }
    return _model(profile);
  }

  @override
  Future<ConnectCode> claimUsername({
    required String uid,
    required String rawUsername,
  }) async {
    try {
      await session.claim(rawUsername);
    } on ServerError catch (e) {
      if (e.code == 'taken') throw UsernameTakenException(rawUsername);
      rethrow;
    }
    return _code()!;
  }

  @override
  Future<ConnectCode> rotatePin(String uid) async {
    await session.rotatePin();
    return _code()!;
  }
}

/// Signals relayed by the server to whoever is connected to it. The server
/// stamps the sender itself, so no one can send a signal in another's name.
class ServerSignalingService implements SignalingService {
  ServerSignalingService(this.session);

  final ServerSession session;
  final Random _random = Random();

  @override
  Future<void> send({
    required String to,
    required String from,
    required SignalType type,
    required Map<String, dynamic> payload,
  }) async {
    await session.call('signal', {
      'to': to,
      'type': type.name,
      'payload': payload,
    });
  }

  @override
  Stream<List<Signal>> incoming(String uid) => session.events
      .where((e) => e['ev'] == 'signal')
      .map(
        (e) => [
          Signal(
            id: 's${_random.nextInt(1 << 31)}',
            from: e['from'] as String? ?? '',
            type: SignalType.values.firstWhere(
              (t) => t.name == e['type'],
              orElse: () => SignalType.candidate,
            ),
            payload: Map<String, dynamic>.from(
              e['payload'] as Map? ?? const {},
            ),
          ),
        ],
      );

  @override
  Future<void> consume(String signalId) async {}

  @override
  Future<void> clearFor(String uid) async {}
}
