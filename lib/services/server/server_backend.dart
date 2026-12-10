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

import 'package:bytechat_server/client.dart';
import 'package:flutter/foundation.dart';

import '../backend/backend.dart';
import '../crypto_service.dart';
import '../local_db.dart';
import 'server_session.dart';

/// A self-hosted server as the message service's backend.
///
/// Mail is sealed to the recipient and tagged with a key only sender and
/// recipient share, so the server can neither read it nor forge it. Every
/// profile it returns is checked against its uid, which is a hash of the
/// key: it cannot swap one person's key for another's either.
class ServerBackend extends Backend {
  ServerBackend({
    required this.session,
    required this.selfUid,
    required CryptoService crypto,
    required LocalDb db,
  }) : _crypto = crypto,
       _db = db {
    _sessionSub = session.events.listen(_onEvent);
    session.addListener(_onSession);
    _dbSub = db.changes.listen((_) => _scheduleWatch());
    _onSession();
  }

  final ServerSession session;
  final String selfUid;
  final CryptoService _crypto;
  final LocalDb _db;

  late final StreamSubscription<Map<String, dynamic>> _sessionSub;
  late final StreamSubscription<void> _dbSub;
  final StreamController<({String peerUid, Map<String, dynamic> payload})>
  _inbound = StreamController.broadcast();
  final StreamController<({String uid, bool online})> _presenceEvents =
      StreamController.broadcast();
  final Map<String, ({bool online, DateTime? lastSeen})> _presence = {};
  final Set<String> _watched = {};
  bool _wasOnline = false;
  Timer? _watchTimer;

  @override
  BackendMode get mode => BackendMode.selfHosted;

  void _onSession() {
    final online = session.online && session.joined;
    if (online && !_wasOnline) _scheduleWatch();
    if (!online) {
      for (final uid in _presence.keys.toList()) {
        _presence[uid] = (online: false, lastSeen: _presence[uid]?.lastSeen);
      }
    }
    _wasOnline = online;
  }

  /// Watches every contact, so presence is known before it is asked for.
  void _scheduleWatch() {
    _watchTimer?.cancel();
    _watchTimer = Timer(const Duration(milliseconds: 300), _sendWatch);
  }

  Future<void> _sendWatch() async {
    if (!session.online || !session.joined) return;
    final uids = {
      ..._watched,
      for (final c in await _db.contacts())
        if (SelfUid.looksLike(c.uid)) c.uid,
    };
    try {
      final r = await session.call('watch', {'uids': uids.toList()});
      for (final p in (r['presence'] as List? ?? const [])) {
        if (p is Map) _setPresence(Map<String, dynamic>.from(p));
      }
    } catch (_) {}
  }

  void _setPresence(Map<String, dynamic> p) {
    final uid = p['uid'];
    if (uid is! String) return;
    final online = p['online'] == true;
    final last = p['lastSeen'];
    _presence[uid] = (
      online: online,
      lastSeen: last is int ? DateTime.fromMillisecondsSinceEpoch(last) : null,
    );
    if (!_presenceEvents.isClosed) {
      _presenceEvents.add((uid: uid, online: online));
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    switch (event['ev']) {
      case 'presence':
        _setPresence(event);
      case 'mail':
        unawaited(_takeMail(event));
    }
  }

  @visibleForTesting
  Future<void> takeMail(Map<String, dynamic> event) => _takeMail(event);

  Future<void> _takeMail(Map<String, dynamic> event) async {
    final id = event['id'];
    final from = event['from'];
    final body = event['body'];
    if (id is! String || from is! String || body is! String) return;
    try {
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final sealed = parsed['sealed'];
      final tag = parsed['auth'];
      if (sealed is! Map || tag is! String) throw const FormatException();
      final key = await _keyFor(from);
      if (key == null) throw StateError('no key for $from');
      final authentic = await MailAuth.verify(
        mine: await _crypto.keyPair(),
        theirPublicKey: key,
        from: from,
        to: selfUid,
        id: id,
        body: jsonEncode(sealed),
        tag: tag,
      );
      if (!authentic) throw StateError('mail from $from failed its check');
      final clear = await _crypto.open(
        SealedMessage.fromMap(Map<String, dynamic>.from(sealed)),
      );
      if (!_inbound.isClosed) {
        _inbound.add((
          peerUid: from,
          payload: jsonDecode(clear) as Map<String, dynamic>,
        ));
      }
    } catch (e) {
      debugPrint('Server mail $id dropped: $e');
    }
    // Acknowledged a moment later, once the message service has stored it;
    // anything dropped above is acknowledged too, so it does not return.
    Timer(const Duration(seconds: 2), () {
      if (session.online) {
        unawaited(
          session
              .call('ack', {
                'ids': [id],
              })
              .catchError((Object _) => <String, dynamic>{}),
        );
      }
    });
  }

  /// The sender's key: pinned if they are a contact, otherwise from the
  /// server — and then only if it hashes to their uid.
  Future<String?> _keyFor(String uid) async {
    final contact = await _db.contact(uid);
    if (contact != null) {
      if (contact.hasKeyConflict) return null;
      final pinned = contact.publicKey;
      if (pinned != null && pinned.isNotEmpty) return pinned;
    }
    final p = await profile(uid);
    return p?['publicKey'] as String?;
  }

  @override
  Future<Map<String, dynamic>?> profile(String uid) async {
    if (uid == selfUid) {
      final me = session.me;
      if (me == null) return null;
      return {
        ...me,
        'publicKey': await _crypto.publicKey(),
        'isOnline': session.online,
        'lastSeen': DateTime.now(),
      };
    }
    if (!session.online) return null;
    try {
      final r = await session
          .call('profile', {'uid': uid})
          .timeout(const Duration(seconds: 3));
      final p = r['profile'];
      if (p is! Map) return null;
      final key = p['publicKey'];
      if (key is! String || !SelfUid.matches(uid, key)) {
        debugPrint('Server returned a key that is not $uid\'s');
        return null;
      }
      final last = p['lastSeen'];
      return {
        ...Map<String, dynamic>.from(p),
        'lastSeen': last is int
            ? DateTime.fromMillisecondsSinceEpoch(last)
            : null,
      };
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<bool> watchOnline(String uid) {
    if (_watched.add(uid)) _scheduleWatch();
    return _presenceEvents.stream
        .where((e) => e.uid == uid)
        .map((e) => e.online);
  }

  // A self-hosted server holds the mail itself, so there are no "someone is
  // waiting" flags to raise or watch.
  @override
  Future<void> markWaiting(String peerUid, {required int pending}) async {}

  @override
  Future<void> clearWaiting(String peerUid) async {}

  @override
  Stream<String> waitingSenders() => const Stream.empty();

  @override
  Future<List<String>> waitingNow() async => const [];

  @override
  Stream<({String peerUid, Map<String, dynamic> payload})> inbound() =>
      _inbound.stream;

  @override
  Stream<({String? type, String? peerUid})> wakes() => const Stream.empty();

  @override
  bool get canDeposit => session.online && session.joined;

  @override
  bool liveVia(String peerUid) =>
      canDeposit && (_presence[peerUid]?.online ?? false);

  @override
  Future<bool> deposit({
    required String peerUid,
    required String publicKey,
    required String id,
    required Map<String, dynamic> envelope,
    required bool keep,
  }) async {
    if (!canDeposit) return false;
    try {
      final sealed = await _crypto.seal(
        plainText: jsonEncode(envelope),
        recipientPublicKey: publicKey,
      );
      final sealedJson = jsonEncode(sealed.toMap());
      final tag = await MailAuth.tag(
        mine: await _crypto.keyPair(),
        theirPublicKey: publicKey,
        from: selfUid,
        to: peerUid,
        id: id,
        body: sealedJson,
      );
      await session.call('mail', {
        'to': peerUid,
        'id': id,
        'store': keep,
        'body': jsonEncode({'sealed': sealed.toMap(), 'auth': tag}),
      });
      return true;
    } on ServerError catch (e) {
      debugPrint('Server would not take mail: ${e.code}');
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  List<Map<String, dynamic>> iceServers() {
    // The server answers STUN on its own port, so finding a direct route
    // needs no one else's server.
    final via = session.via;
    final parsed = via == null ? null : ServerAddress.parse(via);
    if (parsed == null || parsed.uri.scheme != 'ws') return const [];
    final host = parsed.host.contains(':') ? '[${parsed.host}]' : parsed.host;
    return [
      {
        'urls': ['stun:$host:${parsed.uri.port}'],
      },
    ];
  }

  @override
  Map<String, dynamic>? addressHint() {
    final server = session.server;
    if (server == null || session.addresses.isEmpty) return null;
    return {'k': server.fingerprint, 'a': session.addresses.take(8).toList()};
  }

  @override
  void takeAddressHint(Map<String, dynamic> hint) {
    final server = session.server;
    if (server == null || hint['k'] != server.fingerprint) return;
    final list = hint['a'];
    if (list is! List) return;
    // Only places to try; the handshake decides whether they lead to the
    // right server, so a wrong hint costs a failed attempt and nothing more.
    session.addAddresses(list.whereType<String>().take(8).toList());
  }

  @override
  Future<void> dispose() async {
    _watchTimer?.cancel();
    session.removeListener(_onSession);
    await _sessionSub.cancel();
    await _dbSub.cancel();
    await _inbound.close();
    await _presenceEvents.close();
  }
}
