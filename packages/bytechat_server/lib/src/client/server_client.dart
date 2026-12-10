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

import 'package:cryptography/cryptography.dart';

import '../protocol/handshake.dart';
import '../protocol/support.dart';

enum LinkState { stopped, connecting, online, waiting }

class ServerError implements Exception {
  const ServerError(this.code);
  final String code;

  @override
  String toString() => 'ServerError($code)';
}

/// A server found on the local network.
typedef FoundServer = ({String serverKey, String name, String address});

/// The phone's connection to its self-hosted server.
///
/// The server is known by its key, not its address. Every address ever
/// heard of — from the link code, from the server when it moves, from
/// contacts, from the local network — is a candidate, and they are tried
/// together, a moment apart; the first to complete the handshake (which
/// proves the key) wins. So a server whose address changed is found again
/// as long as any one way to it still works.
class ServerClient {
  ServerClient({
    required this.identity,
    required this.serverKey,
    List<String> addresses = const [],
    this.onAddresses,
    this.discover = true,
  }) {
    _known.addAll(addresses.where((a) => ServerAddress.parse(a) != null));
  }

  final SimpleKeyPair identity;
  final String serverKey;

  /// Called whenever the address list changes, to save it.
  final void Function(List<String> addresses)? onAddresses;

  /// Whether to look for the server on the local network as well.
  final bool discover;

  static const int maxAddresses = 24;
  static const Duration attemptTimeout = Duration(seconds: 7);
  static const Duration stagger = Duration(milliseconds: 350);
  static const Duration keepAlive = Duration(seconds: 25);
  static const Duration callTimeout = Duration(seconds: 12);

  final List<String> _known = [];
  final StreamController<LinkState> _states = StreamController.broadcast();
  final StreamController<Map<String, dynamic>> _events =
      StreamController.broadcast();

  LinkState _state = LinkState.stopped;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  LinkCipher? _cipher;
  String? _via;
  Map<String, dynamic>? _welcome;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _calls = {};
  Timer? _ping;
  Timer? _retry;
  int _failures = 0;
  bool _running = false;
  Future<void> _outbound = Future.value();
  Future<void> _inbound = Future.value();

  LinkState get state => _state;
  Stream<LinkState> get states => _states.stream;

  /// Server events: mail, presence, signals, address changes, status.
  Stream<Map<String, dynamic>> get events => _events.stream;

  bool get online => _state == LinkState.online;

  /// The address the current connection used.
  String? get via => _via;

  /// What the server said when it let us in.
  Map<String, dynamic>? get welcome => _welcome;

  List<String> get addresses => List.unmodifiable(_known);

  void _set(LinkState state) {
    if (_state == state) return;
    _state = state;
    if (!_states.isClosed) _states.add(state);
  }

  /// Adds addresses heard of elsewhere, most trusted first. They are only
  /// places to try: the handshake decides whether they lead here.
  void addAddresses(Iterable<String> list, {bool front = false}) {
    final fresh = [
      for (final a in list)
        if (ServerAddress.parse(a) != null) a,
    ];
    if (fresh.isEmpty) return;
    final before = List.of(_known);
    if (front) {
      _known.removeWhere(fresh.contains);
      _known.insertAll(0, fresh.toSet());
    } else {
      for (final a in fresh) {
        if (!_known.contains(a)) _known.add(a);
      }
    }
    while (_known.length > maxAddresses) {
      _known.removeLast();
    }
    if (!_same(before, _known)) onAddresses?.call(List.of(_known));
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length &&
      Iterable.generate(a.length).every((i) => a[i] == b[i]);

  Future<void> start() async {
    if (_running) return;
    _running = true;
    unawaited(_connect());
  }

  /// Tries again now, rather than at the next backoff step: the app came
  /// back to the foreground, or the network changed.
  void nudge() {
    if (!_running || _state == LinkState.online) return;
    if (_state == LinkState.connecting) return;
    _retry?.cancel();
    _failures = 0;
    unawaited(_connect());
  }

  Future<void> stop() async {
    _running = false;
    _retry?.cancel();
    await _drop();
    _set(LinkState.stopped);
  }

  Future<void> dispose() async {
    await stop();
    await _states.close();
    await _events.close();
  }

  Future<void> _connect() async {
    if (!_running || _state == LinkState.connecting) return;
    _set(LinkState.connecting);
    final candidates = <String>[..._known];
    if (discover) {
      try {
        for (final found in await ServerClient.discoverOnNetwork(
          serverKey: serverKey,
          wait: const Duration(milliseconds: 700),
        )) {
          candidates.remove(found.address);
          candidates.insert(0, found.address);
        }
      } catch (_) {}
    }
    final won = await _race(candidates);
    if (!_running) {
      await won?.sub.cancel();
      await won?.ws.close();
      return;
    }
    if (won == null) {
      _failures++;
      _set(LinkState.waiting);
      final seconds = min(60, 1 << min(_failures, 6));
      _retry = Timer(Duration(seconds: seconds), () => unawaited(_connect()));
      return;
    }
    _failures = 0;
    _ws = won.ws;
    _sub = won.sub;
    _cipher = won.cipher;
    _via = won.address;
    _welcome = won.welcome;
    addAddresses([won.address], front: true);
    final list = won.welcome['addresses'];
    if (list is List) addAddresses(list.whereType<String>());

    void take(dynamic data) => _inbound = _inbound
        .then((_) => _onFrame(data))
        .catchError((Object _) {});
    won.sub
      ..onData(take)
      ..onDone(_lost)
      ..onError((Object _) => _lost());
    // Anything that arrived between the handshake and now.
    won.early.forEach(take);
    _ping = Timer.periodic(keepAlive, (_) async {
      try {
        await callWithin('ping', const {}, const Duration(seconds: 10));
      } catch (_) {
        _lost();
      }
    });
    _set(LinkState.online);
  }

  /// Tries every candidate, a moment apart, and keeps the first that
  /// proves it is the right server.
  Future<_Won?> _race(List<String> candidates) async {
    if (candidates.isEmpty) return null;
    final result = Completer<_Won?>();
    var pending = candidates.length;
    final losers = <WebSocket>[];

    for (var i = 0; i < candidates.length; i++) {
      final address = candidates[i];
      unawaited(
        Future<void>.delayed(stagger * i, () async {
          if (result.isCompleted) {
            pending--;
            return;
          }
          final attempt = await _attempt(address);
          pending--;
          if (attempt != null) {
            if (result.isCompleted) {
              losers.add(attempt.ws);
              await attempt.sub.cancel();
              await attempt.ws.close();
            } else {
              result.complete(attempt);
            }
          } else if (pending == 0 && !result.isCompleted) {
            result.complete(null);
          }
        }),
      );
    }
    return result.future;
  }

  Future<_Won?> _attempt(String address) async {
    final parsed = ServerAddress.parse(address);
    if (parsed == null) return null;
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        parsed.uri.toString(),
      ).timeout(attemptTimeout);
      final handshake = await ClientHandshake.start(
        identity: identity,
        serverKey: serverKey,
      );
      final first = Completer<List<int>>();
      final early = <dynamic>[];
      // A WebSocket can be listened to once, so this subscription is the
      // one the connection keeps; its handlers are swapped when it wins.
      final sub = ws.listen(
        (data) {
          if (!first.isCompleted && data is List<int>) {
            first.complete(data);
          } else {
            early.add(data);
          }
        },
        onDone: () {
          if (!first.isCompleted) first.completeError('closed');
        },
        onError: (Object e) {
          if (!first.isCompleted) first.completeError(e);
        },
      );
      ws.add(handshake.hello);
      try {
        final frame = await first.future.timeout(attemptTimeout);
        final done = await handshake.finish(frame);
        return _Won(ws, sub, done.cipher, address, done.welcome, early);
      } catch (_) {
        await sub.cancel();
        rethrow;
      }
    } catch (_) {
      try {
        await ws?.close();
      } catch (_) {}
      return null;
    }
  }

  Future<void> _onFrame(dynamic data) async {
    final cipher = _cipher;
    if (cipher == null || data is! List<int>) return;
    final Map<String, dynamic> message;
    try {
      message = await cipher.open(data);
    } catch (_) {
      _lost();
      return;
    }
    final re = message['re'];
    if (re is int) {
      _calls.remove(re)?.complete(message);
      return;
    }
    final ev = message['ev'];
    if (ev == 'addresses' && message['list'] is List) {
      addAddresses((message['list'] as List).whereType<String>(), front: true);
    }
    if (ev is String && !_events.isClosed) _events.add(message);
  }

  /// Sends a request and waits for its answer. Throws [ServerError] with
  /// the server's reason, or `offline` if not connected.
  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic> args = const {},
  ]) => callWithin(op, args, callTimeout);

  Future<Map<String, dynamic>> callWithin(
    String op,
    Map<String, dynamic> args,
    Duration timeout,
  ) async {
    final ws = _ws;
    final cipher = _cipher;
    if (ws == null || cipher == null) throw const ServerError('offline');
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _calls[id] = completer;
    _outbound = _outbound
        .then(
          (_) async => ws.add(await cipher.seal({...args, 'q': id, 'op': op})),
        )
        .catchError((Object _) {});
    try {
      final answer = await completer.future.timeout(timeout);
      if (answer['ok'] != true) {
        throw ServerError(answer['err'] as String? ?? 'failed');
      }
      return answer;
    } on TimeoutException {
      _calls.remove(id);
      throw const ServerError('timeout');
    }
  }

  void _lost() {
    if (_ws == null) return;
    unawaited(_drop());
    if (_running) {
      _set(LinkState.waiting);
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 1), () => unawaited(_connect()));
    }
  }

  Future<void> _drop() async {
    _ping?.cancel();
    _ping = null;
    final ws = _ws;
    _ws = null;
    await _sub?.cancel();
    _sub = null;
    _cipher = null;
    _via = null;
    for (final c in _calls.values) {
      if (!c.isCompleted) c.completeError(const ServerError('offline'));
    }
    _calls.clear();
    try {
      await ws?.close();
    } catch (_) {}
  }

  /// Asks the local network which servers are there. With [serverKey],
  /// only that server answers.
  static Future<List<FoundServer>> discoverOnNetwork({
    String? serverKey,
    Duration wait = const Duration(seconds: 2),
  }) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final found = <String, FoundServer>{};
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null) return;
      final answer = Discovery.readAnswer(d.data);
      if (answer == null) return;
      if (serverKey != null && answer.serverKey != serverKey) return;
      final address = ServerAddress.of(d.address, answer.port);
      found[address] = (
        serverKey: answer.serverKey,
        name: answer.name,
        address: address,
      );
    });
    final query = Discovery.query(serverKey: serverKey);
    try {
      socket.send(query, InternetAddress('255.255.255.255'), Discovery.port);
      // Some networks drop the global broadcast; a loopback copy finds a
      // server on this same machine.
      socket.send(query, InternetAddress.loopbackIPv4, Discovery.port);
    } catch (_) {}
    await Future<void>.delayed(wait);
    socket.close();
    return found.values.toList();
  }
}

class _Won {
  _Won(this.ws, this.sub, this.cipher, this.address, this.welcome, this.early);

  final WebSocket ws;
  final StreamSubscription<dynamic> sub;
  final LinkCipher cipher;
  final String address;
  final Map<String, dynamic> welcome;
  final List<dynamic> early;
}
