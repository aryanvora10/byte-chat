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

import 'dart:convert';

/// A picture attached to a message.
///
/// Only this description travels with the message. The picture itself
/// follows separately, in encrypted chunks, over a direct link or Nearby —
/// never over Firebase, and never over radio, which would take minutes for a
/// single photo. [key] is what makes the chunks readable, and it only ever
/// travels inside the sealed message.
class Attachment {
  const Attachment({
    required this.mime,
    required this.size,
    required this.key,
    this.width,
    this.height,
    this.thumb,
    this.sticker = false,
  });

  /// Plaintext bytes per chunk.
  ///
  /// Bounded by Nearby, which refuses a payload over 32 KB. A chunk is sealed
  /// and base64-encoded twice on its way there, which grows it by about 1.8x,
  /// so 12 KB leaves a margin over 22 KB.
  static const int chunkSize = 12 * 1024;

  /// Large enough for a photo or a GIF, small enough that a stranger cannot
  /// fill your storage with one message.
  static const int maxSize = 16 * 1024 * 1024;

  static const int _maxThumb = 4096;
  static const Set<String> mimes = {
    'image/jpeg',
    'image/png',
    'image/gif',
    'image/webp',
  };

  final String mime;

  /// Plaintext size in bytes.
  final int size;

  /// The 32-byte file key, base64.
  final String key;
  final int? width;
  final int? height;

  /// A tiny JPEG, base64, shown pixelated while the real picture arrives.
  final String? thumb;

  /// A sticker from the keyboard: drawn without a bubble, on transparency,
  /// uncropped — not as a photo.
  final bool sticker;

  int get chunks => (size + chunkSize - 1) ~/ chunkSize;

  bool get isGif => mime == 'image/gif';

  /// Sent as the message text, for notifications and for builds that cannot
  /// show pictures. Never drawn under a picture that is shown.
  String get fallbackText =>
      sticker ? '[sticker]' : (isGif ? '[gif]' : '[photo]');

  double? get aspect =>
      (width != null && height != null && width! > 0 && height! > 0)
      ? width! / height!
      : null;

  Map<String, dynamic> toJson() => {
    'mime': mime,
    'size': size,
    'key': key,
    'w': ?width,
    'h': ?height,
    'thumb': ?thumb,
    if (sticker) 'sticker': true,
  };

  String encode() => jsonEncode(toJson());

  /// Reads an attachment described by the other phone, or null if anything
  /// about it is off.
  ///
  /// Everything here arrived from a peer, so nothing is trusted: the type,
  /// the size, the key length and the preview are all checked before the app
  /// commits storage or bandwidth to it.
  static Attachment? tryParse(Object? raw) {
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (raw is! Map) return null;

    final mime = raw['mime'];
    final size = raw['size'];
    final key = raw['key'];
    if (mime is! String || !mimes.contains(mime)) return null;
    if (size is! int || size <= 0 || size > maxSize) return null;
    if (key is! String) return null;
    try {
      if (base64Decode(key).length != 32) return null;
    } catch (_) {
      return null;
    }

    int? dimension(Object? value) =>
        value is int && value > 0 && value <= 20000 ? value : null;

    final thumb = raw['thumb'];
    final safeThumb = thumb is String && thumb.length <= _maxThumb
        ? thumb
        : null;

    return Attachment(
      mime: mime,
      size: size,
      key: key,
      width: dimension(raw['w']),
      height: dimension(raw['h']),
      thumb: safeThumb,
      // Only formats that can carry transparency; a JPEG "sticker" would be
      // a photo with a black box around it.
      sticker: raw['sticker'] == true && mime != 'image/jpeg',
    );
  }
}

/// A profile picture: a picture description plus the id its owner gave it.
///
/// It travels inside the profile that two phones swap whenever they link —
/// never through the server — and the picture follows by the same chunked,
/// encrypted transfer as a photo in a chat. The id changes whenever the
/// picture does, which is how a phone knows it already has the current one.
class AvatarRef {
  const AvatarRef({required this.id, required this.picture});

  final String id;
  final Attachment picture;

  /// Profile pictures stay small: they are fetched from everyone you know.
  static const int maxSize = 2 * 1024 * 1024;

  static final RegExp _id = RegExp(r'^[A-Za-z0-9-]{8,48}$');

  /// Where a contact's picture is kept on this phone. Their id is part of it,
  /// so a contact who picks the same id as another cannot overwrite theirs.
  static String localId(String ownerUid, String id) => 'cv-$ownerUid-$id';

  Map<String, dynamic> toJson() => {'id': id, ...picture.toJson()};

  String encode() => jsonEncode(toJson());

  static AvatarRef? tryParse(Object? raw) {
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || !_id.hasMatch(id)) return null;
    final picture = Attachment.tryParse(raw);
    if (picture == null || picture.size > maxSize) return null;
    return AvatarRef(id: id, picture: picture);
  }
}
