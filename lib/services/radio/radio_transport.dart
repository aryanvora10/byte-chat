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
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../crypto_service.dart';
import 'radio_crypto.dart';
import 'radio_link.dart';

/// A peer proven to be on the air, and the keys we share with them.
class RadioSession {
  RadioSession._({
    required this.peerUid,
    required this.initiator,
    required RadioSessionKeys keys,
    required DateTime now,
    required Duration keepalive,
  }) : _keys = keys,
       establishedAt = now,
       lastHeard = now,
       _keepalive = keepalive;

  final String peerUid;

  /// Whether we sent the hello that started it.
  final bool initiator;
  final DateTime establishedAt;
  DateTime lastHeard;
  int? rssi;

  final RadioSessionKeys _keys;
  final Duration _keepalive;

  int _sendCounter = 0;
  int _receiveMax = -1;
  final Set<int> _recent = {};

  DateTime? _pingSentAt;
  int _pingTries = 0;

  /// Added to retry waits. Without it both ends retried on the same clock,
  /// and their retries collided with each other every time.
  Duration _retryJitter = Duration.zero;
  final Map<int, DateTime> _ackedAt = {};

  /// Set on re-attaching a link, to re-prove the session promptly rather than
  /// trusting it across however long the link was down.
  bool _probeSoon = false;

  static const int _replayWindow = 64;

  /// Accepts each counter once.
  ///
  /// A window rather than a strict high-water mark, because frames are
  /// encrypted when queued but sent in priority order: a reply can overtake
  /// data queued before it, and a strict check would reject the data.
  bool _accept(int counter) {
    if (counter > _receiveMax) {
      _receiveMax = counter;
      _recent
        ..add(counter)
        ..removeWhere((c) => c <= _receiveMax - _replayWindow);
      return true;
    }
    if (_receiveMax - counter >= _replayWindow) return false;
    return _recent.add(counter);
  }
}

/// ByteChat over a LoRa bridge.
///
/// A radio is a broadcast medium: every board in range hears every packet.
/// What this class controls is what those packets are, and when they go.
///
/// ## What goes out
///
/// Nothing readable, and nothing unauthenticated. A hello and its answer are
/// sealed to pinned identity keys and carry fresh challenges; both challenges
/// together derive a session key that only the two identity holders can
/// compute. Every frame after that — pings and data alike — is encrypted and
/// authenticated under it, with a counter that makes a recorded frame useless
/// to replay. Presence therefore cannot be forged: an attacker can replay a
/// hello, but cannot read the answer, so cannot produce a single frame the
/// session will accept.
///
/// Sessions have **forward secrecy**: their keys depend on one-off X25519
/// keys discarded when the session is replaced, and a session is replaced
/// every half hour. A private key stolen later opens recorded handshakes but
/// not the conversations under them.
///
/// Frames carry **no identity**, only a short tag derived from a secret the
/// two contacts share. Tags differ for each pair of people and change every
/// 15 minutes, so a listener cannot tell who is talking, link one pair to
/// another, or follow a device from one day to the next.
///
/// What remains visible is what no encryption can hide on a shared channel:
/// that frames were sent, when, how large, and from roughly where.
///
/// ## When it goes
///
/// The radio is half duplex and the board is simple, and the earlier version
/// of this class lost most of its frames by ignoring both:
///
/// * **One frame at a time.** Everything goes through a single queue, and the
///   next line is written only once the board echoes that the previous one
///   has left the antenna. Writing sooner overflowed the board's serial
///   buffer, split the line, and put garbage on the air.
/// * **One open question at a time.** After a hello or ping, further hails
///   wait for the answer window to close, because a board that is
///   transmitting cannot hear the answer it just asked for. Replies and data
///   are never held back by this.
/// * **Hails back off per contact**, so contacts who are not on the air stop
///   costing airtime, and snap back to fast the moment they are heard.
/// * **Crossed hellos are settled by key order** instead of producing two
///   competing sessions.
/// * **Data is acknowledged and retransmitted** at the radio layer, so a
///   collision costs a few seconds rather than a message-layer retry.
/// * **Sessions are kept alive by pings**, so a peer that walked away or
///   restarted is noticed within a minute or two, and a peer that restarted
///   is hailed as soon as it sends something we cannot open.
class RadioTransport {
  RadioTransport({
    required CryptoService crypto,
    required this.selfUid,
    DateTime Function()? now,
    Random? random,
  }) : _crypto = RadioCrypto(crypto.keyPair),
       _now = now ?? DateTime.now,
       _random = random ?? Random.secure();

  final RadioCrypto _crypto;
  final String selfUid;
  final DateTime Function() _now;
  final Random _random;
  final Random _secure = Random.secure();

  /// Wire version. Frames from another version are reported, not misparsed.
  static const String version = 'B3';

  /// Base64 characters of payload per frame.
  ///
  /// Bounded by the firmware, which reads a serial line into 250 characters:
  /// 199 plus the 23-character header and the 22-character send wrapper is
  /// 244. A handshake frame and a typical short message each fit in one
  /// packet, measured in `test/radio_frame_size_test.dart`.
  static const int chunkSize = 199;

  /// `B3|tag|T|id|i|n|` — fixed, because chunk numbers are single digits.
  static const int headerLength = 23;
  static const int maxChunks = 9;

  /// How long one set of routing tags lasts. Both phones derive tags from
  /// their own clocks and accept the windows either side, so they agree while
  /// their clocks are within about this much of each other.
  static const Duration tagWindow = Duration(minutes: 15);

  /// A session is replaced after this, which bounds how much a key captured
  /// from a live phone could ever decrypt.
  static const Duration rekeyAfter = Duration(minutes: 30);

  /// After a rekey, frames already in flight under the old keys are still
  /// accepted for this long.
  static const Duration _previousGrace = Duration(seconds: 60);

  static const Duration sessionTimeout = Duration(minutes: 3);
  static const Duration keepaliveAfter = Duration(seconds: 50);
  static const int maxPingTries = 3;

  /// With a random, growing pause between them (see [send]).
  static const int maxDataTries = 5;
  static const Duration maxHailBackoff = Duration(seconds: 60);

  static const Duration _tickInterval = Duration(milliseconds: 250);
  static const Duration _pendingLifetime = Duration(seconds: 60);
  static const Duration _reassemblyTimeout = Duration(seconds: 60);
  static const Duration _sendTimeout = Duration(seconds: 30);

  /// `{"t":"send","text":""}` around every line written to the board.
  static const int wrapperLength = 22;

  /// The board prefixes each packet with `NODE-xxx|`.
  static const int _nodePrefixLength = 9;

  static const int _priorityReply = 0;
  static const int _priorityData = 1;
  static const int _priorityPing = 2;
  static const int _priorityHello = 3;

  final _inbound =
      StreamController<
        ({String peerUid, Map<String, dynamic> payload})
      >.broadcast();
  final _linked = StreamController<String>.broadcast();

  Stream<({String peerUid, Map<String, dynamic> payload})> get inbound =>
      _inbound.stream;

  /// Emits a peer uid whenever a session is established.
  Stream<String> get linked => _linked.stream;

  final ValueNotifier<String> status = ValueNotifier('Not connected');

  /// Recent protocol events, newest last. A radio failure is invisible by
  /// nature, so this is the only way to see from a phone what happened.
  final ValueNotifier<List<String>> log = ValueNotifier(const []);

  RadioLink? _link;
  StreamSubscription<RadioFrame>? _frameSub;
  StreamSubscription<RadioLinkState>? _stateSub;
  Timer? _ticker;
  bool _ready = false;

  final Map<String, _Peer> _peers = {};
  final Map<String, _Reassembly> _partial = {};

  final List<_Outgoing> _queue = [];
  bool _pumping = false;
  int _echoMisses = 0;

  /// Hails wait until this passes, so we are listening when the answer comes.
  DateTime? _quietUntil;
  String? _awaitingFrom;

  /// Nothing is sent until this passes: someone is mid-way through a
  /// multi-part message and our transmission would cut it off.
  DateTime _holdUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// When new data may start, as opposed to replies.
  /// Set to a random whole number of frame-lengths after anything is heard.
  DateTime _dataHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Contention slots after channel activity. Two phones with data waiting
  /// both heard the same frame; replying a fixed 0.2–0.5 s later put them
  /// on the air together every time ("ack heard, next message out" on one
  /// side, "retry" on the other). A slot is the longest frame plus margin,
  /// so different slots never overlap.
  static const int _contentionSlots = 4;

  Duration _contention() {
    final longest = headerLength + chunkSize + _nodePrefixLength;
    final slot = airtimeMs(longest, _spreadFactor) + 300;
    // At least one slot: whoever just had its data acknowledged goes in
    // slot zero (see the 'K' case), and the rest stay out of its way.
    return Duration(
      milliseconds: slot * (1 + _random.nextInt(_contentionSlots)),
    );
  }

  /// Frames are handled strictly in arrival order. Handlers await crypto, and
  /// letting two interleave raced on session state.
  Future<void> _inboundChain = Future.value();

  RadioLink? get link => _link;
  bool get isConnected => _link?.isConnected ?? false;

  List<RadioSession> get sessions => isConnected
      ? [
          for (final peer in _peers.values)
            if (_isLive(peer.session)) peer.session!,
        ]
      : const [];

  /// The only way a message reaches the air: the peer has completed the
  /// handshake and has been heard from recently.
  bool canReach(String peerUid) =>
      isConnected && _isLive(_peers[peerUid]?.session);

  RadioSession? sessionFor(String peerUid) {
    final session = _peers[peerUid]?.session;
    return isConnected && _isLive(session) ? session : null;
  }

  bool _isLive(RadioSession? session) =>
      session != null && _now().difference(session.lastHeard) < sessionTimeout;

  int _windowAt(DateTime time) =>
      time.millisecondsSinceEpoch ~/ tagWindow.inMilliseconds;

  int get _window => _windowAt(_now());

  /// How long a packet of [bytes] occupies the air, in milliseconds, at 125
  /// kHz bandwidth and coding rate 4/5 with an explicit header.
  static int airtimeMs(int bytes, int spreadFactor) {
    final sf = spreadFactor.clamp(6, 12);
    final symbolMs = (1 << sf) / 125.0;
    final payloadSymbols =
        8 + max(0, ((8 * bytes - 4 * sf + 28 + 16) / (4 * sf)).ceil()) * 5;
    return ((payloadSymbols + 12.25) * symbolMs).ceil();
  }

  /// Characters on the air for a blob of [bytes], including the header.
  @visibleForTesting
  static int frameLengthFor(int bytes) {
    final text = 4 * ((bytes + 2) ~/ 3);
    final chunks = (text / chunkSize).ceil();
    return text + chunks * headerLength;
  }

  static int _chunksFor(int bytes) =>
      (4 * ((bytes + 2) ~/ 3) / chunkSize).ceil();

  int get _spreadFactor => _link?.spreadFactor ?? 9;

  /// How long to wait for an answer before assuming it is not coming.
  Duration get replyWindow {
    final longest = headerLength + chunkSize + _nodePrefixLength;
    return Duration(milliseconds: airtimeMs(longest, _spreadFactor) * 2 + 2500);
  }

  // ---- link lifecycle ---------------------------------------------------

  Future<void> attach(RadioLink link) async {
    await detach();
    _link = link;
    _frameSub = link.frames.listen((frame) {
      _inboundChain = _inboundChain
          .then((_) => _onFrame(frame))
          .catchError((Object e) => debugPrint('Radio: rx failed: $e'));
    });
    _stateSub = link.states.listen(_onLinkState);
    await link.connect();
  }

  void _onLinkState(RadioLinkState state) {
    final link = _link;
    if (link == null) return;
    switch (state) {
      case RadioLinkState.connected:
        // The board's info reply re-emits `connected` to repaint the header;
        // everything below must happen once per attachment, not per repaint.
        if (_ready) {
          _updateStatus();
          return;
        }
        _ready = true;
        unawaited(_logIdentity());
        final now = _now();
        for (final peer in _peers.values) {
          peer
            ..hailAttempts = 0
            ..hailSentAt = null
            ..nextHailAt = now.add(_jitter(200, 2500));
          peer.session?._probeSoon = true;
        }
        _ticker?.cancel();
        _ticker = Timer.periodic(_tickInterval, (_) => _tick());
        _updateStatus();
      case RadioLinkState.connecting:
        _ready = false;
        _setStatus('Connecting to ${link.target}…');
      case RadioLinkState.failed:
        _stopLink();
        _setStatus('Could not reach ${link.target}');
      case RadioLinkState.idle:
        _stopLink();
        _setStatus('Not connected');
    }
  }

  void _stopLink() {
    _ready = false;
    _ticker?.cancel();
    _ticker = null;
    _failQueue();
    _partial.clear();
    _quietUntil = null;
    _awaitingFrom = null;
  }

  /// Sessions survive a detach. The far end still holds them, so a USB cable
  /// wiggle should not cost a handshake; they are re-proven with a ping on
  /// the next attach and dropped if that goes unanswered.
  Future<void> detach() async {
    _stopLink();
    unawaited(_frameSub?.cancel());
    _frameSub = null;
    unawaited(_stateSub?.cancel());
    _stateSub = null;
    final link = _link;
    _link = null;
    await link?.disconnect();
    link?.dispose();
    _setStatus('Not connected');
  }

  /// Tells the transport which contacts it may talk to, with their pinned
  /// keys. Only pinned keys belong here: the radio has no second channel to
  /// check a key against.
  ///
  /// Merged, never rebuilt. This is called on every database change, and the
  /// previous version cleared the map while a hail loop was iterating it,
  /// which threw and silently abandoned the round.
  void setPeerKeys(Map<String, String> keys) {
    final now = _now();
    for (final entry in keys.entries) {
      if (entry.key == selfUid || entry.value.isEmpty) continue;
      final existing = _peers[entry.key];
      if (existing == null) {
        _peers[entry.key] = _Peer(
          uid: entry.key,
          key: entry.value,
          pair: _pairFor(entry.value),
          nextHailAt: now.add(_jitter(300, 2500)),
        );
      } else if (existing.key != entry.value) {
        // A different identity under the same uid. Nothing agreed with the
        // old one may carry over, including the tags.
        existing
          ..key = entry.value
          ..pair = _pairFor(entry.value);
        _forget(existing, 'their key changed');
      }
    }
    for (final uid in _peers.keys.toList()) {
      if (!keys.containsKey(uid)) {
        _forget(_peers[uid]!, 'no longer a contact');
        _peers.remove(uid);
      }
    }
  }

  Future<_Pair?> _pairFor(String theirKey) async {
    try {
      final pair = await _crypto.pairWith(theirKey);
      return _Pair(pair.key, weAreLower: pair.weAreLower);
    } catch (e) {
      debugPrint('Radio: unusable key: $e');
      return null;
    }
  }

  /// The contact a received tag belongs to, checking this window and the
  /// ones either side of it to absorb clock drift between the phones.
  Future<_Peer?> _peerForTag(String tag) async {
    final window = _window;
    for (final peer in _peers.values.toList()) {
      final pair = await peer.pair;
      if (pair == null) continue;
      for (final w in [window, window - 1, window + 1]) {
        if (await pair.incoming(w) == tag) return peer;
      }
      pair.forgetBefore(window - 1);
    }
    return null;
  }

  /// Prints this window's incoming tag for each contact. The two phones'
  /// logs can be compared: the tag one expects is the tag the other sends.
  Future<void> _logIdentity() async {
    _log('we are ${_label(selfUid)}');
    if (_peers.isEmpty) {
      _log('no contacts with a pinned key — nothing to link with');
    }
    final window = _window;
    for (final peer in _peers.values.toList()) {
      final pair = await peer.pair;
      if (pair == null) {
        _log('${peer.label} has a key we cannot use');
        continue;
      }
      _log(
        'expecting ${await pair.incoming(window)} from ${peer.label}, '
        'sending ${await pair.outgoing(window)}',
      );
    }
  }

  // ---- the schedule -----------------------------------------------------

  void _tick() {
    if (!isConnected) return;
    final now = _now();
    _partial.removeWhere(
      (_, a) => now.difference(a.startedAt) > _reassemblyTimeout,
    );

    for (final peer in _peers.values.toList()) {
      final session = peer.session;
      if (session != null) {
        _tickSession(peer, session, now);
        continue;
      }

      final pending = peer.pending;
      if (pending != null) {
        final age = now.difference(pending.createdAt);
        if (age > _pendingLifetime) {
          peer.pending = null;
        } else if (age < replyWindow * 2) {
          // We answered their hello; their confirmation should be on its way.
          continue;
        }
      }

      if (peer.hailQueued) continue;
      final sent = peer.hailSentAt;
      if (sent != null && now.difference(sent) < replyWindow) continue;
      if (now.isBefore(peer.nextHailAt)) continue;
      unawaited(_sendHello(peer));
    }
    _kick();
  }

  void _tickSession(_Peer peer, RadioSession session, DateTime now) {
    if (now.difference(session.lastHeard) > sessionTimeout) {
      _drop(peer, 'silent for ${sessionTimeout.inMinutes} minutes');
      return;
    }
    final pending = peer.pending;
    if (pending != null &&
        now.difference(pending.createdAt) > _pendingLifetime) {
      // A rekey they started and never confirmed. Left in place, every send
      // would wait for it to settle.
      peer.pending = null;
    }
    final until = peer.previousUntil;
    if (until != null && now.isAfter(until)) {
      peer
        ..previous = null
        ..previousUntil = null;
    }

    // Only the side that started the session replaces it, so the two never
    // rekey at once.
    if (session.initiator &&
        now.difference(session.establishedAt) > rekeyAfter &&
        !peer.hailQueued &&
        !now.isBefore(peer.nextHailAt)) {
      final sent = peer.hailSentAt;
      if (sent == null || now.difference(sent) >= replyWindow) {
        unawaited(_sendHello(peer, rekey: true));
        return;
      }
    }
    if (peer.pingQueued) return;

    final sent = session._pingSentAt;
    if (sent != null) {
      if (now.difference(sent) < replyWindow + session._retryJitter) return;
      if (session._pingTries >= maxPingTries) {
        _drop(peer, 'no answer to $maxPingTries pings');
        return;
      }
      _sendPing(peer, priority: _priorityPing);
    } else if (session._probeSoon ||
        now.difference(session.lastHeard) > session._keepalive) {
      session._probeSoon = false;
      _sendPing(peer, priority: _priorityPing);
    }
  }

  Duration _hailBackoff(int attempts) {
    final base = min(
      3000 * pow(2, max(0, attempts - 1)),
      maxHailBackoff.inMilliseconds,
    );
    final jittered = (base * (0.75 + _random.nextDouble() * 0.5)).round();
    return Duration(
      milliseconds: max(jittered, replyWindow.inMilliseconds + 500),
    );
  }

  Duration _jitter(int minMs, int maxMs) =>
      Duration(milliseconds: minMs + _random.nextInt(maxMs - minMs));

  /// Before answering something just heard: long enough for the sender's
  /// board to be listening again and done with its own serial chatter.
  Duration _turnaround() => _jitter(200, 500);

  /// After our own transmission, before the next. A receiving board parks its
  /// radio while it reports a packet, and a frame that starts in that gap is
  /// never heard at all.
  Duration _guard() => _jitter(300, 600);

  void _expect(String peerUid) {
    _quietUntil = _now().add(replyWindow);
    _awaitingFrom = peerUid;
  }

  void _heardFrom(String peerUid) {
    if (_awaitingFrom != peerUid) return;
    _quietUntil = null;
    _awaitingFrom = null;
    _kick();
  }

  // ---- handshake --------------------------------------------------------

  Uint8List _challenge() => Uint8List.fromList(
    List.generate(RadioCrypto.challengeLength, (_) => _secure.nextInt(256)),
  );

  String _newId() => _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');

  List<int> _aad(String tag, String type, String id, int total) =>
      utf8.encode('$version|$tag|$type|$id|$total');

  Future<void> _sendHello(_Peer peer, {bool rekey = false}) async {
    peer.hailQueued = true;
    try {
      final pair = await peer.pair;
      if (pair == null) return;
      final ephemeral = await RadioCrypto.newEphemeral();
      final ephemeralPublic = await RadioCrypto.publicBytes(ephemeral);
      final challenge = _challenge();
      peer.remember(_Challenge(challenge, ephemeral, ephemeralPublic));

      final tag = await pair.outgoing(_window);
      final id = _newId();
      final total = _chunksFor(
        RadioCrypto.sealedOverhead +
            RadioCrypto.challengeLength +
            RadioCrypto.ephemeralLength,
      );
      final blob = await _crypto.seal(
        clear: [...challenge, ...ephemeralPublic],
        recipientPublicKey: peer.key,
        aad: _aad(tag, 'H', id, total),
      );
      if (peer.session != null && !rekey) return;
      await _enqueue(
        peer: peer,
        tag: tag,
        type: 'H',
        id: id,
        blob: blob,
        priority: _priorityHello,
        onSent: () {
          peer
            ..hailSentAt = _now()
            ..hailAttempts += 1
            ..nextHailAt = _now().add(_hailBackoff(peer.hailAttempts + 1));
          _expect(peer.uid);
          _log(
            '${rekey ? 'rekey' : 'hello'} -> ${peer.label}'
            '${peer.hailAttempts > 1 ? ' (try ${peer.hailAttempts})' : ''}',
          );
        },
      );
    } finally {
      peer.hailQueued = false;
    }
  }

  Future<void> _onHello(
    _Peer peer,
    _Pair pair,
    Uint8List blob,
    List<int> aad,
  ) async {
    final clear = await _crypto.open(packed: blob, aad: aad);
    const length = RadioCrypto.challengeLength + RadioCrypto.ephemeralLength;
    if (clear == null || clear.length != length) {
      _log('hello from ${peer.label} did not open — sealed to another key?');
      return;
    }
    final theirs = clear.sublist(0, RadioCrypto.challengeLength);
    final theirEphemeral = clear.sublist(RadioCrypto.challengeLength);
    final fingerprint = base64Encode(theirs);
    if (peer.answered.contains(fingerprint)) {
      _log('repeated hello from ${peer.label} ignored');
      return;
    }

    final now = _now();
    final ours = peer.hailSentAt;
    final ourHailOpen =
        peer.hailQueued || (ours != null && now.difference(ours) < replyWindow);
    if (peer.session == null && ourHailOpen && pair.weAreLower) {
      // Both sides hailed at once. Answering both would agree two different
      // sessions; the lower key's hello goes ahead and the other side
      // answers it, so exactly one handshake completes.
      _log('hellos crossed with ${peer.label} — ours goes ahead');
      return;
    }

    peer.answered.add(fingerprint);
    if (peer.answered.length > 8) peer.answered.remove(peer.answered.first);

    final mine = _challenge();
    final ephemeral = await RadioCrypto.newEphemeral();
    final ephemeralPublic = await RadioCrypto.publicBytes(ephemeral);
    final keys = await RadioCrypto.deriveSession(
      ephemeral: ephemeral,
      remoteEphemeral: theirEphemeral,
      initiatorEphemeral: theirEphemeral,
      responderEphemeral: ephemeralPublic,
      pairKey: pair.key,
      initiatorChallenge: theirs,
      responderChallenge: mine,
    );
    peer.pending = _Pending(
      keys: RadioSessionKeys(
        send: keys.responderToInitiator,
        receive: keys.initiatorToResponder,
      ),
      createdAt: _now(),
    );
    _abandonHello(peer);

    final replyTag = await pair.outgoing(_window);
    final id = _newId();
    final total = _chunksFor(
      RadioCrypto.sealedOverhead +
          2 * RadioCrypto.challengeLength +
          RadioCrypto.ephemeralLength,
    );
    final answer = await _crypto.seal(
      clear: [...theirs, ...mine, ...ephemeralPublic],
      recipientPublicKey: peer.key,
      aad: _aad(replyTag, 'A', id, total),
    );
    _log('hello <- ${peer.label}, answering');
    unawaited(
      _enqueue(
        peer: peer,
        tag: replyTag,
        type: 'A',
        id: id,
        blob: answer,
        priority: _priorityReply,
        delay: _turnaround(),
        // An answer is a question too: their confirmation comes straight
        // back, and anything we send meanwhile lands on top of it.
        onSent: () => _expect(peer.uid),
      ),
    );
  }

  Future<void> _onAnswer(
    _Peer peer,
    _Pair pair,
    Uint8List blob,
    List<int> aad,
    int? rssi,
  ) async {
    final clear = await _crypto.open(packed: blob, aad: aad);
    const length =
        2 * RadioCrypto.challengeLength + RadioCrypto.ephemeralLength;
    if (clear == null || clear.length != length) {
      _log('answer from ${peer.label} did not open');
      return;
    }
    const n = RadioCrypto.challengeLength;
    final echo = clear.sublist(0, n);
    final theirs = clear.sublist(n, 2 * n);
    final theirEphemeral = clear.sublist(2 * n);
    final challenge = peer.issued(echo);
    if (challenge == null) {
      // A replay, or an answer to a hello we have since given up on.
      _log('answer from ${peer.label} echoed nothing we issued');
      return;
    }

    final keys = await RadioCrypto.deriveSession(
      ephemeral: challenge.ephemeral,
      remoteEphemeral: theirEphemeral,
      initiatorEphemeral: challenge.ephemeralPublic,
      responderEphemeral: theirEphemeral,
      pairKey: pair.key,
      initiatorChallenge: echo,
      responderChallenge: theirs,
    );
    _establish(
      peer,
      RadioSessionKeys(
        send: keys.initiatorToResponder,
        receive: keys.responderToInitiator,
      ),
      initiator: true,
      rssi: rssi,
    );
    _heardFrom(peer.uid);

    // The first frame under the new keys. It proves to them that we hold the
    // session, and the pong it draws proves the same back.
    _sendPing(peer, priority: _priorityReply, delay: _turnaround());
  }

  void _abandonHello(_Peer peer) {
    _removeQueued(peer, const {'H'});
    peer
      ..hailSentAt = null
      ..forgetChallenges();
    _heardFrom(peer.uid);
  }

  void _establish(
    _Peer peer,
    RadioSessionKeys keys, {
    required bool initiator,
    int? rssi,
  }) {
    final old = peer.session;
    final replacing = old != null;
    _removeQueued(peer, const {'H'});
    if (replacing) {
      // Kept briefly for receiving: frames the far end sent under the old
      // keys may still be in the air, and would otherwise be lost and resent.
      peer
        ..previous = old
        ..previousUntil = _now().add(_previousGrace);
    }
    peer
      ..session = RadioSession._(
        peerUid: peer.uid,
        initiator: initiator,
        keys: keys,
        now: _now(),
        keepalive: keepaliveAfter + _jitter(0, 15000),
      )
      ..session!.rssi = rssi
      ..pending = null
      ..hailAttempts = 0
      ..hailSentAt = null
      ..forgetChallenges();
    _log('${replacing ? 're-keyed' : 'linked'} with ${peer.label}');
    _updateStatus();
    if (!_linked.isClosed) _linked.add(peer.uid);
  }

  /// Ends a session we can no longer vouch for, and starts hailing again.
  void _drop(_Peer peer, String why) {
    if (peer.session == null) return;
    _removeQueued(peer, const {'P', 'O', 'K', 'D'});
    peer.failAcks();
    peer
      ..session = null
      ..previous = null
      ..hailAttempts = 0
      ..nextHailAt = _now().add(_turnaround());
    _log('lost ${peer.label}: $why');
    _updateStatus();
  }

  void _forget(_Peer peer, String why) {
    _removeQueued(peer, const {'H', 'A', 'P', 'O', 'K', 'D'});
    peer.failAcks();
    if (peer.session != null) _log('forgot ${peer.label}: $why');
    peer
      ..session = null
      ..previous = null
      ..pending = null
      ..hailSentAt = null
      ..forgetChallenges()
      ..answered.clear();
    _updateStatus();
  }

  // ---- session frames ---------------------------------------------------

  void _sendPing(
    _Peer peer, {
    required int priority,
    Duration delay = Duration.zero,
  }) {
    peer.pingQueued = true;
    unawaited(
      _sendSession(
        peer,
        'P',
        const [],
        priority: priority,
        delay: delay,
        onSent: () {
          final session = peer.session;
          if (session == null) return;
          session
            .._pingSentAt = _now()
            .._pingTries += 1
            .._retryJitter = _jitter(0, 1500);
          _expect(peer.uid);
        },
      ).whenComplete(() => peer.pingQueued = false),
    );
  }

  Future<
    ({
      String tag,
      String id,
      Uint8List blob,
      int counter,
      RadioSession session,
    })?
  >
  _prepareSession(
    _Peer peer,
    String type,
    List<int> clear, {
    RadioSession? using,
  }) async {
    final session = using ?? peer.session;
    final pair = await peer.pair;
    if (session == null || pair == null) return null;
    final total = _chunksFor(RadioCrypto.sessionOverhead + clear.length);
    if (total > maxChunks) {
      _log('${clear.length} bytes is too long for radio');
      return null;
    }
    final tag = await pair.outgoing(_window);
    final id = _newId();
    final counter = session._sendCounter++;
    final blob = await RadioCrypto.encrypt(
      key: session._keys.send,
      counter: counter,
      clear: clear,
      aad: _aad(tag, type, id, total),
    );
    if (using == null && peer.session != session) return null;
    return (tag: tag, id: id, blob: blob, counter: counter, session: session);
  }

  Future<bool> _sendSession(
    _Peer peer,
    String type,
    List<int> clear, {
    required int priority,
    Duration delay = Duration.zero,
    void Function()? onSent,
    RadioSession? using,
  }) async {
    final prepared = await _prepareSession(peer, type, clear, using: using);
    if (prepared == null) return false;
    return _enqueue(
      peer: peer,
      tag: prepared.tag,
      type: type,
      id: prepared.id,
      blob: prepared.blob,
      priority: priority,
      delay: delay,
      onSent: onSent,
    );
  }

  static List<int> _counterBytes(int counter) => [
    (counter >> 24) & 0xFF,
    (counter >> 16) & 0xFF,
    (counter >> 8) & 0xFF,
    counter & 0xFF,
  ];

  /// Acks under the session that carried the data, which after a rekey may
  /// be the one being retired — the only keys the sender can still check.
  void _ack(_Peer peer, RadioSession session, int counter) {
    unawaited(
      _sendSession(
        peer,
        'K',
        _counterBytes(counter),
        priority: _priorityReply,
        delay: _turnaround(),
        using: session,
      ),
    );
  }

  static String _ackKey(RadioSession session, int counter) =>
      '${identityHashCode(session)}:$counter';

  Future<void> _onSessionFrame(
    _Peer peer,
    String type,
    Uint8List blob,
    List<int> aad,
    int? rssi,
  ) async {
    final now = _now();
    RadioSession? session = peer.session;
    ({int counter, Uint8List clear})? opened;

    if (session != null) {
      opened = await RadioCrypto.decrypt(
        key: session._keys.receive,
        packed: blob,
        aad: aad,
      );
    }

    final pending = peer.pending;
    if (opened == null && pending != null) {
      opened = await RadioCrypto.decrypt(
        key: pending.keys.receive,
        packed: blob,
        aad: aad,
      );
      if (opened != null) {
        // Only the peer who read our answer could have produced this: the
        // handshake is complete from our side too.
        if (peer.pending == pending) {
          _establish(peer, pending.keys, initiator: false, rssi: rssi);
        }
        session = peer.session;
      }
    }

    final previous = peer.previous;
    if (opened == null && previous != null) {
      opened = await RadioCrypto.decrypt(
        key: previous._keys.receive,
        packed: blob,
        aad: aad,
      );
      if (opened != null) session = previous;
    }

    if (opened == null || session == null) {
      _log('$type from ${peer.label} under a session we do not hold');
      // They think we are linked and we are not — we restarted, or missed
      // their confirmation. Hail now rather than waiting out a backoff.
      final nudged = peer.nudgedAt;
      if (peer.session == null &&
          (nudged == null || now.difference(nudged) > replyWindow * 2)) {
        peer
          ..nudgedAt = now
          ..hailAttempts = 0
          ..nextHailAt = now.add(_turnaround());
      }
      return;
    }

    if (!session._accept(opened.counter)) {
      // A retransmission of data we already delivered means our ack was
      // lost, so ack again — without delivering twice, and at most once a
      // second, so a replayed frame cannot make us transmit on demand.
      final last = session._ackedAt[opened.counter];
      if (type == 'D' &&
          session._recent.contains(opened.counter) &&
          (last == null || now.difference(last) > const Duration(seconds: 1))) {
        session._ackedAt[opened.counter] = now;
        _log('data from ${peer.label} again — our ack was lost, re-acking');
        _ack(peer, session, opened.counter);
      } else {
        _log('replayed $type from ${peer.label} dropped');
      }
      return;
    }

    for (final live in {session, ?peer.session}) {
      live
        ..lastHeard = now
        ..rssi = rssi ?? live.rssi
        .._pingSentAt = null
        .._pingTries = 0;
    }
    _heardFrom(peer.uid);
    final via = session;

    switch (type) {
      case 'P':
        if (peer.pongQueued) return;
        peer.pongQueued = true;
        unawaited(
          _sendSession(
            peer,
            'O',
            const [],
            priority: _priorityReply,
            delay: _turnaround(),
            using: via,
          ).whenComplete(() => peer.pongQueued = false),
        );
      case 'O':
        break;
      case 'K':
        final clear = opened.clear;
        if (clear.length != 4) return;
        final counter =
            (clear[0] << 24) | (clear[1] << 16) | (clear[2] << 8) | clear[3];
        final waiting = peer.awaitingAck.remove(_ackKey(via, counter));
        if (waiting != null && !waiting.isCompleted) {
          // Our data got through: we hold the floor, and the next message
          // may follow at once while everyone else yields a slot.
          _dataHoldUntil = _holdUntil;
          waiting.complete(true);
        }
      case 'D':
        via._ackedAt[opened.counter] = now;
        if (via._ackedAt.length > RadioSession._replayWindow) {
          via._ackedAt.remove(via._ackedAt.keys.first);
        }
        _ack(peer, via, opened.counter);
        final Object? payload;
        try {
          payload = jsonDecode(utf8.decode(opened.clear));
        } catch (_) {
          return;
        }
        if (payload is! Map) return;
        _log('data <- ${peer.label}');
        if (!_inbound.isClosed) {
          _inbound.add((
            peerUid: peer.uid,
            payload: Map<String, dynamic>.from(payload),
          ));
        }
    }
  }

  // ---- sending ----------------------------------------------------------

  /// Puts [payload] on the air for [peerUid], under their session.
  ///
  /// Completes true once their radio has acknowledged it, retransmitting the
  /// same frame if not. On a half-duplex channel collisions are routine, and
  /// leaving recovery to the message layer's receipts meant a lost frame cost
  /// half a minute. False sends the message to another route or the outbox.
  Future<bool> send({
    required String peerUid,
    required Map<String, dynamic> payload,
  }) async {
    final peer = _peers[peerUid];
    if (peer == null || !canReach(peerUid)) return false;

    // One data frame in flight per peer. With several at once, each waiting
    // on its own timer, the frames and the other side's acks kept landing on
    // top of one another: on a half-duplex channel at SF9, most acks were
    // lost and messages gave up.
    final previous = peer.sending;
    final mine = Completer<void>();
    peer.sending = mine.future;
    try {
      await previous;
      return await _sendOne(peer, peerUid, payload);
    } finally {
      mine.complete();
    }
  }

  Future<bool> _sendOne(
    _Peer peer,
    String peerUid,
    Map<String, dynamic> payload,
  ) async {
    if (!canReach(peerUid)) return false;
    final clear = utf8.encode(jsonEncode(payload));
    ({
      String tag,
      String id,
      Uint8List blob,
      int counter,
      RadioSession session,
    })?
    prepared;

    for (var attempt = 1; attempt <= maxDataTries; attempt++) {
      if (attempt > 1) {
        // A random, doubling pause before each retry: up to 2 s, then 4, 8,
        // 16. Two phones whose frames collided would otherwise retry on the
        // same beat and collide again.
        await Future<void>.delayed(_jitter(0, 1000 * (1 << (attempt - 1))));
      }
      await _settle(peer);
      if (!canReach(peerUid)) return false;
      // Sealed once and retransmitted byte for byte, so the far end can tell
      // a retransmission from new data — unless the session changed under
      // us, in which case the old frame is useless to them.
      if (prepared == null || prepared.session != peer.session) {
        prepared = await _prepareSession(peer, 'D', clear);
        if (prepared == null) return false;
      }

      final ackKey = _ackKey(prepared.session, prepared.counter);
      final acked = Completer<bool>();
      peer.awaitingAck[ackKey] = acked;
      try {
        final sent = await _enqueue(
          peer: peer,
          tag: prepared.tag,
          type: 'D',
          id: prepared.id,
          blob: prepared.blob,
          priority: _priorityData,
          onSent: () => _expect(peer.uid),
        );
        if (!sent) return false;
        final wait = replyWindow + _jitter(0, 1500);
        if (await acked.future.timeout(wait, onTimeout: () => false)) {
          return true;
        }
      } finally {
        peer.awaitingAck.remove(ackKey);
      }
      _log('no ack from ${peer.label} (try $attempt of $maxDataTries)');
    }
    return false;
  }

  /// Waits out a handshake in flight with [peer].
  ///
  /// A hello from someone we already hold a session with means they lost it —
  /// usually a restart. Data sealed under the old keys would be retried into
  /// the void, so it waits a moment for the new session instead.
  Future<void> _settle(_Peer peer) async {
    final deadline = _now().add(replyWindow * 2);
    while (peer.pending != null &&
        peer.session != null &&
        _now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<bool> _enqueue({
    required _Peer peer,
    required String tag,
    required String type,
    required String id,
    required Uint8List blob,
    required int priority,
    Duration delay = Duration.zero,
    void Function()? onSent,
  }) {
    if (!isConnected) return Future.value(false);
    final text = base64Encode(blob);
    final total = (text.length / chunkSize).ceil();
    final frames = [
      for (var i = 0; i < total; i++)
        [
          version,
          tag,
          type,
          id,
          '$i',
          '$total',
          text.substring(i * chunkSize, min((i + 1) * chunkSize, text.length)),
        ].join('|'),
    ];
    final item = _Outgoing(
      peerUid: peer.uid,
      type: type,
      frames: frames,
      priority: priority,
      notBefore: _now().add(delay),
      onSent: onSent,
    );
    _queue.add(item);
    _kick();

    if (priority != _priorityData) return item.done.future;
    // A message that cannot get airtime should fall back to another route
    // rather than hold the caller. Once it has started, let it finish.
    return item.done.future.timeout(
      _sendTimeout,
      onTimeout: () {
        if (item.started) return item.done.future;
        _queue.remove(item);
        item.complete(false);
        return false;
      },
    );
  }

  void _removeQueued(_Peer peer, Set<String> types) {
    _queue.removeWhere((item) {
      final match =
          !item.started &&
          item.peerUid == peer.uid &&
          types.contains(item.type);
      if (match) item.complete(false);
      return match;
    });
  }

  void _failQueue() {
    for (final item in _queue) {
      item.complete(false);
    }
    _queue.clear();
  }

  void _kick() {
    if (_pumping) return;
    unawaited(_pump());
  }

  _Outgoing? _nextEligible(DateTime now) {
    if (now.isBefore(_holdUntil)) return null;
    final quiet = _quietUntil != null && now.isBefore(_quietUntil!);
    _Outgoing? best;
    for (final item in _queue) {
      if (item.notBefore.isAfter(now)) continue;
      // Only replies go out while an answer is due. Data sent straight after
      // a ping landed on top of the pong, and both were lost.
      if (quiet && item.priority >= _priorityData) continue;
      // Data takes its contention slot. Replies do not wait for it, and
      // hellos and pings already go out on their own randomised schedule.
      if (item.priority == _priorityData && now.isBefore(_dataHoldUntil)) {
        continue;
      }
      if (best == null || item.priority < best.priority) best = item;
    }
    return best;
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      while (true) {
        final link = _link;
        if (link == null || !link.isConnected) {
          _failQueue();
          return;
        }
        final item = _nextEligible(_now());
        // Nothing sendable yet; the tick will call again.
        if (item == null) return;

        item.started = true;
        var ok = true;
        for (var i = 0; i < item.frames.length; i++) {
          if (i > 0) await Future<void>.delayed(_guard());
          if (!await _transmit(link, item.frames[i], item)) {
            ok = false;
            break;
          }
        }
        _queue.remove(item);
        if (ok) item.onSent?.call();
        item.complete(ok);
        await Future<void>.delayed(_guard());
      }
    } finally {
      _pumping = false;
    }
  }

  /// Writes one frame and waits for the board to say it has gone.
  Future<bool> _transmit(RadioLink link, String frame, _Outgoing item) async {
    final gone = Completer<void>();
    final sub = link.transmitted.listen((text) {
      if (text == frame && !gone.isCompleted) gone.complete();
    });
    final parts = frame.split('|');
    _log(
      'tx ${item.type} -> ${_label(item.peerUid)} as ${parts[1]}  '
      '${int.parse(parts[4]) + 1}/${parts[5]}  ${frame.length}b',
    );
    link.sendText(frame);
    final limit = Duration(
      milliseconds:
          airtimeMs(frame.length + _nodePrefixLength, _spreadFactor) + 2000,
    );
    try {
      await gone.future.timeout(limit);
      _echoMisses = 0;
    } on TimeoutException {
      if (++_echoMisses == 3) {
        _log('the board is not confirming transmissions — reflash it?');
      }
    } finally {
      unawaited(sub.cancel());
    }
    return link.isConnected;
  }

  // ---- receiving --------------------------------------------------------

  Future<void> _onFrame(RadioFrame frame) async {
    // Whoever just transmitted, and every board that heard it, needs a moment
    // before it can hear again: the sender's radio is re-arming and each
    // receiver is busy reporting the packet. Replying to a pong the instant
    // it arrived put data on the air inside that gap.
    final settled = _now().add(_turnaround());
    if (settled.isAfter(_holdUntil)) _holdUntil = settled;
    final contend = settled.add(_contention());
    if (contend.isAfter(_dataHoldUntil)) _dataHoldUntil = contend;

    final signal = frame.rssi == null ? '' : ' ${frame.rssi}dBm';
    final parts = frame.text.split('|');
    if (parts.isNotEmpty &&
        parts[0] != version &&
        RegExp(r'^B\d$').hasMatch(parts[0])) {
      _log('rx a ${parts[0]} frame — the other phone runs a different build');
      return;
    }
    if (parts.length != 7 || parts[0] != version) {
      _log('rx ${frame.text.length}b of noise via ${frame.node}$signal');
      return;
    }

    final tag = parts[1];
    final type = parts[2];
    final id = parts[3];
    final index = int.tryParse(parts[4]);
    final total = int.tryParse(parts[5]);

    // A tag nobody we know would use this window: someone else's
    // conversation, or a frame too old to matter. Either way, not readable.
    final peer = await _peerForTag(tag);
    if (peer == null) {
      // The tag is already on the air for anyone to see; logging it lets
      // two phones' logs be compared ("sending X" on one, "tag X" here).
      _log('rx ${frame.text.length}b $type tagged $tag not for us$signal');
      return;
    }
    final pair = await peer.pair;
    if (pair == null ||
        index == null ||
        total == null ||
        total < 1 ||
        total > maxChunks ||
        index < 0 ||
        index >= total) {
      return;
    }
    _log('rx $type <- ${peer.label}  ${index + 1}/$total$signal');

    var text = parts[6];
    if (total > 1) {
      final key = '$tag|$type|$id|$total';
      final assembly = _partial.putIfAbsent(
        key,
        () => _Reassembly(total, _now()),
      );
      assembly.add(index, text);
      if (!assembly.isComplete) {
        if (index < total - 1) {
          final longest = headerLength + chunkSize + _nodePrefixLength;
          _holdUntil = _now().add(
            Duration(milliseconds: airtimeMs(longest, _spreadFactor) + 900),
          );
        }
        return;
      }
      _partial.remove(key);
      text = assembly.joined;
    }

    final Uint8List blob;
    try {
      blob = base64Decode(text);
    } catch (_) {
      return;
    }
    final aad = _aad(tag, type, id, total);

    try {
      switch (type) {
        case 'H':
          await _onHello(peer, pair, blob, aad);
        case 'A':
          await _onAnswer(peer, pair, blob, aad, frame.rssi);
        case 'P' || 'O' || 'K' || 'D':
          await _onSessionFrame(peer, type, blob, aad, frame.rssi);
      }
    } catch (e) {
      // A crafted ephemeral key can make the exchange itself throw. That is
      // a frame to drop, not a reason to stop listening.
      _log('rejected a malformed $type from ${peer.label}');
    }
    _kick();
  }

  // ---- reporting --------------------------------------------------------

  String _label(String uid) => uid.length > 6 ? uid.substring(0, 6) : uid;

  void _updateStatus() {
    final link = _link;
    if (link == null || !link.isConnected) return;
    final linked = sessions.length;
    _setStatus(
      linked > 0
          ? '$linked peer${linked == 1 ? '' : 's'} on radio'
          : 'Listening on ${link.nodeName ?? link.target}',
    );
  }

  void _log(String line) {
    final stamp = _now().toIso8601String().substring(11, 19);
    final next = [...log.value, '$stamp  $line'];
    log.value = next.length > 80 ? next.sublist(next.length - 80) : next;
    debugPrint('Radio: $line');
  }

  void _setStatus(String value) {
    if (status.value == value) return;
    status.value = value;
    debugPrint('Radio: $value');
  }

  Future<void> dispose() async {
    await detach();
    await _inbound.close();
    await _linked.close();
    status.dispose();
    log.dispose();
  }
}

class _Peer {
  _Peer({
    required this.uid,
    required this.key,
    required this.pair,
    required this.nextHailAt,
  });

  final String uid;
  String key;
  Future<_Pair?> pair;

  RadioSession? session;
  _Pending? pending;

  /// The session a rekey just replaced, still accepted until [previousUntil].
  RadioSession? previous;
  DateTime? previousUntil;

  bool hailQueued = false;
  bool pingQueued = false;
  bool pongQueued = false;
  int hailAttempts = 0;
  DateTime? hailSentAt;
  DateTime nextHailAt;
  DateTime? nudgedAt;

  /// Data frames sent and awaiting their ack, by session and counter.
  final Map<String, Completer<bool>> awaitingAck = {};

  /// The data frame being sent to this peer; the next waits for it.
  Future<void> sending = Future.value();

  void failAcks() {
    for (final waiting in awaitingAck.values) {
      if (!waiting.isCompleted) waiting.complete(false);
    }
    awaitingAck.clear();
  }

  /// Our recent hellos, each with the one-off key it offered. Two, not one:
  /// an answer to the previous hello can still be in flight when the next
  /// goes out. Dropping them is what makes the session keys unrecoverable.
  final List<_Challenge> _challenges = [];

  /// Challenges of hellos already answered, so a replayed hello costs no
  /// airtime.
  final Set<String> answered = {};

  String get label => uid.length > 6 ? uid.substring(0, 6) : uid;

  void remember(_Challenge challenge) {
    _challenges.add(challenge);
    if (_challenges.length > 2) _challenges.removeAt(0);
  }

  _Challenge? issued(List<int> echo) {
    for (final challenge in _challenges) {
      if (listEquals(challenge.bytes, echo)) return challenge;
    }
    return null;
  }

  void forgetChallenges() => _challenges.clear();
}

class _Challenge {
  _Challenge(this.bytes, this.ephemeral, this.ephemeralPublic);

  final Uint8List bytes;
  final SimpleKeyPair ephemeral;
  final List<int> ephemeralPublic;
}

/// The pair key for one contact, and its tags by time window.
class _Pair {
  _Pair(this.key, {required this.weAreLower});

  final SecretKey key;
  final bool weAreLower;
  final Map<int, String> _outgoing = {};
  final Map<int, String> _incoming = {};

  Future<String> outgoing(int window) async => _outgoing[window] ??=
      await RadioCrypto.tag(key, window, fromLower: weAreLower);

  Future<String> incoming(int window) async => _incoming[window] ??=
      await RadioCrypto.tag(key, window, fromLower: !weAreLower);

  void forgetBefore(int window) {
    _outgoing.removeWhere((w, _) => w < window);
    _incoming.removeWhere((w, _) => w < window);
  }
}

/// Our half of a handshake someone else started, awaiting their first frame.
class _Pending {
  _Pending({required this.keys, required this.createdAt});

  final RadioSessionKeys keys;
  final DateTime createdAt;
}

class _Outgoing {
  _Outgoing({
    required this.peerUid,
    required this.type,
    required this.frames,
    required this.priority,
    required this.notBefore,
    this.onSent,
  });

  final String peerUid;
  final String type;
  final List<String> frames;
  final int priority;
  final DateTime notBefore;
  final void Function()? onSent;
  final Completer<bool> done = Completer<bool>();
  bool started = false;

  void complete(bool ok) {
    if (!done.isCompleted) done.complete(ok);
  }
}

class _Reassembly {
  _Reassembly(this.total, this.startedAt);

  final int total;
  final DateTime startedAt;
  final Map<int, String> _chunks = {};

  void add(int index, String chunk) => _chunks[index] = chunk;

  bool get isComplete => _chunks.length == total;

  String get joined => List.generate(total, (i) => _chunks[i] ?? '').join();
}
