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
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

import '../../models/attachment.dart';

/// A picture ready to send.
class PreparedPicture {
  const PreparedPicture({
    required this.bytes,
    required this.mime,
    this.width,
    this.height,
    this.thumb,
    this.sticker = false,
  });

  final Uint8List bytes;
  final String mime;
  final int? width;
  final int? height;
  final String? thumb;
  final bool sticker;
}

/// Turns whatever the user picked into something fit to send.
///
/// Still pictures are always re-encoded, and that does two jobs. It shrinks
/// a 4 MB photo to a few hundred kilobytes, which matters on a link that
/// may be Bluetooth. And it rebuilds the file from its pixels alone, so the
/// metadata a phone camera writes into every photo — the GPS position it
/// was taken at, the device, the time — does not travel with it.
///
/// Animated GIF and WebP are sent as they are: re-encoding would keep only
/// the first frame. They come from keyboards and GIF search, not cameras,
/// and do not carry a location.
class MediaPrep {
  MediaPrep._();

  static const int _longSide = 1600;

  /// The long side when the sender asks for HD: sharper, about twice the
  /// bytes, and slower over Bluetooth.
  static const int _longSideHd = 2560;
  static const int _pngCeiling = 2 * 1024 * 1024;

  /// The type from the file's own first bytes. What a picker or keyboard
  /// claims is a hint; this is what the file is.
  static String? sniff(Uint8List b) {
    bool starts(List<int> sig, [int at = 0]) {
      if (b.length < at + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (b[at + i] != sig[i]) return false;
      }
      return true;
    }

    if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (starts([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
    if (starts([0x52, 0x49, 0x46, 0x46]) &&
        starts([0x57, 0x45, 0x42, 0x50], 8)) {
      return 'image/webp';
    }
    return null;
  }

  /// Null when it is not a picture this app can send, or is too large.
  ///
  /// [fromKeyboard] marks pictures handed over by the keyboard, which may be
  /// stickers rather than photos or GIFs. Nothing says which, so it is read
  /// off the picture itself.
  static Future<PreparedPicture?> prepare(
    Uint8List raw, {
    bool fromKeyboard = false,
    bool hd = false,
  }) async {
    final longSide = hd ? _longSideHd : _longSide;
    final quality = hd ? 90 : 82;
    final sniffed = sniff(raw);
    if (fromKeyboard &&
        sniffed != null &&
        sniffed != 'image/jpeg' &&
        await looksLikeSticker(raw)) {
      return _sticker(raw, sniffed);
    }
    final keep = sniffed == 'image/gif' || sniffed == 'image/webp';

    Uint8List bytes;
    String mime;
    if (keep) {
      bytes = raw;
      mime = sniffed!;
    } else {
      // Anything else — JPEG, PNG, or a HEIC straight off a camera — is
      // decoded and drawn again from its pixels.
      final size = await _dimensions(raw);
      final (w, h) = size ?? (longSide, longSide);
      final fit = _fit(w, h, longSide);
      if (sniffed == 'image/png') {
        final png = await FlutterImageCompress.compressWithList(
          raw,
          minWidth: fit.$1,
          minHeight: fit.$2,
          format: CompressFormat.png,
        );
        // Screenshots stay PNG, where JPEG would smear the text; a PNG that
        // is really a photo goes to JPEG like any other photo.
        if (png.length <= _pngCeiling) {
          bytes = png;
          mime = 'image/png';
        } else {
          bytes = await _jpeg(raw, fit, quality);
          mime = 'image/jpeg';
        }
      } else {
        bytes = await _jpeg(raw, fit, quality);
        mime = 'image/jpeg';
      }
      if (bytes.isEmpty) return null;
    }

    if (bytes.length > Attachment.maxSize) return null;
    final dims = await _dimensions(bytes);
    if (dims == null) return null;

    return PreparedPicture(
      bytes: bytes,
      mime: mime,
      width: dims.$1,
      height: dims.$2,
      thumb: await _thumb(bytes),
    );
  }

  /// A profile picture: small, since everyone you know fetches it. Animated
  /// ones are kept as they are, up to [AvatarRef.maxSize].
  static Future<PreparedPicture?> avatar(Uint8List raw) async {
    final mime = sniff(raw);
    Uint8List bytes;
    if (mime == 'image/gif' || mime == 'image/webp') {
      bytes = raw;
    } else {
      final size = await _dimensions(raw);
      if (size == null) return null;
      bytes = await _jpeg(raw, _fit(size.$1, size.$2, 512), 85);
      if (bytes.isEmpty) return null;
    }
    if (bytes.length > AvatarRef.maxSize) return null;
    final dims = await _dimensions(bytes);
    if (dims == null) return null;
    return PreparedPicture(
      bytes: bytes,
      mime: sniff(bytes) ?? 'image/jpeg',
      width: dims.$1,
      height: dims.$2,
      thumb: await _thumb(bytes),
    );
  }

  /// A picture that has already been through [prepare] once — one being
  /// forwarded. Encoding it again would only lose detail; it was shrunk and
  /// stripped on its way in.
  static Future<PreparedPicture?> forwarded(
    Uint8List bytes, {
    bool sticker = false,
  }) async {
    final mime = sniff(bytes);
    if (mime == null || bytes.length > Attachment.maxSize) return null;
    final dims = await _dimensions(bytes);
    if (dims == null) return null;
    return PreparedPicture(
      bytes: bytes,
      mime: mime,
      width: dims.$1,
      height: dims.$2,
      thumb: sticker ? null : await _thumb(bytes),
      sticker: sticker,
    );
  }

  /// A keyboard sticker, kept with its transparency.
  ///
  /// GIF and WebP go as they are, to keep any animation. A PNG is redrawn as
  /// PNG to shed its metadata, but never turned into JPEG the way a large
  /// PNG photo is: JPEG has no transparency, and the sticker would arrive in
  /// a black square. No preview either, for the same reason.
  static Future<PreparedPicture?> _sticker(Uint8List raw, String mime) async {
    var bytes = raw;
    if (mime == 'image/png') {
      try {
        final redrawn = await FlutterImageCompress.compressWithList(
          raw,
          format: CompressFormat.png,
          keepExif: false,
        );
        if (redrawn.isNotEmpty) bytes = redrawn;
      } catch (_) {}
    }
    if (bytes.length > Attachment.maxSize) return null;
    final dims = await _dimensions(bytes);
    if (dims == null) return null;
    return PreparedPicture(
      bytes: bytes,
      mime: mime,
      width: dims.$1,
      height: dims.$2,
      sticker: true,
    );
  }

  /// Whether a picture is a sticker: transparent around its edge.
  ///
  /// Keyboards hand over stickers and GIFs the same way, often both as
  /// GIF. What tells them apart is that a sticker is a cut-out shape on a
  /// clear background, while a GIF from search is an opaque rectangle. So the
  /// border of the first frame is sampled: if a good share of it is see-
  /// through, it is a sticker.
  static Future<bool> looksLikeSticker(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 48,
        targetHeight: 48,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData();
      final w = frame.image.width;
      final h = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      if (data == null) return false;
      return borderIsClear(data.buffer.asUint8List(), w, h);
    } catch (_) {
      return false;
    }
  }

  /// The decision behind [looksLikeSticker], on raw RGBA pixels.
  @visibleForTesting
  static bool borderIsClear(Uint8List rgba, int w, int h) {
    var edge = 0;
    var clear = 0;
    void sample(int x, int y) {
      edge++;
      if (rgba[(y * w + x) * 4 + 3] < 24) clear++;
    }

    for (var x = 0; x < w; x++) {
      sample(x, 0);
      sample(x, h - 1);
    }
    for (var y = 1; y < h - 1; y++) {
      sample(0, y);
      sample(w - 1, y);
    }
    // A third: generous enough for a sticker whose art touches the edge in
    // places, strict enough that an opaque GIF never qualifies.
    return edge > 0 && clear * 3 >= edge;
  }

  static Future<Uint8List> _jpeg(Uint8List raw, (int, int) fit, int quality) =>
      FlutterImageCompress.compressWithList(
        raw,
        minWidth: fit.$1,
        minHeight: fit.$2,
        quality: quality,
        // Applies the camera's rotation before the metadata holding it is
        // dropped; otherwise portrait photos arrive on their side.
        autoCorrectionAngle: true,
        keepExif: false,
      );

  /// The size to scale towards. The compressor scales until the *shorter*
  /// side meets its target, and never up, so the target is the picture's
  /// own shape scaled to fit the long side.
  static (int, int) _fit(int w, int h, int longSide) {
    final long = w > h ? w : h;
    if (long <= longSide) return (w, h);
    final scale = longSide / long;
    return ((w * scale).round(), (h * scale).round());
  }

  static Future<(int, int)?> _dimensions(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = (frame.image.width, frame.image.height);
      frame.image.dispose();
      codec.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  /// A tiny JPEG, drawn pixelated in the bubble until the picture arrives.
  static Future<String?> _thumb(Uint8List bytes) async {
    try {
      final tiny = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: 32,
        minHeight: 32,
        quality: 40,
        keepExif: false,
      );
      final encoded = base64Encode(tiny);
      return encoded.length <= 4096 ? encoded : null;
    } catch (_) {
      return null;
    }
  }
}
