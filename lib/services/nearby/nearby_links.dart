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

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'nearby_crypto.dart';

/// The handshake and session for each Bluetooth connection, apart from the
/// plugin that carries the bytes, so it can be exercised without radios.
///
/// Frames, by first byte:
///
/// * `H` — `{"v":1,"n":nonce,"e":ephemeral}`, sent by both sides on connect;
/// * `I` — `{"p":[proof, …]}`, sent on receiving the other side's `H`;
/// * `M` — `counter(8) ‖ ciphertext ‖ mac`, only once a contact is
///   recognised, under that link's session key.
///
/// A connection that has not recognised a contact within [handshakeTimeout]
/// is dropped, as is one whose proofs match no contact: strangers are never
/// kept connected, and are told nothing.
class NearbyLinks {
  NearbyLinks({
    required NearbyCrypto crypto,
    required this.sendBytes,
    required this.drop,
    this.handshakeTimeout = const Duration(seconds: 10),
  }) : _crypto = crypto;

  final NearbyCrypto _crypto;

  /// Hands bytes to the plugin for one endpoint.
  final Future<bool> Function(String endpoint, Uint8List bytes) sendBytes;

  /// Closes one endpoint's connection.
  final Future<void> Function(String endpoint) drop;

  final Duration handshakeTimeout;

  static const int _hello = 0x48; // H
  static const int _identify = 0x49; // I
  static const int _message = 0x4D; // M
  static const int _maxProofsAccepted = 4096;

  Map<String, String> _keys = const {};
  final Map<String, _Link> _links = {};
  final Map<String, String> _byUid = {};

  final StreamController<String> _linked = StreamController.broadcast();
  final StreamController<String> _unlinked = StreamController.broadcast();
  final StreamController<String> _strangers = StreamController.broadcast();
  final StreamController<({String peerUid, Map<String, dynamic> payload})>
  _inbound = StreamController.broadcast();

  /// A contact recognised and ready to talk.
  Stream<String> get linked => _linked.stream;

  /// A contact's link closed.
  Stream<String> get unlinked => _unlinked.stream;

  /// An endpoint that turned out not to be a contact, never finished the
  /// handshake, or hung up during it. Its connection is gone.
  Stream<String> get strangers => _strangers.stream;

  Stream<({String peerUid, Map<String, dynamic> payload})> get inbound =>
      _inbound.stream;

  Set<String> get linkedUids => Set.unmodifiable(_byUid.keys);

  @visibleForTesting
  Map<String, String> get peerKeysForTest => _keys;

  bool isLinked(String uid) => _byUid.containsKey(uid);

  /// Connections still shaking hands.
  int get handshaking => _links.values.where((l) => l.uid == null).length;

  /// The contacts this phone can recognise and be recognised by: uid → key.
  void setPeerKeys(Map<String, String> keys) {
    final changed = !mapEquals(keys, _keys);
    _keys = Map.unmodifiable(keys);
    if (!changed) return;
    _crypto.forget();
    for (final uid in _byUid.keys.toList()) {
      if (!keys.containsKey(uid)) {
        final endpoint = _byUid[uid]!;
        unawaited(_close(endpoint, notify: true));
      }
    }
  }

  /// A connection to [endpoint] has opened.
  Future<void> opened(String endpoint) async {
    if (_links.containsKey(endpoint)) return;
    final link = _Link(endpoint, NearbyCrypto.randomBytes(16));
    _links[endpoint] = link;
    link.timer = Timer(handshakeTimeout, () => _reject(endpoint));
    await link.run(() async {
      link.ephemeral = await NearbyCrypto.newEphemeral();
      link.ephemeralPublic = await NearbyCrypto.publicBytes(link.ephemeral!);
      await _send(
        endpoint,
        _hello,
        utf8.encode(
          jsonEncode({
            'v': 1,
            'n': base64Encode(link.nonce),
            'e': base64Encode(link.ephemeralPublic!),
          }),
        ),
      );
    });
  }

  /// The connection to [endpoint] has closed.
  void closed(String endpoint) {
    final link = _links.remove(endpoint);
    if (link == null) return;
    link.timer?.cancel();
    final uid = link.uid;
    if (uid == null) {
      // Hung up on mid-handshake: the other side found no contact here.
      if (!_strangers.isClosed) _strangers.add(endpoint);
    } else if (_byUid[uid] == endpoint) {
      _byUid.remove(uid);
      if (!_unlinked.isClosed) _unlinked.add(uid);
    }
  }

  Future<void> received(String endpoint, Uint8List bytes) async {
    final link = _links[endpoint];
    if (link == null || bytes.isEmpty) return;
    await link.run(() async {
      if (!identical(_links[endpoint], link)) return;
      try {
        switch (bytes[0]) {
          case _hello:
            await _onHello(link, bytes.sublist(1));
          case _identify:
            await _onIdentify(link, bytes.sublist(1));
          case _message:
            await _onMessage(link, bytes.sublist(1));
        }
      } catch (e) {
        debugPrint('Nearby: bad frame from $endpoint — $e');
        await _reject(endpoint);
      }
    });
  }

  Future<void> _onHello(_Link link, List<int> body) async {
    if (link.theirNonce != null) return;
    final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    final nonce = base64Decode(json['n'] as String);
    final ephemeral = base64Decode(json['e'] as String);
    if (nonce.length != NearbyCrypto.nonceLength ||
        ephemeral.length != NearbyCrypto.ephemeralLength) {
      throw const FormatException('Malformed hello');
    }
    link.theirNonce = nonce;
    link.theirEphemeral = ephemeral;
    final proofs = await _crypto.proofsFor(
      _keys.values,
      myNonce: link.nonce,
      theirNonce: nonce,
      myEphemeral: link.ephemeralPublic!,
      theirEphemeral: ephemeral,
    );
    await _send(
      link.endpoint,
      _identify,
      utf8.encode(jsonEncode({'p': proofs.map(base64Encode).toList()})),
    );
  }

  Future<void> _onIdentify(_Link link, List<int> body) async {
    if (link.uid != null) return;
    final theirNonce = link.theirNonce;
    final theirEphemeral = link.theirEphemeral;
    if (theirNonce == null || theirEphemeral == null) {
      throw const FormatException('Proofs before hello');
    }
    final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    final raw = json['p'] as List;
    if (raw.length > _maxProofsAccepted) {
      throw const FormatException('Too many proofs');
    }
    final proofs = [for (final p in raw) base64Decode(p as String)];
    final uid = await _crypto.identify(
      proofs,
      _keys,
      theirNonce: theirNonce,
      myNonce: link.nonce,
      theirEphemeral: theirEphemeral,
      myEphemeral: link.ephemeralPublic!,
    );
    if (uid == null) {
      await _reject(link.endpoint);
      return;
    }
    link.keys = await NearbyCrypto.session(
      pairKey: await _crypto.pairKey(_keys[uid]!),
      myEphemeral: link.ephemeral!,
      myEphemeralPublic: link.ephemeralPublic!,
      theirEphemeral: theirEphemeral,
      myNonce: link.nonce,
      theirNonce: theirNonce,
    );
    // The one-off key has done its job; dropping it is the forward secrecy.
    link.ephemeral = null;
    link.uid = uid;
    link.timer?.cancel();

    // Both phones may have dialled at once, leaving two links to the same
    // contact. Both sides keep the one whose nonces sort first, so they
    // agree without another round trip.
    final existing = _byUid[uid];
    if (existing != null && existing != link.endpoint) {
      final other = _links[existing];
      if (other != null && NearbyCrypto.compareBytes(other.id, link.id) <= 0) {
        await _close(link.endpoint, notify: false);
        return;
      }
      _byUid[uid] = link.endpoint;
      await _close(existing, notify: false);
      return;
    }
    _byUid[uid] = link.endpoint;
    if (!_linked.isClosed) _linked.add(uid);
  }

  Future<void> _onMessage(_Link link, List<int> body) async {
    final keys = link.keys;
    final uid = link.uid;
    if (keys == null || uid == null) return;
    if (body.length < 8) throw const FormatException('Short message');
    final counter = ByteData.sublistView(
      Uint8List.fromList(body.sublist(0, 8)),
    ).getUint64(0);
    // Nearby delivers in order, so anything not strictly newer is a replay.
    if (counter <= link.received) {
      throw const FormatException('Replayed frame');
    }
    final clear = await NearbyCrypto.decrypt(
      keys.receive,
      counter,
      body.sublist(8),
    );
    link.received = counter;
    final payload = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    if (!_inbound.isClosed) _inbound.add((peerUid: uid, payload: payload));
  }

  /// Sends [payload] to a linked contact. False if not in range.
  Future<bool> send(String uid, Map<String, dynamic> payload) async {
    final endpoint = _byUid[uid];
    final link = endpoint == null ? null : _links[endpoint];
    final keys = link?.keys;
    if (link == null || keys == null) return false;
    final counter = ++link.sent;
    final sealed = await NearbyCrypto.encrypt(
      keys.send,
      counter,
      utf8.encode(jsonEncode(payload)),
    );
    final head = ByteData(8)..setUint64(0, counter);
    return _send(link.endpoint, _message, [
      ...head.buffer.asUint8List(),
      ...sealed,
    ]);
  }

  Future<bool> _send(String endpoint, int type, List<int> body) =>
      sendBytes(endpoint, Uint8List.fromList([type, ...body]));

  Future<void> _reject(String endpoint) async {
    final link = _links[endpoint];
    if (link == null || link.uid != null) return;
    await _close(endpoint, notify: false);
    if (!_strangers.isClosed) _strangers.add(endpoint);
  }

  Future<void> _close(String endpoint, {required bool notify}) async {
    final link = _links.remove(endpoint);
    link?.timer?.cancel();
    final uid = link?.uid;
    if (uid != null && _byUid[uid] == endpoint) {
      _byUid.remove(uid);
      if (notify && !_unlinked.isClosed) _unlinked.add(uid);
    }
    try {
      await drop(endpoint);
    } catch (_) {}
  }

  Future<void> dispose() async {
    for (final link in _links.values) {
      link.timer?.cancel();
    }
    _links.clear();
    _byUid.clear();
    await _linked.close();
    await _unlinked.close();
    await _strangers.close();
    await _inbound.close();
  }
}

class _Link {
  _Link(this.endpoint, this.nonce);

  final String endpoint;
  final Uint8List nonce;
  SimpleKeyPair? ephemeral;
  Uint8List? ephemeralPublic;
  List<int>? theirNonce;
  List<int>? theirEphemeral;
  NearbySessionKeys? keys;
  String? uid;
  Timer? timer;
  int sent = 0;
  int received = 0;

  /// Frames on one link are handled one at a time, in order.
  Future<void> _tail = Future.value();

  Future<void> run(Future<void> Function() step) {
    final next = _tail.then((_) => step());
    _tail = next.catchError((Object _) {});
    return next;
  }

  /// The same on both phones: both nonces, lowest first.
  List<int> get id {
    final theirs = theirNonce ?? const <int>[];
    return NearbyCrypto.compareBytes(nonce, theirs) < 0
        ? [...nonce, ...theirs]
        : [...theirs, ...nonce];
  }
}
