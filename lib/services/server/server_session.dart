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
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../crypto_service.dart';

/// The server this phone uses, as saved on the phone.
class SavedServer {
  const SavedServer({
    required this.serverKey,
    required this.name,
    required this.addresses,
  });

  factory SavedServer.fromJson(Map<String, dynamic> json) => SavedServer(
    serverKey: json['k'] as String,
    name: json['n'] as String? ?? 'server',
    addresses: [
      for (final a in json['a'] as List? ?? const [])
        if (a is String) a,
    ],
  );

  final String serverKey;
  final String name;
  final List<String> addresses;

  String get fingerprint => serverFingerprint(serverKey);

  Map<String, dynamic> toJson() => {'k': serverKey, 'n': name, 'a': addresses};

  SavedServer withAddresses(List<String> list) =>
      SavedServer(serverKey: serverKey, name: name, addresses: list);
}

/// The phone's standing with its self-hosted server, and the connection
/// to it. Lives for the whole app, joined or not.
class ServerSession extends ChangeNotifier with WidgetsBindingObserver {
  ServerSession(this._crypto, {this.scope = '', this.onServerNamed}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final CryptoService _crypto;

  /// The space's settings prefix: each server space remembers its own.
  final String scope;

  /// Told the server's name whenever one is chosen, so the space can be
  /// called by it.
  final void Function(String name)? onServerNamed;

  String get _serverKey => '${scope}self_hosted_server';
  String get _meKey => '${scope}self_hosted_me';

  SavedServer? server;
  ServerClient? _client;
  StreamSubscription<LinkState>? _stateSub;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  final StreamController<Map<String, dynamic>> _events =
      StreamController.broadcast();

  /// Our uid on any self-hosted server: a hash of our identity key.
  String? uid;

  /// `none`, `pending` or `active`, as the server last said.
  String membership = 'none';

  /// Our own record on the server — handle, name, PIN — kept on the phone
  /// so the app opens without the server.
  Map<String, dynamic>? me;

  bool _loaded = false;
  bool get loaded => _loaded;

  LinkState get state => _client?.state ?? LinkState.stopped;
  bool get online => _client?.online ?? false;
  bool get joined => membership == 'active';
  String? get via => _client?.via;
  List<String> get addresses => _client?.addresses ?? server?.addresses ?? [];

  Stream<Map<String, dynamic>> get events => _events.stream;

  /// What a space not in use has saved: its server, and whether it is a
  /// full member there.
  static Future<({SavedServer server, bool member})?> savedFor(
    String scope,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('${scope}self_hosted_server');
    if (raw == null) return null;
    try {
      final server = SavedServer.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      final me = prefs.getString('${scope}self_hosted_me');
      final status = me == null
          ? null
          : (jsonDecode(me) as Map<String, dynamic>)['status'];
      return (server: server, member: status == 'active');
    } catch (_) {
      return null;
    }
  }

  /// Saves new addresses for a space not in use, heard by its watcher.
  static Future<void> saveAddressesFor(String scope, List<String> list) async {
    final saved = await savedFor(scope);
    if (saved == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '${scope}self_hosted_server',
      jsonEncode(saved.server.withAddresses(list).toJson()),
    );
  }

  Future<void> load() async {
    final pub = await _crypto.publicKey();
    uid = SelfUid.of(pub);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_serverKey);
    if (raw != null) {
      try {
        server = SavedServer.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
    final meRaw = prefs.getString(_meKey);
    if (meRaw != null) {
      try {
        me = jsonDecode(meRaw) as Map<String, dynamic>;
        membership = me?['status'] as String? ?? 'none';
      } catch (_) {}
    }
    _loaded = true;
    notifyListeners();
    if (server != null) await _connect();
  }

  /// Starts using the server in [code], forgetting any other.
  Future<void> choose(ServerLinkCode code) async {
    if (server?.serverKey != code.serverKey) await _forgetMembership();
    server = SavedServer(
      serverKey: code.serverKey,
      name: code.name,
      addresses: code.addresses,
    );
    onServerNamed?.call(code.name);
    await _save();
    await _connect();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final s = server;
    if (s == null) {
      await prefs.remove(_serverKey);
    } else {
      await prefs.setString(_serverKey, jsonEncode(s.toJson()));
    }
  }

  Future<void> _saveMe() async {
    final prefs = await SharedPreferences.getInstance();
    if (me == null) {
      await prefs.remove(_meKey);
    } else {
      await prefs.setString(_meKey, jsonEncode(me));
    }
  }

  Future<void> _forgetMembership() async {
    me = null;
    membership = 'none';
    await _saveMe();
  }

  Future<void> _connect() async {
    final s = server;
    if (s == null) return;
    await _disconnect();
    final client = ServerClient(
      identity: await _crypto.keyPair(),
      serverKey: s.serverKey,
      addresses: s.addresses,
      onAddresses: (list) {
        server = server?.withAddresses(list);
        unawaited(_save());
        notifyListeners();
      },
    );
    _client = client;
    _stateSub = client.states.listen((state) {
      if (state == LinkState.online) unawaited(_greet());
      notifyListeners();
    });
    _eventSub = client.events.listen(_onEvent);
    await client.start();
  }

  Future<void> _disconnect() async {
    await _stateSub?.cancel();
    await _eventSub?.cancel();
    await _client?.dispose();
    _client = null;
  }

  /// The first request on a connection: it proves who we are, and the
  /// answer says where we stand.
  Future<void> _greet() async {
    try {
      final r = await call('hello');
      _take(r);
    } catch (_) {}
  }

  void _take(Map<String, dynamic> r) {
    membership = r['member'] as String? ?? membership;
    final m = r['me'];
    if (m is Map) {
      me = Map<String, dynamic>.from(m);
      unawaited(_saveMe());
    }
    notifyListeners();
  }

  void _onEvent(Map<String, dynamic> event) {
    if (event['ev'] == 'status') {
      final status = event['status'] as String?;
      if (status == 'removed') {
        unawaited(_forgetMembership());
      } else if (status != null) {
        membership = status;
        unawaited(_greet());
      }
      notifyListeners();
    }
    if (!_events.isClosed) _events.add(event);
  }

  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic> args = const {},
  ]) {
    final client = _client;
    if (client == null) throw const ServerError('offline');
    return client.call(op, args);
  }

  /// Joins the chosen server. Throws [ServerError] with the reason.
  Future<String> join({
    required String username,
    required String displayName,
    String? invite,
    String? mascot,
  }) async {
    final r = await call('join', {
      'username': username,
      'displayName': displayName,
      'invite': ?invite,
      'mascot': ?mascot,
    });
    _take(r);
    return membership;
  }

  Future<void> updateMe(Map<String, dynamic> fields) async {
    final r = await call('update', fields);
    _take({'member': membership, ...r});
  }

  Future<void> rotatePin() async =>
      _take({'member': membership, ...await call('rotatePin')});

  Future<void> claim(String username) async => _take({
    'member': membership,
    ...await call('claim', {'username': username}),
  });

  /// Leaves the server: the account there is deleted, and the phone
  /// forgets it.
  Future<void> leave() async {
    try {
      await call('leave');
    } catch (_) {}
    await _disconnect();
    server = null;
    await _save();
    await _forgetMembership();
    notifyListeners();
  }

  /// Adds addresses heard from a contact or typed in by hand.
  void addAddresses(List<String> list, {bool front = false}) =>
      _client?.addAddresses(list, front: front);

  void nudge() => _client?.nudge();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) nudge();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disconnect());
    _events.close();
    super.dispose();
  }
}
