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

import 'attachment.dart';

class Contact {
  const Contact({
    required this.uid,
    required this.username,
    required this.displayName,
    required this.addedAt,
    this.publicKey,
    this.keyVerified = false,
    this.conflictingKey,
    this.about = '',
    this.mascot,
    this.profileUpdatedAt,
    this.pinnedAt,
    this.muted = false,
    this.avatar,
    this.avatarProgress = 0,
    this.carries = false,
  });

  factory Contact.fromRow(Map<String, Object?> row) => Contact(
    uid: row['uid'] as String,
    username: row['username'] as String? ?? '',
    displayName: row['display_name'] as String? ?? '',
    addedAt: DateTime.fromMillisecondsSinceEpoch(row['added_at'] as int),
    publicKey: row['public_key'] as String?,
    keyVerified: (row['key_verified'] as int? ?? 0) == 1,
    conflictingKey: row['key_conflict'] as String?,
    about: row['about'] as String? ?? '',
    mascot: row['mascot'] as String?,
    profileUpdatedAt: row['profile_updated_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['profile_updated_at'] as int),
    pinnedAt: row['pinned_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['pinned_at'] as int),
    muted: (row['muted'] as int? ?? 0) == 1,
    avatar: AvatarRef.tryParse(row['avatar']),
    avatarProgress: row['avatar_progress'] as int? ?? 0,
    carries: (row['carrier'] as int? ?? 0) == 1,
  );

  final String uid;
  final String username;
  final String displayName;
  final DateTime addedAt;

  final String? publicKey;

  final bool keyVerified;

  final String? conflictingKey;

  final String about;

  final String? mascot;

  final DateTime? profileUpdatedAt;

  /// When this conversation was pinned to the top of the list, or null.
  ///
  /// A timestamp rather than a flag so several pinned chats keep a stable
  /// order among themselves — most recently pinned first — instead of
  /// reshuffling whenever a message arrives.
  final DateTime? pinnedAt;

  /// Whether notifications from this contact are silenced. Messages still
  /// arrive and still count as unread; only the notification is suppressed.
  final bool muted;

  bool get isPinned => pinnedAt != null;

  /// Their profile picture, as last described by their own phone.
  final AvatarRef? avatar;

  /// Whether they carry for their contacts. They tell us in their profile;
  /// senders need to know whom to hand copies to.
  final bool carries;

  /// Chunks of [avatar] held on this phone.
  final int avatarProgress;

  bool get avatarReady =>
      avatar != null && avatarProgress >= avatar!.picture.chunks;

  /// Where [avatar] lives in the media store, or null.
  String? get avatarFileId =>
      avatar == null ? null : AvatarRef.localId(uid, avatar!.id);

  bool get hasKeyConflict =>
      conflictingKey != null && conflictingKey!.isNotEmpty;

  Map<String, Object?> toRow() => {
    'uid': uid,
    'username': username,
    'display_name': displayName,
    'added_at': addedAt.millisecondsSinceEpoch,
    'public_key': publicKey,
    'key_verified': keyVerified ? 1 : 0,
    'key_conflict': conflictingKey,
    'about': about,
    'mascot': mascot,
    'profile_updated_at': profileUpdatedAt?.millisecondsSinceEpoch,
    'pinned_at': pinnedAt?.millisecondsSinceEpoch,
    'muted': muted ? 1 : 0,
    'avatar': avatar?.encode(),
    'avatar_progress': avatarProgress,
    'carrier': carries ? 1 : 0,
  };
}

/// Where each conversation sits in the chat list.
///
/// Pinned conversations hold the top in the order they were pinned, and stay
/// there however long they go quiet; everything else is ordered by its latest
/// activity. Kept apart from the screen because it is the one piece of that
/// list with a rule worth getting wrong.
class ConversationOrder {
  ConversationOrder._();

  static int compare(
    Contact a,
    DateTime aActivity,
    Contact b,
    DateTime bActivity,
  ) {
    final ap = a.pinnedAt;
    final bp = b.pinnedAt;
    if ((ap == null) != (bp == null)) return ap == null ? 1 : -1;
    if (ap != null && bp != null && ap != bp) return bp.compareTo(ap);
    return bActivity.compareTo(aActivity);
  }
}
