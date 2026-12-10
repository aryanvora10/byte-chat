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

import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';

import '../utils/settings.dart';
import 'crypto_service.dart';
import 'nearby/nearby_crypto.dart';
import 'nearby/nearby_links.dart';

/// What the Bluetooth side is doing, for the screens that show it.
@immutable
class NearbyState {
  const NearbyState({
    this.running = false,
    this.status = 'Not started',
    this.linked = const {},
    this.others = 0,
    this.searching = false,
    this.blocked = false,
  });

  final bool running;
  final String status;

  /// Contacts in range, recognised and linked.
  final Set<String> linked;

  /// ByteChat phones in range that are not contacts. Nothing about them is
  /// known beyond that they exist.
  final int others;

  /// A manual search is under way.
  final bool searching;

  /// Permission was refused.
  final bool blocked;

  NearbyState copyWith({
    bool? running,
    String? status,
    Set<String>? linked,
    int? others,
    bool? searching,
    bool? blocked,
  }) => NearbyState(
    running: running ?? this.running,
    status: status ?? this.status,
    linked: linked ?? this.linked,
    others: others ?? this.others,
    searching: searching ?? this.searching,
    blocked: blocked ?? this.blocked,
  );
}

/// Bluetooth (and Wi-Fi Direct) links to contacts in range, through Google
/// Nearby Connections.
///
/// The phone advertises a random name that changes every
/// [_rotateEvery] — never its uid, username or key. Phones that find each
/// other connect, and the handshake in [NearbyLinks] lets two contacts
/// recognise each other while telling a stranger nothing; strangers are
/// disconnected at once and not dialled again for [_strangerCooldown].
class NearbyTransport {
  NearbyTransport({required CryptoService crypto, required this.selfUid}) {
    _links = NearbyLinks(
      crypto: NearbyCrypto(crypto.keyPair),
      sendBytes: _sendBytes,
      drop: _disconnect,
    );
    _links.linked.listen((_) => _publish());
    _links.unlinked.listen((_) => _publish());
    _links.strangers.listen(_onStranger);
  }

  final String selfUid;

  static const String serviceId = 'com.bytechat.link';
  static const Strategy strategy = Strategy.P2P_CLUSTER;

  /// Advertised names start with this, so phones running an older version
  /// (which advertised uids) are left alone.
  static const String _namePrefix = 'b2';
  static const Duration _rotateEvery = Duration(minutes: 20);
  static const Duration _strangerCooldown = Duration(minutes: 15);
  static const Duration _searchFor = Duration(seconds: 25);

  /// Connections open at once, linked or shaking hands. Nearby's cluster
  /// strategy copes with a handful; more drains the battery for little.
  static const int _maxConnections = 8;

  /// The phone whose name sorts lower dials; the other waits this long
  /// before dialling itself, in case the first could not.
  static const Duration _fallbackDial = Duration(seconds: 8);

  late final NearbyLinks _links;
  late final Nearby _nearby = Nearby();
  final Random _random = Random.secure();

  String _name = '';
  bool _started = false;
  bool _starting = false;
  Timer? _rotation;
  Timer? _searchEnd;

  /// Endpoints in range: id → their advertised name and when last seen.
  final Map<String, ({String name, DateTime seen})> _found = {};

  /// Endpoints connected or being connected.
  final Set<String> _connected = {};
  final Set<String> _dialling = {};

  /// Advertised names found to be strangers, and when.
  final Map<String, DateTime> _cooldown = {};

  final ValueNotifier<NearbyState> state = ValueNotifier(const NearbyState());

  Stream<String> get linked => _links.linked;

  Stream<({String peerUid, Map<String, dynamic> payload})> get inbound =>
      _links.inbound;

  bool get isRunning => _started;

  bool canReach(String peerUid) => _links.isLinked(peerUid);

  Set<String> get nearbyUids => _links.linkedUids;

  /// The contacts this phone can recognise over the air: uid → pinned key.
  void setPeerKeys(Map<String, String> keys) => _links.setPeerKeys(keys);

  void _status(String status) {
    debugPrint('Nearby: $status');
    state.value = state.value.copyWith(status: status);
  }

  void _publish() {
    final linkedEndpoints = _links.linkedUids.length;
    final strangersInRange = _found.entries
        .where((e) => _cooldown.containsKey(e.value.name))
        .length;
    // Endpoints in range that are not, or not yet, known to be contacts.
    final others = max(
      strangersInRange,
      _found.length - linkedEndpoints - _dialling.length,
    );
    state.value = state.value.copyWith(
      running: _started,
      linked: _links.linkedUids,
      others: max(0, others),
    );
  }

  String _newName() {
    final bytes = List.generate(8, (_) => _random.nextInt(256));
    return _namePrefix +
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> start() async {
    if (_started || _starting) return;
    if (kIsWeb || !Platform.isAndroid) {
      _status('Not available on this platform');
      return;
    }
    _starting = true;
    _status('Starting…');
    try {
      if (!await _ensurePermissions()) {
        state.value = state.value.copyWith(blocked: true);
        _status('Blocked — allow Nearby devices (or Location) in settings');
        return;
      }
      state.value = state.value.copyWith(blocked: false);
      _name = _newName();
      await _advertise();
      await _discover();
      _started = true;
      _rotation?.cancel();
      _rotation = Timer.periodic(_rotateEvery, (_) => _rotate());
      _status('Looking for contacts in range');
      _publish();
    } catch (e) {
      await stop();
      _status('Could not start — $e');
    } finally {
      _starting = false;
    }
  }

  Future<void> _advertise() => _nearby.startAdvertising(
    _name,
    strategy,
    serviceId: serviceId,
    onConnectionInitiated: _onConnectionInitiated,
    onConnectionResult: _onConnectionResult,
    onDisconnected: _onDisconnected,
  );

  Future<void> _discover() => _nearby.startDiscovery(
    _name,
    strategy,
    serviceId: serviceId,
    onEndpointFound: _onEndpointFound,
    onEndpointLost: _onEndpointLost,
  );

  /// A new advertised name, so a phone cannot be followed by its name.
  /// Existing links stay up.
  Future<void> _rotate() async {
    if (!_started) return;
    try {
      await _nearby.stopAdvertising();
      _name = _newName();
      await _advertise();
    } catch (e) {
      debugPrint('Nearby: could not rotate name — $e');
    }
  }

  /// Looks again, now: forgets which phones were strangers, restarts
  /// discovery under a fresh name, and dials everything in range.
  Future<void> search() async {
    if (!_started) {
      await start();
      if (!_started) return;
    }
    _cooldown.clear();
    state.value = state.value.copyWith(searching: true);
    _status('Searching…');
    _searchEnd?.cancel();
    _searchEnd = Timer(_searchFor, () {
      state.value = state.value.copyWith(searching: false);
      final n = _links.linkedUids.length;
      _status(
        n == 0
            ? 'No contacts in range'
            : '$n contact${n == 1 ? '' : 's'} in range',
      );
    });
    try {
      await _nearby.stopDiscovery();
    } catch (_) {}
    _found.removeWhere((id, _) => !_connected.contains(id));
    await _rotate();
    try {
      await _discover();
    } catch (e) {
      _status('Could not search — $e');
    }
    _publish();
  }

  Future<bool> _ensurePermissions() async {
    final results =
        await <Permission>[
          Permission.bluetoothScan,
          Permission.bluetoothAdvertise,
          Permission.bluetoothConnect,
          Permission.nearbyWifiDevices,
          Permission.location,
        ].request().timeout(
          const Duration(minutes: 2),
          onTimeout: () => <Permission, PermissionStatus>{},
        );
    bool granted(Permission p) => results[p]?.isGranted ?? false;
    final modern =
        granted(Permission.bluetoothScan) &&
        granted(Permission.bluetoothAdvertise) &&
        granted(Permission.bluetoothConnect);
    return modern || granted(Permission.location);
  }

  bool _cooling(String name) {
    final at = _cooldown[name];
    if (at == null) return false;
    if (DateTime.now().difference(at) > _strangerCooldown) {
      _cooldown.remove(name);
      return false;
    }
    return true;
  }

  void _onEndpointFound(String id, String name, String _) {
    if (!name.startsWith(_namePrefix) || name == _name) return;
    _found[id] = (name: name, seen: DateTime.now());
    _publish();
    unawaited(_consider(id));
  }

  void _onEndpointLost(String? id) {
    if (id == null) return;
    _found.remove(id);
    _publish();
  }

  /// Dials [id] if that is worth doing.
  Future<void> _consider(String id) async {
    final found = _found[id];
    if (found == null || !_started) return;
    if (_connected.contains(id) || _dialling.contains(id)) return;
    if (_cooling(found.name)) return;
    if (_connected.length + _dialling.length >= _maxConnections) return;
    final searching = state.value.searching;
    if (!searching && !await AppSettings.nearbyAutoLink()) return;

    if (_name.compareTo(found.name) > 0) {
      // Theirs to dial. Give them a moment, then dial anyway.
      await Future<void>.delayed(
        _fallbackDial + Duration(milliseconds: _random.nextInt(3000)),
      );
      if (_connected.contains(id) || _dialling.contains(id)) return;
      if (!_found.containsKey(id)) return;
    }
    await _dial(id);
  }

  Future<void> _dial(String id) async {
    _dialling.add(id);
    _publish();
    try {
      await _nearby.requestConnection(
        _name,
        id,
        onConnectionInitiated: _onConnectionInitiated,
        onConnectionResult: _onConnectionResult,
        onDisconnected: _onDisconnected,
      );
    } catch (e) {
      // Usually the other phone dialled us at the same moment.
      debugPrint('Nearby: dial failed — $e');
      _dialling.remove(id);
      _publish();
    }
  }

  Future<void> _onConnectionInitiated(String id, ConnectionInfo info) async {
    final known = _connected.contains(id) || _dialling.contains(id);
    if (!known && _connected.length + _dialling.length >= _maxConnections) {
      try {
        await _nearby.rejectConnection(id);
      } catch (_) {}
      return;
    }
    _dialling.add(id);
    try {
      await _nearby.acceptConnection(id, onPayLoadRecieved: _onPayload);
    } catch (e) {
      debugPrint('Nearby: accept failed — $e');
      _dialling.remove(id);
    }
  }

  Future<void> _onConnectionResult(String id, Status status) async {
    _dialling.remove(id);
    if (status != Status.CONNECTED) {
      _publish();
      return;
    }
    _connected.add(id);
    _publish();
    await _links.opened(id);
  }

  void _onDisconnected(String id) {
    _connected.remove(id);
    _dialling.remove(id);
    _links.closed(id);
    _publish();
  }

  Future<void> _onPayload(String id, Payload payload) async {
    final bytes = payload.bytes;
    if (payload.type != PayloadType.BYTES || bytes == null) return;
    if (!_connected.contains(id)) return;
    await _links.received(id, bytes);
  }

  void _onStranger(String id) {
    final name = _found[id]?.name;
    if (name != null) _cooldown[name] = DateTime.now();
    _publish();
  }

  Future<bool> _sendBytes(String id, Uint8List bytes) async {
    try {
      await _nearby.sendBytesPayload(id, bytes);
      return true;
    } catch (e) {
      debugPrint('Nearby: send failed — $e');
      return false;
    }
  }

  Future<void> _disconnect(String id) async {
    _connected.remove(id);
    _dialling.remove(id);
    try {
      await _nearby.disconnectFromEndpoint(id);
    } catch (_) {}
    _publish();
  }

  /// Sends [payload] to a contact in range, under that link's session key.
  /// False if they are not linked right now.
  Future<bool> send({
    required String peerUid,
    required Map<String, dynamic> payload,
  }) async {
    if (!_started) return false;
    try {
      return await _links.send(peerUid, payload);
    } catch (e) {
      debugPrint('Nearby: could not send — $e');
      return false;
    }
  }

  Future<void> stop() async {
    _started = false;
    _rotation?.cancel();
    _searchEnd?.cancel();
    for (final id in _connected.toList()) {
      _links.closed(id);
    }
    _found.clear();
    _connected.clear();
    _dialling.clear();
    state.value = state.value.copyWith(
      running: false,
      searching: false,
      linked: const {},
      others: 0,
      status: 'Stopped',
    );
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _nearby.stopDiscovery();
    } catch (_) {}
    try {
      await _nearby.stopAdvertising();
    } catch (_) {}
    try {
      await _nearby.stopAllEndpoints();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stop();
    await _links.dispose();
    state.dispose();
  }
}
