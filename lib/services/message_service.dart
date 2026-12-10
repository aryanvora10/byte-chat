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
import 'dart:isolate';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import '../models/attachment.dart';
import '../models/contact.dart';
import '../models/message.dart';
import '../utils/helpers.dart';
import '../utils/settings.dart';
import '../utils/stickers.dart';
import 'crypto_service.dart';
import 'carrier/carrier_crypto.dart';
import 'carrier/carrier_node.dart';
import 'carrier/db_carrier_vault.dart';
import 'local_db.dart';
import 'media/media_prep.dart';
import 'media/media_store.dart';
import 'nearby_transport.dart';
import 'notification_service.dart';
import 'peer_service.dart';
import 'radio/radio_transport.dart';
import 'backend/backend.dart';

class MessageService with WidgetsBindingObserver {
  MessageService({
    required LocalDb db,
    required PeerService peers,
    required Backend backend,
    required NearbyTransport nearby,
    required RadioTransport radio,
    required CryptoService crypto,
    required this.selfUid,
  }) : _db = db,
       _peers = peers,
       _backend = backend,
       _nearby = nearby,
       _radio = radio,
       _crypto = crypto;

  final LocalDb _db;
  final PeerService _peers;
  final Backend _backend;
  final NearbyTransport _nearby;
  final RadioTransport _radio;
  final CryptoService _crypto;
  final String selfUid;

  final _uuid = const Uuid();

  final List<StreamSubscription<dynamic>> _subs = [];
  ReceivePort? _wakePort;
  final Map<String, StreamSubscription<bool>> _presenceWatches = {};

  Future<void> start() async {
    _carrierVault = DbCarrierVault(_db.carrierDatabase);
    _carrier = CarrierNode(
      selfUid: selfUid,
      vault: _carrierVault,
      directionTo: (uid) => _carrierDirection(uid, outgoing: true),
      directionFrom: (uid) => _carrierDirection(uid, outgoing: false),
      contacts: () async => [
        for (final c in await _db.contacts())
          if (!c.hasKeyConflict && (c.publicKey?.isNotEmpty ?? false)) c.uid,
      ],
      carries: (uid) async => (await _db.contact(uid))?.carries ?? false,
      settings: () async => CarrierSettings(
        carryForOthers: await AppSettings.carryForOthers(),
        budgetBytes: (await AppSettings.carryBudgetMb()) * 1024 * 1024,
      ),
      send: _sendBulk,
      deliver: _deliverCarried,
      onDelivered: (id) => _db.applyReceipt([id], MessageStatus.delivered),
      onHanded: (id) => _db.markHanded(id, DeliveryPath.carrier),
    );
    _peers.start();
    WidgetsBinding.instance.addObserver(this);

    _subs.add(_peers.inbound.listen(_receive));
    _subs.add(_backend.inbound().listen(_receive));
    _subs.add(_nearby.inbound.listen(_receive));
    _subs.add(_radio.inbound.listen(_receive));

    _subs.add(
      _backend.wakes().listen((wake) => _onWake(wake.type, wake.peerUid)),
    );

    _listenForBackgroundWakes();

    _watchIncomingFlags();

    _subs.add(
      _peers.connectionEvents
          .where((event) => event.connected)
          .listen((event) => _onLink(event.peerUid)),
    );
    _subs.add(_nearby.linked.listen(_onLink));
    _subs.add(_radio.linked.listen(_onLink));

    await _refreshRadioKeys();
    await _refreshMutedMirror();
    _subs.add(
      _db.changes.listen((_) {
        unawaited(_refreshRadioKeys());
        unawaited(_refreshMutedMirror());
        _scheduleSweep();
      }),
    );
    _scheduleSweep(soon: true);

    // Not awaited: each of these may wait on the network, and the app must
    // open without it. Messages still go out over Bluetooth, radio and
    // carriers in the meantime.
    unawaited(_catchUp());
  }

  Future<void> _catchUp() async {
    try {
      await _recoverOrphanedConversations();
      await _watchPendingPeers();
      await flushOutbox();
    } catch (e) {
      debugPrint('Catch-up after start failed: $e');
    }
  }

  /// Hands the radio the pinned keys it may seal to.
  ///
  /// Pinned copies only. The radio has no second channel to check a key
  /// against, so a key taken off the network there would be trusted blind.
  Future<void> _refreshRadioKeys() async {
    final contacts = await _db.contacts();
    final keys = {
      for (final contact in contacts)
        if (!contact.hasKeyConflict && (contact.publicKey?.isNotEmpty ?? false))
          contact.uid: contact.publicKey!,
    };
    _radio.setPeerKeys(keys);
    // The same pinned keys are what Bluetooth recognises contacts by.
    _nearby.setPeerKeys(keys);
  }

  /// Copies the muted conversations out to settings, where a notification
  /// raised in a background isolate can read them without the database key.
  Future<void> _refreshMutedMirror() async {
    final contacts = await _db.contacts();
    await AppSettings.setMutedPeers([
      for (final contact in contacts)
        if (contact.muted) contact.uid,
    ]);
  }

  Future<void> _recoverOrphanedConversations() async {
    for (final peerUid in await _db.peersWithoutContacts()) {
      await _ensureContact(peerUid);
    }
  }

  Future<void> _receive(
    ({String peerUid, Map<String, dynamic> payload}) event,
  ) async {
    final payload = await _unseal(event.payload);
    if (payload == null) return;

    switch (payload['t'] as String? ?? Envelope.message) {
      case Envelope.ack:
        await _db.applyReceipt(_ids(payload), MessageStatus.delivered);
        for (final id in _ids(payload)) {
          await _carrier.deliveredDirectly(id);
        }
        await _clearWaitingIfDrained(event.peerUid);
      case Envelope.read:
        await _db.applyReceipt(_ids(payload), MessageStatus.read);
      case Envelope.profile:
        await _ensureContact(event.peerUid);
        await _db.applyProfile(
          uid: event.peerUid,
          username: payload['username'] as String?,
          displayName: payload['displayName'] as String?,
          about: payload['about'] as String?,
          mascot: payload['mascot'] as String?,
        );
        if (payload['carrier'] is int) {
          await _db.setContactCarrier(event.peerUid, payload['carrier'] == 1);
        }
        if (payload.containsKey('avatar')) {
          await _db.setContactAvatar(
            event.peerUid,
            AvatarRef.tryParse(payload['avatar']),
          );
          unawaited(_fetchMedia(event.peerUid));
        }
      case Envelope.sync:
        await flushOutbox(peerUid: event.peerUid, force: true);
      case Envelope.delete:
        final ids = _ids(payload);
        for (final id in ids) {
          _fetching.remove(_fetchKey(event.peerUid, id))?.stop();
        }
        final shown = await _db.applyRemoteDeletes(event.peerUid, ids);
        // A notification may still be showing the text that was just
        // withdrawn. Clearing it loses the reminder for anything else unread,
        // but the badge on the chat still carries that.
        if (shown > 0) {
          await NotificationService.clearConversation(event.peerUid);
        }
        await _sendControl(
          event.peerUid,
          Envelope.receipt(Envelope.deleteAck, ids),
        );
      case Envelope.deleteAck:
        await _db.confirmDeletes(event.peerUid, _ids(payload));
      case 'srv':
        _backend.takeAddressHint(payload);
      case 'cinv' || 'cget' || 'cbun' || 'cdep' || 'cdepok':
        await _carrier.handle(event.peerUid, payload);
      case Envelope.mediaGet:
        await _serveMedia(event.peerUid, payload);
      case Envelope.mediaChunk:
        await _takeChunk(event.peerUid, payload);
      case Envelope.message:
        await _receiveMessage(event.peerUid, payload);
      default:
        // A type from a newer build. It used to fall through to here and be
        // saved as a message — any envelope with an `id` became an empty
        // bubble. Ignoring it is the only safe reading.
        break;
    }
  }

  List<String> _ids(Map<String, dynamic> payload) {
    final raw = payload['ids'];
    if (raw is! List) return const [];
    return raw.whereType<String>().toList();
  }

  Future<void> _receiveMessage(
    String peerUid,
    Map<String, dynamic> payload,
  ) async {
    final id = payload['id'] as String?;
    if (id == null) return;

    if (await _db.hasMessage(id)) {
      await _sendReceipt(peerUid, Envelope.ack, [id]);
      return;
    }

    await _ensureContact(peerUid);

    final message = LocalMessage.fromWire(payload, peerUid);
    await _db.saveMessage(message);
    await _sendReceipt(peerUid, Envelope.ack, [id]);
    if (message.attachment != null) unawaited(_fetchMedia(peerUid));
    await _notifyArrival(peerUid, payload['body'] as String? ?? '');
  }

  Future<void> markRead(String peerUid) async {
    final ids = await _db.markConversationRead(peerUid);
    if (ids.isEmpty) return;
    final receipts = await AppSettings.readReceiptsEnabled();
    final owed = <ReceiptOwed>[];
    for (final id in ids) {
      final debt = await _carrierVault.takeReceipt(id);
      if (debt != null) owed.add(debt);
    }
    if (!receipts) return;
    await _sendReceipt(peerUid, Envelope.read, ids);

    // Asked for through carriers: if there is no link to them now, the
    // receipt goes back the same way — later, and not by the carrier that
    // brought the message, so its timing does not pair the two.
    if (owed.isEmpty || _canCarryBulk(peerUid)) return;
    final random = Random.secure();
    for (final debt in owed) {
      await _carrier.queue(
        messageId: 'rr-${debt.messageId}',
        toUid: debt.fromUid,
        envelope: Envelope.receipt(Envelope.read, [debt.messageId]),
        delay: Duration(minutes: 1 + random.nextInt(14)),
        avoid: debt.via,
      );
    }
  }

  Future<void> _sendReceipt(
    String peerUid,
    String type,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return;
    await _sendControl(peerUid, Envelope.receipt(type, ids));
  }

  /// True when some transport accepted the envelope — not that it arrived.
  Future<bool> _sendControl(
    String peerUid,
    Map<String, dynamic> envelope,
  ) async {
    final key = await _sealingKey(peerUid, null);
    if (key == null) return false;

    try {
      if (_radio.canReach(peerUid) && await AppSettings.preferRadio()) {
        if (await _radio.send(peerUid: peerUid, payload: envelope)) return true;
      }
      if (_nearby.canReach(peerUid) && await AppSettings.preferBluetooth()) {
        if (await _nearby.send(peerUid: peerUid, payload: envelope)) {
          return true;
        }
      }
      if (_peers.isConnected(peerUid)) {
        final sealed = await _crypto.seal(
          plainText: jsonEncode(envelope),
          recipientPublicKey: key,
        );
        if (await _peers.send(peerUid, {'sealed': sealed.toMap()})) return true;
      }
      if (await _nearby.send(peerUid: peerUid, payload: envelope)) {
        return true;
      }
      if (_backend.canDeposit &&
          await _backend.deposit(
            peerUid: peerUid,
            publicKey: key,
            id: _uuid.v4(),
            envelope: envelope,
            keep: !_liveOnly.contains(envelope['t']),
          )) {
        return true;
      }
      return await _radio.send(peerUid: peerUid, payload: envelope);
    } catch (_) {
      return false;
    }
  }

  Future<void> _notifyArrival(String peerUid, String body) async {
    if (SchedulerBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    final contact = await _db.contact(peerUid);
    await NotificationService.showMessage(
      peerUid: peerUid,
      displayName: contact?.displayName ?? '',
      username: contact?.username ?? '',
      body: body,
    );
  }

  Future<Map<String, dynamic>?> _unseal(Map<String, dynamic> payload) async {
    final sealed = payload['sealed'];
    if (sealed is! Map) return payload;
    try {
      final clear = await _crypto.open(
        SealedMessage.fromMap(Map<String, dynamic>.from(sealed)),
      );
      return jsonDecode(clear) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureContact(String peerUid) async {
    if (await _db.contact(peerUid) != null) return;

    final profile = await _profile(peerUid);

    await _db.upsertContact(
      Contact(
        uid: peerUid,
        username: profile?['username'] as String? ?? '',
        displayName: profile?['displayName'] as String? ?? 'Unknown',
        addedAt: DateTime.now(),
        publicKey: profile?['publicKey'] as String?,
        about: profile?['about'] as String? ?? '',
        mascot: profile?['mascot'] as String?,
      ),
    );
  }

  Future<LocalMessage> send({
    required Contact contact,
    required String body,
    String? replyTo,
    String? sticker,
  }) async {
    final known = Stickers.byName(sticker);
    final message = LocalMessage(
      id: _uuid.v4(),
      peerUid: contact.uid,
      body: known == null ? body.trim() : Stickers.fallbackText(known),
      sentAt: DateTime.now(),
      outgoing: true,
      status: MessageStatus.pending,
      replyTo: replyTo,
      sticker: known?.name,
    );
    await _db.saveMessage(message);

    await _attempt(message);
    return message;
  }

  /// Sends a picture. Null when it is not something this app can send — not
  /// an image, or too large even after shrinking.
  Future<LocalMessage?> sendPicture({
    required Contact contact,
    required Uint8List raw,
    String? replyTo,
    bool fromKeyboard = false,
    bool hd = false,
    String caption = '',
    PreparedPicture? ready,
  }) async {
    final prepared =
        ready ??
        await MediaPrep.prepare(raw, fromKeyboard: fromKeyboard, hd: hd);
    if (prepared == null) return null;

    final id = _uuid.v4();
    final store = await MediaStore.instance;
    final key = await store.keepOwn(id, prepared.bytes);
    final attachment = Attachment(
      mime: prepared.mime,
      size: prepared.bytes.length,
      key: key,
      width: prepared.width,
      height: prepared.height,
      thumb: prepared.thumb,
      sticker: prepared.sticker,
    );
    final message = LocalMessage(
      id: id,
      peerUid: contact.uid,
      // A caption is the message's text; without one, the stand-in is.
      body: caption.trim().isEmpty ? attachment.fallbackText : caption.trim(),
      sentAt: DateTime.now(),
      outgoing: true,
      status: MessageStatus.pending,
      replyTo: replyTo,
      attachment: attachment,
      mediaProgress: attachment.chunks,
    );
    await _db.saveMessage(message);
    await _attempt(message);
    return message;
  }

  /// Sends a copy of [message] to [to]. False when there is nothing to send
  /// yet — a picture still arriving — or it is not something forwardable.
  ///
  /// A forwarded picture is encrypted afresh under a new key: the copy that
  /// goes to someone else shares nothing with the original conversation.
  Future<bool> forward(LocalMessage message, Contact to) async {
    if (message.deleted) return false;
    if (message.sticker != null) {
      await send(contact: to, body: '', sticker: message.sticker);
      return true;
    }
    final attachment = message.attachment;
    if (attachment == null) {
      if (message.body.trim().isEmpty) return false;
      await send(contact: to, body: message.body);
      return true;
    }
    if (!message.mediaReady) return false;
    final store = await MediaStore.instance;
    final bytes = await store.load(message.id, attachment);
    if (bytes == null) return false;
    final ready = await MediaPrep.forwarded(bytes, sticker: attachment.sticker);
    if (ready == null) return false;
    final caption = message.body == attachment.fallbackText ? '' : message.body;
    final sent = await sendPicture(
      contact: to,
      raw: bytes,
      caption: caption,
      ready: ready,
    );
    return sent != null;
  }

  /// Makes [raw] our profile picture and offers it to everyone linked now.
  /// Others get it the next time their phone links with ours. False if it
  /// is not a picture that can be used.
  Future<bool> setOwnAvatar(Uint8List raw) async {
    final prepared = await MediaPrep.avatar(raw);
    if (prepared == null) return false;
    final id = 'pic-${_uuid.v4()}';
    final store = await MediaStore.instance;
    final key = await store.keepOwn(id, prepared.bytes);
    await AppSettings.setOwnAvatar(
      AvatarRef(
        id: id,
        picture: Attachment(
          mime: prepared.mime,
          size: prepared.bytes.length,
          key: key,
          width: prepared.width,
          height: prepared.height,
          thumb: prepared.thumb,
        ),
      ),
    );
    await _offerProfileToLinked();
    _scheduleSweep(soon: true);
    return true;
  }

  Future<void> removeOwnAvatar() async {
    await AppSettings.setOwnAvatar(null);
    await _offerProfileToLinked();
    _scheduleSweep(soon: true);
  }

  Future<void> _offerProfileToLinked() async {
    for (final contact in await _db.contacts()) {
      if (_canCarryBulk(contact.uid) || _radio.canReach(contact.uid)) {
        await _sendProfile(contact.uid);
      }
    }
  }

  late final DbCarrierVault _carrierVault;
  late final CarrierNode _carrier;

  /// Pair keys are an X25519 operation each; worked out once per contact
  /// and per pinned key, then kept.
  final Map<String, ({String key, Uint8List to, Uint8List from})> _carrierKeys =
      {};

  Future<Uint8List?> _carrierDirection(
    String uid, {
    required bool outgoing,
  }) async {
    final contact = await _db.contact(uid);
    final theirs = contact?.publicKey;
    if (contact == null ||
        contact.hasKeyConflict ||
        theirs == null ||
        theirs.isEmpty) {
      return null;
    }
    final cached = _carrierKeys[uid];
    if (cached != null && cached.key == theirs) {
      return outgoing ? cached.to : cached.from;
    }
    final mine = await _crypto.publicKey();
    final pair = await CarrierCrypto.pairKey(
      me: await _crypto.keyPair(),
      myPublic: mine,
      theirPublic: theirs,
    );
    final keys = (
      key: theirs,
      to: await CarrierCrypto.directionKey(
        pair,
        fromPublic: mine,
        toPublic: theirs,
      ),
      from: await CarrierCrypto.directionKey(
        pair,
        fromPublic: theirs,
        toPublic: mine,
      ),
    );
    _carrierKeys[uid] = keys;
    return outgoing ? keys.to : keys.from;
  }

  /// Takes what a carrier delivered as if it had come straight from
  /// [fromUid] — which, cryptographically, it did: only they and we hold the
  /// key it was sealed under. Only messages and read receipts travel this
  /// way; anything else is dropped.
  Future<void> _deliverCarried(
    String fromUid,
    Map<String, dynamic> envelope, {
    required String via,
  }) async {
    final type = envelope['t'];
    if (type != Envelope.message && type != Envelope.read) return;
    if (type == Envelope.message &&
        envelope['rr'] == true &&
        envelope['id'] is String) {
      await _carrierVault.oweReceipt(
        ReceiptOwed(
          messageId: envelope['id'] as String,
          fromUid: fromUid,
          via: via,
        ),
      );
    }
    await _receive((peerUid: fromUid, payload: envelope));
  }

  /// Hands a message that could not go anywhere to carriers, if the owner
  /// chose that. Text, stickers and receipts only, for now.
  Future<void> _handToCarriers(LocalMessage message) async {
    if (message.attachment != null) return;
    if (!await AppSettings.sendViaCarriers()) return;
    final envelope = {
      ...message.toWire(),
      if (await AppSettings.carrierReadNotify()) 'rr': true,
    };
    final queued = await _carrier.queue(
      messageId: message.id,
      toUid: message.peerUid,
      envelope: envelope,
    );
    if (!queued) return;
    for (final contact in await _db.contacts()) {
      if (contact.carries &&
          contact.uid != message.peerUid &&
          _canCarryBulk(contact.uid)) {
        unawaited(_carrier.linked(contact.uid));
      }
    }
    unawaited(_reachCarriers(except: message.peerUid));
  }

  final Map<String, DateTime> _carrierDialled = {};
  static const Duration _carrierRedial = Duration(minutes: 10);

  /// Opens links to carriers who are online right now, a few at most and
  /// each no more than every ten minutes. Never a push and never a wake-up:
  /// a carrier whose app is not already running is simply not reached.
  Future<void> _reachCarriers({String? except, int limit = 6}) async {
    final now = DateTime.now();
    var dialled = 0;
    for (final contact in await _db.contacts()) {
      if (dialled >= limit) break;
      if (!contact.carries || contact.uid == except) continue;
      if (_canCarryBulk(contact.uid)) continue;
      final last = _carrierDialled[contact.uid];
      if (last != null && now.difference(last) < _carrierRedial) continue;
      final profile = await _profile(contact.uid);
      final online = Presence.isLive(
        isOnline: profile?['isOnline'] as bool? ?? false,
        lastSeen: profile?['lastSeen'] as DateTime?,
      );
      if (!online) continue;
      _carrierDialled[contact.uid] = now;
      dialled++;
      unawaited(_peers.connect(contact.uid));
    }
  }

  /// Carrying switched on or off. Off drops everything held, at once.
  Future<void> carryingChanged() async {
    if (!await AppSettings.carryForOthers()) {
      await _carrierVault.dropAllHeld();
    }
    await _offerProfileToLinked();
  }

  Future<int> carriedBytes() => _carrierVault.heldBytes();

  /// Chunks asked for at a time. Each request is a round trip, so asking
  /// one at a time would make the link's latency, not its speed, the limit;
  /// asking for everything would let one large picture hold the link.
  static const int _batch = 12;
  static const int _maxBatch = 24;

  final Map<String, _Fetch> _fetching = {};

  /// Bulk traffic goes by direct link or Nearby, and nothing else. Never
  /// radio — a picture there takes minutes — and never anything that
  /// touches the server.
  /// Envelopes that only make sense while both ends are connected: a
  /// server passes them on live and never stores them.
  static const Set<String> _liveOnly = {
    Envelope.sync,
    Envelope.mediaGet,
    Envelope.mediaChunk,
    'cinv',
    'cget',
    'cbun',
    'cdep',
    'cdepok',
    'srv',
  };

  Future<bool> _sendBulk(String peerUid, Map<String, dynamic> envelope) async {
    final key = await _sealingKey(peerUid, null);
    if (key == null) return false;
    try {
      if (_nearby.canReach(peerUid) &&
          await AppSettings.preferBluetooth() &&
          await _nearby.send(peerUid: peerUid, payload: envelope)) {
        return true;
      }
      if (_peers.isConnected(peerUid)) {
        final sealed = await _crypto.seal(
          plainText: jsonEncode(envelope),
          recipientPublicKey: key,
        );
        if (await _peers.send(peerUid, {'sealed': sealed.toMap()})) {
          return true;
        }
      }
      if (await _nearby.send(peerUid: peerUid, payload: envelope)) {
        return true;
      }
      return _backend.liveVia(peerUid) &&
          await _backend.deposit(
            peerUid: peerUid,
            publicKey: key,
            id: _uuid.v4(),
            envelope: envelope,
            keep: false,
          );
    } catch (_) {
      return false;
    }
  }

  bool _canCarryBulk(String peerUid) =>
      _peers.isConnected(peerUid) ||
      _nearby.canReach(peerUid) ||
      _backend.liveVia(peerUid);

  static String _fetchKey(String peerUid, String id) => '$peerUid|$id';

  /// Starts fetching every picture still owed by [peerUid], or by anyone
  /// reachable when null: pictures in chats, and contacts' profile pictures.
  Future<void> _fetchMedia(String? peerUid) async {
    final store = await MediaStore.instance;
    for (final message in await _db.incompleteMedia(peerUid: peerUid)) {
      final key = _fetchKey(message.peerUid, message.id);
      if (_fetching.containsKey(key)) continue;
      if (!_canCarryBulk(message.peerUid)) continue;
      final fetch = _Fetch(
        peerUid: message.peerUid,
        attachment: message.attachment!,
        requestId: message.id,
        fileId: message.id,
        next: await store.resumeFrom(message.id, message.mediaProgress),
        record: (n) => _db.setMediaProgress(message.id, n),
        onStall: () => _stalled(key),
      );
      _fetching[key] = fetch;
      await _requestBatch(key, fetch);
    }

    for (final contact in await _db.contacts()) {
      final avatar = contact.avatar;
      final fileId = contact.avatarFileId;
      if (avatar == null || fileId == null || contact.avatarReady) continue;
      if (peerUid != null && contact.uid != peerUid) continue;
      final key = _fetchKey(contact.uid, avatar.id);
      if (_fetching.containsKey(key)) continue;
      if (!_canCarryBulk(contact.uid)) continue;
      final fetch = _Fetch(
        peerUid: contact.uid,
        attachment: avatar.picture,
        requestId: avatar.id,
        fileId: fileId,
        next: await store.resumeFrom(fileId, contact.avatarProgress),
        record: (n) => _db.setAvatarProgress(contact.uid, avatar.id, n),
        onStall: () => _stalled(key),
      );
      _fetching[key] = fetch;
      await _requestBatch(key, fetch);
    }
  }

  Future<void> _requestBatch(String key, _Fetch fetch) async {
    fetch.batchEnd = (fetch.next + _batch).clamp(0, fetch.attachment.chunks);
    fetch.arm();
    final sent = await _sendBulk(fetch.peerUid, {
      't': Envelope.mediaGet,
      'id': fetch.requestId,
      'from': fetch.next,
      'count': fetch.batchEnd - fetch.next,
    });
    if (!sent) _giveUp(key);
  }

  /// No chunk for a while. Ask again from where we got to, a few times,
  /// then leave it for the next link — progress so far is kept.
  void _stalled(String key) {
    final fetch = _fetching[key];
    if (fetch == null) return;
    if (++fetch.retries > 3 || !_canCarryBulk(fetch.peerUid)) {
      _giveUp(key);
      return;
    }
    unawaited(_requestBatch(key, fetch));
  }

  void _giveUp(String key) {
    final fetch = _fetching.remove(key);
    if (fetch == null) return;
    fetch.stop();
    unawaited(fetch.record(fetch.next));
  }

  Future<void> _takeChunk(String peerUid, Map<String, dynamic> payload) async {
    final id = payload['id'];
    final index = payload['i'];
    final data = payload['d'];
    if (id is! String || index is! int || data is! String) return;
    final key = _fetchKey(peerUid, id);
    // Keyed by peer, so only the peer we asked can answer.
    final fetch = _fetching[key];
    if (fetch == null) return;
    if (index < fetch.next || index >= fetch.next + _maxBatch) return;

    final Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } catch (_) {
      return;
    }

    // Queued and written strictly in order by one drain. Envelopes are
    // handled concurrently, so chunk n+1 routinely arrives while chunk n is
    // still being checked; taken at face value it looked out of turn, was
    // dropped, and every batch stalled until the retry timer.
    fetch.waiting[index] = bytes;
    if (fetch.draining) return;
    fetch.draining = true;
    try {
      final store = await MediaStore.instance;
      while (_fetching[key] == fetch) {
        final chunk = fetch.waiting.remove(fetch.next);
        if (chunk == null) break;
        if (!await store.addChunk(
          fetch.fileId,
          fetch.attachment,
          fetch.next,
          chunk,
          cipherId: fetch.requestId,
        )) {
          // Forged or damaged. Drop what is queued behind it; the stall
          // timer asks again from here.
          fetch.waiting.clear();
          break;
        }
        fetch
          ..next += 1
          ..retries = 0;

        if (fetch.next >= fetch.attachment.chunks) {
          _fetching.remove(key);
          fetch.stop();
          await fetch.record(fetch.next);
          return;
        }
        if (fetch.next >= fetch.batchEnd) {
          // Recorded per batch rather than per chunk: often enough to
          // resume after a crash, without a database write every 12 KB.
          await fetch.record(fetch.next);
          await _requestBatch(key, fetch);
        } else {
          fetch.arm();
        }
      }
    } finally {
      fetch.draining = false;
    }
  }

  Future<void> _serveMedia(String peerUid, Map<String, dynamic> payload) async {
    final id = payload['id'];
    final from = payload['from'];
    final count = payload['count'];
    if (id is! String || from is! int || count is! int) return;
    // Our profile picture goes to anyone we know. Anything else only on the
    // terms of the message it belongs to: we sent it, to this peer, and have
    // not deleted it.
    final Attachment? attachment;
    final own = await AppSettings.ownAvatar();
    if (own != null && own.id == id) {
      attachment = (await _db.contact(peerUid)) == null ? null : own.picture;
    } else {
      attachment = (await _db.servableMedia(id, peerUid))?.attachment;
    }
    if (attachment == null) return;

    final store = await MediaStore.instance;
    final end = (from + count.clamp(1, _maxBatch)).clamp(0, attachment.chunks);
    for (var i = from.clamp(0, attachment.chunks); i < end; i++) {
      final chunk = await store.readChunk(id, attachment, i);
      if (chunk == null) return;
      final sent = await _sendBulk(peerUid, {
        't': Envelope.mediaChunk,
        'id': id,
        'i': i,
        'd': base64Encode(chunk),
      });
      if (!sent) return;
    }
  }

  Timer? _sweepTimer;

  /// Deletes picture files no message owns any more. Debounced: a chat
  /// being cleared fires a burst of changes, and one sweep covers them all.
  void _scheduleSweep({bool soon = false}) {
    _sweepTimer?.cancel();
    _sweepTimer = Timer(
      soon ? const Duration(seconds: 3) : const Duration(seconds: 20),
      () async {
        try {
          final store = await MediaStore.instance;
          final own = await AppSettings.ownAvatar();
          await store.sweep({...await _db.mediaIds(), ?own?.id});
        } catch (e) {
          debugPrint('Media sweep failed: $e');
        }
      },
    );
  }

  Future<String?> _sealingKey(String peerUid, String? seenKey) async {
    final contact = await _db.contact(peerUid);
    if (contact != null && contact.hasKeyConflict) {
      // Their published key went back to the one we pinned (a phone that
      // briefly used another identity): the warning has nothing left to
      // warn about.
      if (seenKey != null &&
          seenKey.isNotEmpty &&
          seenKey == contact.publicKey) {
        await _db.clearRevertedConflict(peerUid);
        return seenKey;
      }
      return null;
    }

    final pinned = contact?.publicKey;
    if (pinned == null || pinned.isEmpty) {
      if (seenKey == null || seenKey.isEmpty) return null;
      await _db.pinKeyIfUnset(peerUid, seenKey);
      return seenKey;
    }

    if (seenKey != null && seenKey.isNotEmpty && seenKey != pinned) {
      await _db.flagKeyConflict(peerUid, seenKey);
      return null;
    }
    return pinned;
  }

  Future<bool> _sendDirect(LocalMessage message, String recipientKey) async {
    try {
      final sealed = await _crypto.seal(
        plainText: jsonEncode(message.toWire()),
        recipientPublicKey: recipientKey,
      );
      return await _peers.send(message.peerUid, {'sealed': sealed.toMap()});
    } catch (_) {
      return false;
    }
  }

  /// Radio needs no key lookup here: the session was agreed with the pinned
  /// key during the handshake, and `canReach` is false until it was.
  Future<bool> _sendByRadio(LocalMessage message) async {
    if (!_radio.canReach(message.peerUid)) return false;
    // The description would fit, but the picture behind it would take
    // minutes at radio speed and is never offered there. Sending a notice of
    // a picture that cannot follow is worse than waiting for a link that can
    // carry both.
    if (message.attachment != null) return false;
    if (!await _radio.send(
      peerUid: message.peerUid,
      payload: message.toWire(),
    )) {
      return false;
    }
    await _settle(message, DeliveryPath.radio);
    return true;
  }

  Future<bool> _attempt(LocalMessage message) async {
    // Checked before the profile lookup, which is a network round trip that
    // a phone relying on radio may have no way to make.
    if (await AppSettings.preferRadio() && await _sendByRadio(message)) {
      return true;
    }
    // Before the profile lookup too: a contact in Bluetooth range needs no
    // internet at all, and with this preference gets none.
    if (_nearby.canReach(message.peerUid) &&
        await AppSettings.preferBluetooth() &&
        await _sendNearby(message)) {
      return true;
    }

    final profile = await _profile(message.peerUid);
    final online = Presence.isLive(
      isOnline: profile?['isOnline'] as bool? ?? false,
      lastSeen: profile?['lastSeen'] as DateTime?,
    );
    final networkKey = await _sealingKey(
      message.peerUid,
      profile?['publicKey'] as String?,
    );

    if (networkKey != null &&
        _peers.isConnected(message.peerUid) &&
        await _sendDirect(message, networkKey)) {
      await _settle(message, DeliveryPath.direct);
      return true;
    }

    if (await _sendNearby(message)) return true;

    // Radio reaches a peer with no internet and no Bluetooth range, but only
    // once the challenge has proven who is on the other end. `canReach` is
    // false until then, so nothing is ever put on the air speculatively.
    if (await _sendByRadio(message)) return true;

    // A self-hosted server holds sealed mail for whoever is away, so it
    // is as good as delivered once the server has it.
    if (networkKey != null &&
        _backend.canDeposit &&
        await _backend.deposit(
          peerUid: message.peerUid,
          publicKey: networkKey,
          id: message.id,
          envelope: message.toWire(),
          keep: true,
        )) {
      await _settle(message, DeliveryPath.server);
      return true;
    }

    if (!online) {
      await _markWaiting(message.peerUid);
      await _watchPresence(message.peerUid);
      await _handToCarriers(message);
      return false;
    }

    if (networkKey == null) {
      await _markWaiting(message.peerUid);
      await _watchPresence(message.peerUid);
      await _handToCarriers(message);
      return false;
    }

    if (await _peers.connect(message.peerUid)) {
      if (await _sendDirect(message, networkKey)) {
        await _settle(message, DeliveryPath.direct);
        return true;
      }
    }

    await _markWaiting(message.peerUid);
    await _watchPresence(message.peerUid);
    await _handToCarriers(message);
    return false;
  }

  /// Over a Bluetooth link. Only contacts whose pinned key proved itself in
  /// the handshake are ever linked, so there is no key to check here.
  Future<bool> _sendNearby(LocalMessage message) async {
    if (!_nearby.canReach(message.peerUid)) return false;
    final contact = await _db.contact(message.peerUid);
    if (contact == null || contact.hasKeyConflict) return false;
    if (!await _nearby.send(
      peerUid: message.peerUid,
      payload: message.toWire(),
    )) {
      return false;
    }
    await _settle(message, DeliveryPath.bluetooth);
    return true;
  }

  Future<void> _settle(LocalMessage message, DeliveryPath path) =>
      _db.markHanded(message.id, path);

  Future<void> flushOutbox({String? peerUid, bool force = false}) async {
    final due = force
        ? await _db.undeliveredMessages(peerUid: peerUid)
        : await _db.deliverableMessages(peerUid: peerUid);
    for (final message in due) {
      final handed = await _attempt(message);
      if (!handed) break;
    }
    for (final uid in due.map((m) => m.peerUid).toSet()) {
      await _clearWaitingIfDrained(uid);
    }
    await _flushDeletes(peerUid: peerUid);
  }

  /// Withdraws one of our messages from both phones.
  ///
  /// What this can promise is narrow, and the UI says so: the other phone is
  /// asked to delete its copy and, running this app, will. It cannot unsee a
  /// message that was already read, and a modified client can ignore the
  /// request entirely. The request is queued until their phone confirms it,
  /// so a peer who is offline now still gets it when they next link.
  Future<void> deleteForEveryone(LocalMessage message) async {
    await _db.deleteForEveryone(message);
    await _flushDeletes(peerUid: message.peerUid);
  }

  /// Ids per envelope. A long list would not fit a radio packet budget, and
  /// one oversized envelope failing would hold up all the rest.
  static const int _deleteBatch = 20;

  Future<void> _flushDeletes({String? peerUid}) async {
    final owed = await _db.pendingDeletes(peerUid: peerUid);
    for (final MapEntry(key: uid, value: ids) in owed.entries) {
      var sent = false;
      for (var i = 0; i < ids.length; i += _deleteBatch) {
        final batch = ids.sublist(i, (i + _deleteBatch).clamp(0, ids.length));
        sent =
            await _sendControl(uid, Envelope.receipt(Envelope.delete, batch)) ||
            sent;
      }
      if (sent || _peers.isConnected(uid)) continue;

      // No link open. Open one if they are around, so a deletion is not left
      // waiting on the next message to happen to pull a connection up; the
      // link coming up runs this again. Not if they are away: the presence
      // watch already covers that, and a push saying "you might have new
      // messages" would be a strange thing to send about a deletion.
      final profile = await _profile(uid);
      final online = Presence.isLive(
        isOnline: profile?['isOnline'] as bool? ?? false,
        lastSeen: profile?['lastSeen'] as DateTime?,
      );
      if (online) {
        unawaited(_peers.connect(uid));
      } else {
        await _watchPresence(uid);
      }
    }
  }

  void _watchIncomingFlags() {
    _subs.add(_backend.waitingSenders().listen(_someoneIsWaiting));
  }

  static const Duration _waitingCooldown = Duration(minutes: 1);

  final Map<String, DateTime> _lastChased = {};

  Future<void> _someoneIsWaiting(String peerUid) async {
    final last = _lastChased[peerUid];
    if (last != null && DateTime.now().difference(last) < _waitingCooldown) {
      return;
    }
    _lastChased[peerUid] = DateTime.now();

    if (!_peers.isConnected(peerUid)) {
      // If they cannot be reached, what they have for us may be with a
      // carrier instead.
      if (!await _peers.connect(peerUid)) {
        unawaited(_reachCarriers(except: peerUid, limit: 3));
      }
    } else {
      await _sendControl(peerUid, {'t': Envelope.sync});
    }
  }

  Future<void> _onLink(String peerUid) async {
    await _sendControl(peerUid, {'t': Envelope.sync});
    // Where our server is now, for a contact on the same server who may
    // have lost track of it. Only over a link that does not need it.
    final hint = _backend.addressHint();
    if (hint != null &&
        (_peers.isConnected(peerUid) || _nearby.canReach(peerUid))) {
      await _sendBulk(peerUid, {'t': 'srv', ...hint});
    }
    await _sendProfile(peerUid);
    await flushOutbox(peerUid: peerUid);
    unawaited(_fetchMedia(peerUid));
    // Last, and after a pause: the owner's own messages, receipts and
    // pictures on this link go first, and carrying never queues ahead of
    // them.
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 1500),
        () => _carrier.linked(peerUid),
      ).catchError((Object e) => debugPrint('Carrier step failed: $e')),
    );
  }

  Future<void> _sendProfile(String peerUid) async {
    final profile = await _selfProfile();
    if (profile == null) return;
    await _sendControl(peerUid, profile);
  }

  Future<Map<String, dynamic>?> _selfProfile() async {
    try {
      final data = await _backend.profile(selfUid);
      if (data == null) return null;
      return {
        't': Envelope.profile,
        'username': data['username'],
        'displayName': data['displayName'],
        'about': data['about'],
        'mascot': await AppSettings.mascot(),
        // Always present, null when there is none: an absent key means an
        // older build that knows nothing of pictures, and must not clear one.
        'avatar': (await AppSettings.ownAvatar())?.toJson(),
        'carrier': await AppSettings.carryForOthers() ? 1 : 0,
      };
    } catch (_) {
      return {
        't': Envelope.profile,
        'mascot': await AppSettings.mascot(),
        'avatar': (await AppSettings.ownAvatar())?.toJson(),
        'carrier': await AppSettings.carryForOthers() ? 1 : 0,
      };
    }
  }

  void _onWake(Object? type, String? peerUid) {
    switch (type) {
      case 'flush_outbox':
        flushOutbox(peerUid: peerUid);
      case 'pending_wake':
      case 'message_waiting':
        if (peerUid != null && peerUid.isNotEmpty) _someoneIsWaiting(peerUid);
    }
  }

  static const String wakePortName = 'bytechat/wake';

  void _listenForBackgroundWakes() {
    if (kIsWeb) return;

    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(wakePortName);
    IsolateNameServer.registerPortWithName(port.sendPort, wakePortName);
    _wakePort = port;
    port.listen((message) {
      if (message is! List || message.isEmpty) return;
      _onWake(message.first, message.length > 1 ? message[1] as String? : null);
    });
  }

  /// The peer's public profile, or null if it cannot be had quickly.
  ///
  /// Bounded because this runs at the top of every delivery attempt. Offline,
  /// Firestore falls back to its cache — but the first call after the network
  /// disappears can sit for seconds while the SDK works out that it is gone,
  /// and every transport below waits behind it. Radio and Nearby need nothing
  /// from here, so timing out costs only the freshness of a key we have
  /// pinned anyway.
  Future<Map<String, dynamic>?> _profile(String uid) => _backend.profile(uid);

  Future<void> _watchPendingPeers() async {
    for (final uid in await _db.peersWithPendingMessages()) {
      await _watchPresence(uid);
    }
  }

  Future<void> _watchPresence(String peerUid) async {
    if (_presenceWatches.containsKey(peerUid)) return;
    _presenceWatches[peerUid] = _backend.watchOnline(peerUid).listen((
      online,
    ) async {
      if (online) await flushOutbox(peerUid: peerUid);
    });
  }

  Future<void> _unwatchPresence(String peerUid) async {
    await _presenceWatches.remove(peerUid)?.cancel();
  }

  Future<void> _markWaiting(String peerUid) async {
    final waiting = await _db.undeliveredMessages(peerUid: peerUid);
    await _backend.markWaiting(
      peerUid,
      pending: waiting.isEmpty ? 1 : waiting.length,
    );
  }

  Future<void> _clearWaitingIfDrained(String peerUid) async {
    final remaining = await _db.undeliveredMessages(peerUid: peerUid);
    if (remaining.isNotEmpty) return;

    await _unwatchPresence(peerUid);
    await _backend.clearWaiting(peerUid);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) resume();
  }

  Future<void> resume() async {
    _lastChased.clear();
    _peers.refresh();

    // Forced: the ordinary path waits out `LocalDb.ackTimeout` before
    // retrying, which on resume is thirty seconds of a user watching nothing
    // happen. Redelivery is free — the far end dedupes on message id.
    await flushOutbox(force: true);
    unawaited(_fetchMedia(null));

    // Dialled together, not one after another. Each dial can take up to
    // PeerService.connectTimeout, so three contacts in sequence is most of
    // half a minute before the last one is even attempted.
    await Future.wait([
      for (final from in await _backend.waitingNow()) _someoneIsWaiting(from),
    ]);
  }

  Future<void> dispose() async {
    _sweepTimer?.cancel();
    for (final fetch in _fetching.values) {
      fetch.stop();
    }
    _fetching.clear();
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb) IsolateNameServer.removePortNameMapping(wakePortName);
    _wakePort?.close();
    _wakePort = null;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    for (final sub in _presenceWatches.values) {
      await sub.cancel();
    }
    _presenceWatches.clear();
    await _peers.dispose();
  }
}

/// A picture being fetched from a peer: one in a chat, or a profile picture.
class _Fetch {
  _Fetch({
    required this.peerUid,
    required this.attachment,
    required this.requestId,
    required this.fileId,
    required this.next,
    required this.record,
    required this.onStall,
  });

  final String peerUid;
  final Attachment attachment;

  /// The id the peer knows it by, and sealed it under.
  final String requestId;

  /// Where it is kept here.
  final String fileId;

  /// Saves how many chunks are held.
  final Future<void> Function(int chunks) record;

  /// The next chunk wanted; everything before it is on disk and verified.
  int next;
  int batchEnd = 0;
  int retries = 0;

  /// Chunks that arrived ahead of [next], waiting their turn.
  final Map<int, Uint8List> waiting = {};
  bool draining = false;
  final VoidCallback onStall;
  Timer? _stall;

  static const Duration _patience = Duration(seconds: 15);

  void arm() {
    _stall?.cancel();
    _stall = Timer(_patience, onStall);
  }

  void stop() => _stall?.cancel();
}
