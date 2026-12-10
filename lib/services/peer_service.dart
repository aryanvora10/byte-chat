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

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'signaling_service.dart';

class _PeerLink {
  _PeerLink({required this.connection, required this.polite});

  final RTCPeerConnection connection;

  final bool polite;

  RTCDataChannel? channel;
  Completer<bool>? opening;
  bool disposed = false;

  bool get isOpen => channel?.state == RTCDataChannelState.RTCDataChannelOpen;
}

class PeerService {
  PeerService({
    required SignalingService signaling,
    required this.selfUid,
    required this.iceServers,
  }) : _signaling = signaling;

  final SignalingService _signaling;
  final String selfUid;

  static const Duration connectTimeout = Duration(seconds: 8);

  /// STUN and TURN for direct links: Google's public STUN on ByteChat
  /// cloud, the server's own on a self-hosted one.
  final List<Map<String, dynamic>> Function() iceServers;

  Map<String, dynamic> get _iceConfig => {
    'iceServers': iceServers(),
    'sdpSemantics': 'unified-plan',
  };

  final Map<String, _PeerLink> _links = {};
  StreamSubscription<List<Signal>>? _signalSub;

  final Set<String> _handled = {};

  final Map<String, DateTime> _failedAt = {};

  static const Duration retryCooldown = Duration(seconds: 30);

  final StreamController<({String peerUid, Map<String, dynamic> payload})>
  _inbound = StreamController.broadcast();

  Stream<({String peerUid, Map<String, dynamic> payload})> get inbound =>
      _inbound.stream;

  final StreamController<({String peerUid, bool connected})> _connectionEvents =
      StreamController.broadcast();

  Stream<({String peerUid, bool connected})> get connectionEvents =>
      _connectionEvents.stream;

  void _emitConnection(String peerUid, bool connected) {
    if (!_connectionEvents.isClosed) {
      _connectionEvents.add((peerUid: peerUid, connected: connected));
    }
  }

  void start() {
    _signalSub ??= _signaling.incoming(selfUid).listen(_handleSignals);
  }

  Future<void> _handleSignals(List<Signal> signals) async {
    for (final signal in signals) {
      if (!_handled.add(signal.id)) continue;
      try {
        await _applySignal(signal);
      } catch (_) {
      } finally {
        await _signaling.consume(signal.id);
      }
    }
  }

  Future<void> _applySignal(Signal signal) async {
    switch (signal.type) {
      case SignalType.offer:
        final existing = _links[signal.from];
        if (existing != null &&
            existing.opening != null &&
            !existing.polite &&
            existing.connection.signalingState !=
                RTCSignalingState.RTCSignalingStateStable) {
          return;
        }

        final link = await _link(signal.from, polite: true);
        await link.connection.setRemoteDescription(
          RTCSessionDescription(
            signal.payload['sdp'] as String?,
            signal.payload['type'] as String?,
          ),
        );
        final answer = await link.connection.createAnswer();
        await link.connection.setLocalDescription(answer);
        await _signaling.send(
          to: signal.from,
          from: selfUid,
          type: SignalType.answer,
          payload: {'sdp': answer.sdp, 'type': answer.type},
        );

      case SignalType.answer:
        final link = _links[signal.from];
        if (link == null) return;
        if (link.connection.signalingState !=
            RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
          return;
        }
        await link.connection.setRemoteDescription(
          RTCSessionDescription(
            signal.payload['sdp'] as String?,
            signal.payload['type'] as String?,
          ),
        );

      case SignalType.candidate:
        final link = _links[signal.from];
        if (link == null) return;
        await link.connection.addCandidate(
          RTCIceCandidate(
            signal.payload['candidate'] as String?,
            signal.payload['sdpMid'] as String?,
            signal.payload['sdpMLineIndex'] as int?,
          ),
        );
    }
  }

  Future<_PeerLink> _link(String peerUid, {required bool polite}) async {
    final existing = _links[peerUid];
    if (existing != null && !existing.disposed) return existing;

    final connection = await createPeerConnection(_iceConfig);
    final link = _PeerLink(connection: connection, polite: polite);
    _links[peerUid] = link;

    connection.onIceCandidate = (candidate) {
      // Fire and forget, so a failure has to be caught here: with the
      // signalling server unreachable this used to surface as an unhandled
      // exception. A lost candidate only means the link takes another route
      // or times out, which `connect` already handles.
      _signaling
          .send(
            to: peerUid,
            from: selfUid,
            type: SignalType.candidate,
            payload: {
              'candidate': candidate.candidate,
              'sdpMid': candidate.sdpMid,
              'sdpMLineIndex': candidate.sdpMLineIndex,
            },
          )
          .catchError((Object _) {});
    };

    connection.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _completeOpening(link, false);
        _dispose(peerUid);
      }
    };

    connection.onDataChannel = (channel) => _bind(link, peerUid, channel);

    return link;
  }

  void _bind(_PeerLink link, String peerUid, RTCDataChannel channel) {
    link.channel = channel;
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        _completeOpening(link, true);
        _emitConnection(peerUid, true);
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        _emitConnection(peerUid, false);
      }
    };
    channel.onMessage = (message) {
      try {
        final decoded = jsonDecode(message.text) as Map<String, dynamic>;
        _inbound.add((peerUid: peerUid, payload: decoded));
      } catch (_) {}
    };
  }

  void _completeOpening(_PeerLink link, bool success) {
    final opening = link.opening;
    if (opening != null && !opening.isCompleted) {
      opening.complete(success);
    }
  }

  /// Prepares for a fresh round of dialling after the app was away.
  ///
  /// Two things rot while an app is backgrounded. A link can be reported open
  /// long after the connection underneath it died — the state change never
  /// arrives because the process was frozen — so sends vanish until an
  /// acknowledgement times out. And a failure recorded just before going away
  /// keeps its thirty-second backoff, so the first thing the user does on
  /// returning is wait. Clearing both is what makes resuming feel immediate.
  void refresh() {
    _failedAt.clear();
    for (final peerUid in _links.keys.toList()) {
      final link = _links[peerUid];
      if (link == null) continue;
      final state = link.connection.connectionState;
      final healthy =
          link.isOpen &&
          (state == null ||
              state == RTCPeerConnectionState.RTCPeerConnectionStateConnected);
      if (!healthy) _dispose(peerUid);
    }
  }

  Future<bool> connect(String peerUid) async {
    final existing = _links[peerUid];
    if (existing != null && existing.isOpen) return true;
    if (existing?.opening != null) return existing!.opening!.future;

    final failedAt = _failedAt[peerUid];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < retryCooldown) {
      return false;
    }

    final link = await _link(peerUid, polite: selfUid.compareTo(peerUid) > 0);
    final opening = Completer<bool>();
    link.opening = opening;

    try {
      final channel = await link.connection.createDataChannel(
        'chat',
        RTCDataChannelInit()..ordered = true,
      );
      _bind(link, peerUid, channel);

      final offer = await link.connection.createOffer();
      await link.connection.setLocalDescription(offer);
      await _signaling.send(
        to: peerUid,
        from: selfUid,
        type: SignalType.offer,
        payload: {'sdp': offer.sdp, 'type': offer.type},
      );
    } catch (_) {
      _completeOpening(link, false);
      _failedAt[peerUid] = DateTime.now();
      _dispose(peerUid);
      return false;
    }

    final opened = await opening.future.timeout(
      connectTimeout,
      onTimeout: () {
        _dispose(peerUid);
        return false;
      },
    );

    if (opened) {
      _failedAt.remove(peerUid);
    } else {
      _failedAt[peerUid] = DateTime.now();
    }
    return opened;
  }

  Future<bool> send(String peerUid, Map<String, dynamic> payload) async {
    final link = _links[peerUid];
    if (link == null || !link.isOpen) return false;
    try {
      await link.channel!.send(RTCDataChannelMessage(jsonEncode(payload)));
      return true;
    } catch (_) {
      return false;
    }
  }

  bool isConnected(String peerUid) => _links[peerUid]?.isOpen ?? false;

  void _dispose(String peerUid) {
    final link = _links.remove(peerUid);
    if (link == null || link.disposed) return;
    link.disposed = true;
    link.channel?.close();
    link.connection.close();
    _emitConnection(peerUid, false);
  }

  Future<void> dispose() async {
    await _signalSub?.cancel();
    _signalSub = null;
    for (final uid in _links.keys.toList()) {
      _dispose(uid);
    }
    await _inbound.close();
    await _connectionEvents.close();
  }
}
