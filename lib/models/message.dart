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

import '../utils/stickers.dart';
import 'attachment.dart';

enum MessageStatus { pending, sent, delivered, read, failed }

enum DeliveryPath { direct, bluetooth, radio, relay, carrier, server }

class LocalMessage {
  const LocalMessage({
    required this.id,
    required this.peerUid,
    required this.body,
    required this.sentAt,
    required this.outgoing,
    this.status = MessageStatus.sent,
    this.path,
    this.read = false,
    this.lastAttemptAt,
    this.receivedAt,
    this.replyTo,
    this.starred = false,
    this.deleted = false,
    this.sticker,
    this.attachment,
    this.mediaProgress = 0,
  });

  factory LocalMessage.fromRow(Map<String, Object?> row) => LocalMessage(
    id: row['id'] as String,
    peerUid: row['peer_uid'] as String,
    body: row['body'] as String? ?? '',
    sentAt: DateTime.fromMillisecondsSinceEpoch(row['sent_at'] as int),
    outgoing: (row['outgoing'] as int) == 1,
    status: MessageStatus.values.firstWhere(
      (s) => s.name == row['status'],
      orElse: () => MessageStatus.sent,
    ),
    read: (row['read'] as int? ?? 0) == 1,
    lastAttemptAt: row['last_attempt_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['last_attempt_at'] as int),
    receivedAt: row['received_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['received_at'] as int),
    replyTo: row['reply_to'] as String?,
    starred: (row['starred'] as int? ?? 0) == 1,
    deleted: (row['deleted'] as int? ?? 0) != 0,
    sticker: row['sticker'] as String?,
    attachment: Attachment.tryParse(row['attachment']),
    mediaProgress: row['media_progress'] as int? ?? 0,
    path: row['path'] == null
        ? null
        : DeliveryPath.values.firstWhere(
            (p) => p.name == row['path'],
            orElse: () => DeliveryPath.direct,
          ),
  );

  factory LocalMessage.fromWire(Map<String, dynamic> map, String peerUid) =>
      LocalMessage(
        id: map['id'] as String,
        peerUid: peerUid,
        body: map['body'] as String? ?? '',
        sentAt: DateTime.fromMillisecondsSinceEpoch(map['sentAt'] as int),
        outgoing: false,
        receivedAt: DateTime.now(),
        replyTo: map['replyTo'] as String?,
        // A sticker this build does not have is dropped, and the message
        // falls back to its text — which says what it was.
        sticker: Stickers.isValid(map['sticker'] as String?)
            ? map['sticker'] as String
            : null,
        attachment: Attachment.tryParse(map['att']),
      );

  final String id;
  final String peerUid;
  final String body;
  final DateTime sentAt;
  final bool outgoing;
  final MessageStatus status;
  final DeliveryPath? path;

  final bool read;

  final DateTime? lastAttemptAt;

  final DateTime? receivedAt;

  final String? replyTo;

  /// Kept by the reader for later. Local to this device and never sent: the
  /// other end has no business knowing what you bookmarked.
  final bool starred;

  /// Removed by its sender for everyone. The row survives as a placeholder
  /// with its text wiped, so the conversation shows that something was here
  /// and replies quoting it still have something to point at.
  final bool deleted;

  /// A sticker from the built-in pack, by name. [body] carries its label.
  final String? sticker;

  /// A picture, described here and fetched separately.
  final Attachment? attachment;

  /// Chunks of [attachment] held on this device. Ours are whole from the
  /// start; theirs fill in as they arrive.
  final int mediaProgress;

  bool get mediaReady =>
      attachment != null && mediaProgress >= attachment!.chunks;

  DateTime get orderedAt => receivedAt ?? sentAt;

  bool get isDelayed {
    final arrived = receivedAt;
    if (arrived == null) return false;
    return arrived.difference(sentAt) > const Duration(minutes: 1);
  }

  bool get isPending => outgoing && status == MessageStatus.pending;

  bool get isAwaitingAck => outgoing && status == MessageStatus.sent;

  bool get isDelivered =>
      outgoing &&
      (status == MessageStatus.delivered || status == MessageStatus.read);

  LocalMessage copyWith({
    MessageStatus? status,
    DeliveryPath? path,
    bool? read,
    DateTime? lastAttemptAt,
    bool? starred,
  }) => LocalMessage(
    receivedAt: receivedAt,
    replyTo: replyTo,
    starred: starred ?? this.starred,
    deleted: deleted,
    sticker: sticker,
    attachment: attachment,
    mediaProgress: mediaProgress,
    id: id,
    peerUid: peerUid,
    body: body,
    sentAt: sentAt,
    outgoing: outgoing,
    status: status ?? this.status,
    path: path ?? this.path,
    read: read ?? this.read,
    lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'peer_uid': peerUid,
    'body': body,
    'sent_at': sentAt.millisecondsSinceEpoch,
    'outgoing': outgoing ? 1 : 0,
    'status': status.name,
    'path': path?.name,
    'read': read ? 1 : 0,
    'last_attempt_at': lastAttemptAt?.millisecondsSinceEpoch,
    'received_at': receivedAt?.millisecondsSinceEpoch,
    'reply_to': replyTo,
    'starred': starred ? 1 : 0,
    'deleted': deleted ? 1 : 0,
    'sticker': sticker,
    'attachment': attachment?.encode(),
    'media_progress': mediaProgress,
  };

  Map<String, dynamic> toWire() => {
    't': Envelope.message,
    'id': id,
    'body': body,
    'sentAt': sentAt.millisecondsSinceEpoch,
    if (replyTo != null) 'replyTo': replyTo,
    'sticker': ?sticker,
    if (attachment != null) 'att': attachment!.toJson(),
  };
}

class Envelope {
  Envelope._();

  static const String message = 'msg';

  static const String ack = 'ack';

  static const String read = 'read';

  static const String sync = 'sync';

  static const String profile = 'profile';

  /// Asks the peer to remove messages this device sent. Carries ids only.
  static const String delete = 'del';

  /// Confirms a [delete] was carried out, so the sender can stop resending.
  static const String deleteAck = 'delack';

  /// Asks for chunks of an attachment: `{id, from, count}`.
  static const String mediaGet = 'mget';

  /// One chunk of an attachment, encrypted under its file key: `{id, i, d}`.
  static const String mediaChunk = 'mchunk';

  static Map<String, dynamic> receipt(String type, List<String> ids) => {
    't': type,
    'ids': ids,
  };
}
