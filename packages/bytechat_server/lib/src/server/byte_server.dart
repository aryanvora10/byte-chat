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
import 'dart:math';

import '../protocol/handshake.dart';
import '../protocol/identity.dart';
import '../protocol/stun.dart';
import '../protocol/support.dart';
import 'models.dart';
import 'reachability.dart';
import 'store.dart';

/// A line for the server's activity log. Never message content — the
/// server has none to show — and never more than who and when.
class ServerEvent {
  ServerEvent(this.kind, this.text, {DateTime? at}) : at = at ?? DateTime.now();

  final DateTime at;
  final String kind;
  final String text;
}

/// The self-hosted ByteChat server.
///
/// Holds accounts, sealed mail and presence for its members, relays the
/// signals phones use to open direct links, answers STUN so those links
/// need no outside help, answers phones looking for it on the local
/// network, and keeps its own addresses current — asking the router to
/// forward its port where it can.
class ByteServer {
  ByteServer(this.store, {DateTime Function()? clock, this.reachability})
    : _clock = clock ?? DateTime.now;

  final ServerStore store;
  final DateTime Function() _clock;

  /// How the server learns its addresses. Null in tests, which pass
  /// addresses in directly.
  final Reachability? reachability;

  static const int maxBody = 192 * 1024;
  static const int maxHandshaking = 128;
  static const Duration handshakeTimeout = Duration(seconds: 15);
  static const int lookupsPerWindow = 20;
  static const Duration lookupWindow = Duration(minutes: 10);

  HttpServer? _http;
  RawDatagramSocket? _discovery;
  final List<RawDatagramSocket> _stun = [];
  Timer? _housekeeping;

  final Set<_Conn> _connections = {};
  final Map<String, _Conn> _online = {};
  final Map<String, Set<_Conn>> _watchers = {};
  final Map<String, List<DateTime>> _lookups = {};

  final StreamController<void> _changes = StreamController.broadcast();
  final StreamController<ServerEvent> _log = StreamController.broadcast();
  final List<ServerEvent> recent = [];

  List<String> _addresses = [];
  DateTime? startedAt;

  /// Fires whenever anything the dashboard shows has changed.
  Stream<void> get changes => _changes.stream;
  Stream<ServerEvent> get log => _log.stream;

  bool get running => _http != null;
  int get port => _http?.port ?? store.config.port;
  String get publicKey => store.publicKey;
  String get fingerprint => serverFingerprint(store.publicKey);

  /// Every address this server can be reached at, best first.
  List<String> get addresses => List.unmodifiable(_addresses);

  Set<String> get onlineUids => Set.unmodifiable(_online.keys);
  int get connectionCount => _connections.length;

  List<Member> get members =>
      store.members.values.toList()
        ..sort((a, b) => a.username.compareTo(b.username));

  List<Invite> get invites =>
      store.invites.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  int queuedFor(String uid) => store.mail[uid]?.length ?? 0;

  int get queuedMail =>
      store.mail.values.fold(0, (sum, items) => sum + items.length);

  int get queuedBytes => store.mail.values.fold(
    0,
    (sum, items) => sum + items.fold(0, (s, m) => s + m.size),
  );

  void _note(String kind, String text) {
    final event = ServerEvent(kind, text, at: _clock());
    recent.add(event);
    if (recent.length > 300) recent.removeAt(0);
    if (!_log.isClosed) _log.add(event);
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  // ---- lifecycle ---------------------------------------------------------

  Future<void> start({int? port}) async {
    if (running) return;
    await store.ensureLoaded();
    final p = port ?? store.config.port;
    try {
      _http = await HttpServer.bind(InternetAddress.anyIPv6, p, v6Only: false);
    } on SocketException {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, p);
    }
    startedAt = _clock();
    _http!.listen(_onRequest, onError: (_) {});

    await _startStun(_http!.port);
    if (store.config.discovery) await _startDiscovery();

    _addresses = List.of(store.lastAddresses);
    _housekeeping = Timer.periodic(const Duration(minutes: 1), (_) {
      _sweepMail();
      unawaited(refreshAddresses());
    });
    _note('server', 'Listening on port ${_http!.port}');
    await refreshAddresses();
    unawaited(reachability?.start(this));
  }

  Future<void> stop() async {
    _housekeeping?.cancel();
    _housekeeping = null;
    await reachability?.stop();
    for (final conn in _connections.toList()) {
      await conn.close();
    }
    _connections.clear();
    _online.clear();
    _watchers.clear();
    _discovery?.close();
    _discovery = null;
    for (final s in _stun) {
      s.close();
    }
    _stun.clear();
    await _http?.close(force: true);
    _http = null;
    startedAt = null;
    await store.flush();
    _note('server', 'Stopped');
  }

  Future<void> dispose() async {
    await stop();
    await _changes.close();
    await _log.close();
  }

  Future<void> _startStun(int port) async {
    for (final any in [InternetAddress.anyIPv4, InternetAddress.anyIPv6]) {
      try {
        final socket = await RawDatagramSocket.bind(any, port);
        socket.listen((event) {
          if (event != RawSocketEvent.read) return;
          final d = socket.receive();
          if (d == null) return;
          final reply = Stun.answer(d.data, d.address, d.port);
          if (reply != null) socket.send(reply, d.address, d.port);
        });
        _stun.add(socket);
      } catch (_) {
        // No IPv6 here, or the port is taken over UDP; direct links then
        // fall back to whatever ICE finds without it.
      }
    }
  }

  Future<void> _startDiscovery() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        Discovery.port,
        reuseAddress: true,
        reusePort: !Platform.isWindows && !Platform.isAndroid,
      );
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket.receive();
        if (d == null || !store.config.discovery || !running) return;
        if (!Discovery.isQueryFor(d.data, store.publicKey)) return;
        socket.send(
          Discovery.answer(
            serverKey: store.publicKey,
            name: store.config.name,
            port: port,
          ),
          d.address,
          d.port,
        );
      });
      _discovery = socket;
    } catch (e) {
      _note('network', 'Local discovery unavailable: $e');
    }
  }

  // ---- addresses ---------------------------------------------------------

  /// Recomputes the address list and tells every connected phone if it
  /// changed, so they can find the server next time wherever it moved.
  Future<void> refreshAddresses({List<String>? extra}) async {
    final found = <String>[...store.config.hostnames];
    final external = reachability?.externalAddress;
    if (external != null) found.add(ServerAddress.of(external, port));
    if (extra != null) found.addAll(extra);
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      for (final i in interfaces) {
        for (final a in i.addresses) {
          if (a.isLinkLocal || a.isLoopback) continue;
          found.add(ServerAddress.of(a, port));
        }
      }
    } catch (_) {}
    await setAddresses(found);
  }

  Future<void> setAddresses(List<String> list) async {
    final unique = <String>[];
    for (final a in list) {
      if (ServerAddress.parse(a) != null && !unique.contains(a)) unique.add(a);
    }
    if (_listEquals(unique, _addresses)) return;
    _addresses = unique;
    store.lastAddresses = unique;
    store.markAddresses();
    _note('network', 'Addresses now: ${unique.join(', ')}');
    for (final conn in _online.values) {
      conn.send({'ev': 'addresses', 'list': unique});
    }
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// The code a phone scans to join.
  ServerLinkCode linkCode({String? invite}) => ServerLinkCode(
    serverKey: store.publicKey,
    name: store.config.name,
    addresses: _addresses.take(12).toList(),
    invite: invite,
  );

  // ---- owner actions -----------------------------------------------------

  Invite createInvite({String note = '', int maxUses = 1, Duration? validFor}) {
    final invite = Invite(
      code: Invite.newCode(),
      createdAt: _clock(),
      note: note,
      maxUses: maxUses,
      expiresAt: validFor == null ? null : _clock().add(validFor),
    );
    store.invites[invite.code] = invite;
    store.markInvites();
    _note('invite', 'Invite ${invite.code} created');
    return invite;
  }

  void revokeInvite(String code) {
    if (store.invites.remove(code) != null) {
      store.markInvites();
      _note('invite', 'Invite $code revoked');
    }
  }

  void approve(String uid) {
    final member = store.members[uid];
    if (member == null || member.active) return;
    member.status = MemberStatus.active;
    store.markMembers();
    _note('member', '@${member.username} approved');
    final conn = _online[uid] ?? _pendingConn(uid);
    if (conn != null) {
      conn.send({'ev': 'status', 'status': 'active'});
      _goOnline(conn);
    }
  }

  _Conn? _pendingConn(String uid) {
    for (final c in _connections) {
      if (c.uid == uid && c.proven) return c;
    }
    return null;
  }

  /// Removes a member and everything held for them.
  Future<void> remove(String uid) async {
    final member = store.members.remove(uid);
    if (member == null) return;
    store.mail.remove(uid);
    store.markMail(uid);
    store.markMembers();
    _note('member', '@${member.username} removed');
    for (final conn in _connections.where((c) => c.uid == uid).toList()) {
      conn.send({'ev': 'status', 'status': 'removed'});
      await conn.close();
    }
  }

  void updateConfig(void Function(ServerConfig config) change) {
    final before = store.config.toJson().toString();
    change(store.config);
    if (store.config.toJson().toString() == before) return;
    store.markConfig();
    _changed();
    unawaited(refreshAddresses());
  }

  // ---- connections -------------------------------------------------------

  Future<void> _onRequest(HttpRequest request) async {
    if (request.uri.path != ServerAddress.path ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('ByteChat server\n');
      await request.response.close();
      return;
    }
    if (_connections.where((c) => !c.proven).length >= maxHandshaking) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }
    final remote = request.connectionInfo?.remoteAddress.address ?? '?';
    try {
      final ws = await WebSocketTransformer.upgrade(request);
      ws.pingInterval = const Duration(seconds: 30);
      final conn = _Conn(this, ws, remote);
      _connections.add(conn);
      conn.timer = Timer(handshakeTimeout, () {
        if (!conn.proven) unawaited(conn.close());
      });
      ws.listen(
        (data) => conn.run(() => _onFrame(conn, data)),
        onDone: () => _closed(conn),
        onError: (_) => _closed(conn),
        cancelOnError: true,
      );
      _changed();
    } catch (_) {}
  }

  Future<void> _onFrame(_Conn conn, Object data) async {
    if (data is! List<int> || data.length > Bsp.maxFrame) {
      await conn.close();
      return;
    }
    final cipher = conn.cipher;
    if (cipher == null) {
      final accept = await ServerAccept.read(
        data,
        server: store.identity,
        now: _clock(),
      );
      if (accept == null) {
        await conn.close();
        return;
      }
      conn.clientKey = accept.clientKey;
      conn.uid = SelfUid.of(accept.clientKey);
      final member = store.members[conn.uid];
      final answer = await accept.answer({
        'v': 1,
        'name': store.config.name,
        'uid': conn.uid,
        'member': member?.status.name ?? 'none',
        'policy': store.config.policy.name,
        'addresses': _addresses,
      });
      conn.cipher = answer.cipher;
      conn.ws.add(answer.frame);
      return;
    }

    Map<String, dynamic> message;
    try {
      message = await cipher.open(data);
    } catch (_) {
      await conn.close();
      return;
    }
    if (!conn.proven) {
      // Only the holder of the identity key could have produced a frame
      // that opens: the connection is now who it said it was.
      conn.proven = true;
      conn.timer?.cancel();
      final member = store.members[conn.uid];
      if (member != null && member.active) _goOnline(conn);
      _changed();
    }
    await _handle(conn, message);
  }

  void _closed(_Conn conn) {
    conn.timer?.cancel();
    if (!_connections.remove(conn)) return;
    for (final set in _watchers.values) {
      set.remove(conn);
    }
    final uid = conn.uid;
    if (uid != null && _online[uid] == conn) {
      _online.remove(uid);
      final member = store.members[uid];
      if (member != null) {
        member.lastSeen = _clock();
        store.markMembers();
        _presence(member, online: false);
      }
    }
    _changed();
  }

  void _goOnline(_Conn conn) {
    final uid = conn.uid!;
    final member = store.members[uid]!;
    final previous = _online[uid];
    if (previous != null && previous != conn) {
      // One live connection per member: the newest is the phone in use.
      _online.remove(uid);
      unawaited(previous.close());
    }
    _online[uid] = conn;
    member.lastSeen = _clock();
    store.markMembers();
    _presence(member, online: true);
    for (final mail in store.mail[uid] ?? const <Mail>[]) {
      conn.send(mail.toEvent());
    }
  }

  void _presence(Member member, {required bool online}) {
    final event = {
      'ev': 'presence',
      'uid': member.uid,
      'online': online,
      'lastSeen': member.lastSeen?.millisecondsSinceEpoch,
    };
    for (final watcher in _watchers[member.uid] ?? const <_Conn>{}) {
      watcher.send(event);
    }
  }

  // ---- requests ----------------------------------------------------------

  Future<void> _handle(_Conn conn, Map<String, dynamic> m) async {
    // Requests carry their number in `q`, leaving `id` free for the
    // request's own use (a mail's id, say).
    final id = m['q'];
    final op = m['op'];
    if (id is! int || op is! String) return;

    void ok([Map<String, dynamic> body = const {}]) =>
        conn.send({'re': id, 'ok': true, ...body});
    void fail(String code) => conn.send({'re': id, 'ok': false, 'err': code});

    final uid = conn.uid!;
    final me = store.members[uid];

    switch (op) {
      case 'ping':
        return ok();
      case 'hello':
        return ok({'member': me?.status.name ?? 'none', 'me': _self(me)});
      case 'join':
        return _join(conn, m, ok, fail);
      case 'leave':
        await remove(uid);
        return;
    }

    if (me == null) return fail('not-member');
    if (!me.active) return fail('pending');

    switch (op) {
      case 'me':
        ok({'me': _self(me)});
      case 'update':
        final name = _text(m['displayName'], 60);
        final about = _text(m['about'], 200);
        final mascot = _text(m['mascot'], 40);
        if (name != null && name.isNotEmpty) me.displayName = name;
        if (about != null) me.about = about;
        if (m.containsKey('mascot')) me.mascot = mascot;
        store.markMembers();
        _changed();
        ok({'me': _self(me)});
      case 'claim':
        final username = _username(m['username']);
        if (username == null) return fail('bad-username');
        if (_taken(username, except: uid)) return fail('taken');
        me.username = username;
        me.pin = _newPin();
        store.markMembers();
        _changed();
        ok({'me': _self(me)});
      case 'rotatePin':
        me.pin = _newPin();
        store.markMembers();
        ok({'me': _self(me)});
      case 'lookup':
        if (!_allowLookup(uid)) return fail('slow-down');
        final username = _username(m['username']);
        final pin = m['pin'];
        final found = username == null || pin is! String
            ? null
            : store.members.values
                  .where((x) => x.active && x.username == username)
                  .firstOrNull;
        // Compared whole, so a wrong PIN and an unknown name look alike.
        if (found == null || found.pin != pin || found.uid == uid) {
          return ok({'profile': null});
        }
        ok({'profile': _profile(found)});
      case 'profile':
        final target = store.members[m['uid']];
        ok({
          'profile': target == null || !target.active ? null : _profile(target),
        });
      case 'watch':
        final uids = (m['uids'] as List? ?? const [])
            .whereType<String>()
            .take(2000)
            .toSet();
        for (final set in _watchers.values) {
          set.remove(conn);
        }
        for (final u in uids) {
          (_watchers[u] ??= {}).add(conn);
        }
        ok({
          'presence': [
            for (final u in uids)
              if (store.members[u] case final x? when x.active)
                {
                  'uid': u,
                  'online': _online.containsKey(u),
                  'lastSeen': x.lastSeen?.millisecondsSinceEpoch,
                },
          ],
        });
      case 'signal':
        final to = m['to'];
        final target = to is String ? _online[to] : null;
        if (target == null) return fail('offline');
        target.send({
          'ev': 'signal',
          'from': uid,
          'type': m['type'],
          'payload': m['payload'],
        });
        ok();
      case 'mail':
        _mail(conn, uid, m, ok, fail);
      case 'ack':
        final ids = (m['ids'] as List? ?? const []).whereType<String>().toSet();
        final box = store.mail[uid];
        if (box != null) {
          final before = box.length;
          box.removeWhere((x) => ids.contains(x.id));
          if (box.isEmpty) store.mail.remove(uid);
          if (box.length != before) {
            store.markMail(uid);
            _changed();
          }
        }
        ok();
      case 'addresses':
        ok({'list': _addresses});
      default:
        fail('unknown-op');
    }
  }

  void _join(
    _Conn conn,
    Map<String, dynamic> m,
    void Function([Map<String, dynamic>]) ok,
    void Function(String) fail,
  ) {
    final uid = conn.uid!;
    final existing = store.members[uid];
    if (existing != null) {
      return ok({'member': existing.status.name, 'me': _self(existing)});
    }
    final username = _username(m['username']);
    if (username == null) return fail('bad-username');
    if (_taken(username)) return fail('taken');
    final code = (m['invite'] as String?)?.trim().toUpperCase();
    final invite = code == null || code.isEmpty ? null : store.invites[code];
    final validInvite = invite != null && invite.usableAt(_clock());
    if (code != null && code.isNotEmpty && !validInvite) {
      return fail('bad-invite');
    }

    final MemberStatus status;
    switch (store.config.policy) {
      case JoinPolicy.open:
        status = MemberStatus.active;
      case JoinPolicy.invite:
        if (!validInvite) return fail('invite-required');
        status = MemberStatus.active;
      case JoinPolicy.approval:
        status = validInvite ? MemberStatus.active : MemberStatus.pending;
    }
    if (validInvite) {
      invite.uses++;
      store.markInvites();
    }
    final member = Member(
      uid: uid,
      publicKey: conn.clientKey!,
      username: username,
      displayName: _text(m['displayName'], 60)?.trim().isNotEmpty == true
          ? _text(m['displayName'], 60)!.trim()
          : username,
      about: _text(m['about'], 200) ?? '',
      mascot: _text(m['mascot'], 40),
      pin: _newPin(),
      status: status,
      joinedAt: _clock(),
      invite: validInvite ? invite.code : null,
    );
    store.members[uid] = member;
    store.markMembers();
    _note(
      'member',
      status == MemberStatus.active
          ? '@$username joined'
          : '@$username asked to join',
    );
    ok({'member': status.name, 'me': _self(member)});
    if (member.active) _goOnline(conn);
  }

  void _mail(
    _Conn conn,
    String from,
    Map<String, dynamic> m,
    void Function([Map<String, dynamic>]) ok,
    void Function(String) fail,
  ) {
    final to = m['to'];
    final id = m['id'];
    final body = m['body'];
    final keep = m['store'] != false;
    if (to is! String || id is! String || body is! String) {
      return fail('bad-request');
    }
    if (id.length > 128 || body.length > maxBody) return fail('too-large');
    final recipient = store.members[to];
    if (recipient == null || !recipient.active || to == from) {
      return fail('unknown');
    }
    final mail = Mail(id: id, from: from, to: to, body: body, at: _clock());
    final live = _online[to];
    if (!keep) {
      if (live == null) return fail('offline');
      live.send(mail.toEvent());
      return ok({'passed': true});
    }
    final box = store.mail[to] ??= [];
    if (box.any((x) => x.id == id && x.from == from)) {
      return ok({'stored': true});
    }
    final used = box.fold(0, (s, x) => s + x.size);
    if (used + mail.size > store.config.quotaMb * 1024 * 1024) {
      return fail('full');
    }
    box.add(mail);
    store.markMail(to);
    live?.send(mail.toEvent());
    _changed();
    ok({'stored': true});
  }

  void _sweepMail() {
    final cutoff = _clock().subtract(
      Duration(days: store.config.retentionDays),
    );
    for (final MapEntry(key: uid, value: box) in store.mail.entries.toList()) {
      final before = box.length;
      box.removeWhere((m) => m.at.isBefore(cutoff));
      if (box.length != before) {
        if (box.isEmpty) store.mail.remove(uid);
        store.markMail(uid);
      }
    }
  }

  bool _allowLookup(String uid) {
    final now = _clock();
    final list = _lookups[uid] ??= [];
    list.removeWhere((t) => now.difference(t) > lookupWindow);
    if (list.length >= lookupsPerWindow) return false;
    list.add(now);
    return true;
  }

  Map<String, dynamic>? _self(Member? m) => m == null
      ? null
      : {
          'uid': m.uid,
          'username': m.username,
          'displayName': m.displayName,
          'about': m.about,
          'mascot': m.mascot,
          'pin': m.pin,
          'status': m.status.name,
        };

  Map<String, dynamic> _profile(Member m) =>
      m.publicProfile(online: _online.containsKey(m.uid));

  bool _taken(String username, {String? except}) => store.members.values.any(
    (x) => x.username == username && x.uid != except,
  );

  static String? _username(Object? raw) {
    if (raw is! String) return null;
    var s = raw.trim().toLowerCase();
    if (s.startsWith('@')) s = s.substring(1);
    return RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(s) ? s : null;
  }

  static String? _text(Object? raw, int max) {
    if (raw is! String) return null;
    return raw.length > max ? raw.substring(0, max) : raw;
  }

  static final Random _random = Random.secure();
  static String _newPin() =>
      List.generate(6, (_) => _random.nextInt(10)).join();
}

class _Conn {
  _Conn(this.server, this.ws, this.remote);

  final ByteServer server;
  final WebSocket ws;
  final String remote;
  LinkCipher? cipher;
  String? clientKey;
  String? uid;
  bool proven = false;
  Timer? timer;
  bool _closed = false;

  Future<void> _inbound = Future.value();
  Future<void> _outbound = Future.value();

  /// Frames from the phone are handled one at a time, in order.
  void run(Future<void> Function() step) {
    _inbound = _inbound.then((_) => step()).catchError((Object _) {});
  }

  /// Frames to the phone are sealed one at a time, so their counters go
  /// out in order.
  void send(Map<String, dynamic> message) {
    final c = cipher;
    if (c == null || _closed) return;
    _outbound = _outbound
        .then((_) async {
          if (_closed) return;
          ws.add(await c.seal(message));
        })
        .catchError((Object _) {});
  }

  bool _closing = false;

  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    timer?.cancel();
    // Whatever was queued — a last "you were removed" — goes out first.
    try {
      await _outbound.timeout(const Duration(seconds: 2));
    } catch (_) {}
    _closed = true;
    try {
      await ws.close();
    } catch (_) {}
    server._closed(this);
  }
}
