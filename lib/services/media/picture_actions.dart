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

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Taking a picture out of ByteChat: into the gallery, or to another app.
///
/// Both put a plain copy where ByteChat's encryption no longer reaches —
/// the gallery is readable by other apps and often backed up to a cloud,
/// and whatever app it is shared to keeps its own copy. That is what was
/// asked for when someone taps them, so they do it; the screens that offer
/// them say so once, plainly, rather than standing in the way.
class PictureActions {
  PictureActions._();

  static String extension(String mime) => switch (mime) {
    'image/png' => 'png',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    _ => 'jpg',
  };

  /// Null on success, otherwise what went wrong in a few words.
  static Future<String?> saveToGallery(Uint8List bytes) async {
    try {
      if (!await Gal.hasAccess(toAlbum: true) &&
          !await Gal.requestAccess(toAlbum: true)) {
        return 'gallery access was refused';
      }
      await Gal.putImageBytes(
        bytes,
        album: 'ByteChat',
        name: 'bytechat_${DateTime.now().millisecondsSinceEpoch}',
      );
      return null;
    } on GalException catch (e) {
      return e.type.message;
    } catch (e) {
      return '$e';
    }
  }

  /// Opens the system share sheet with the picture.
  ///
  /// The plain copy this needs is written to a private cache folder and
  /// cleared on the next share or sweep. Not straight away: on Android the
  /// receiving app reads the file after the sheet has already returned, and
  /// deleting it then would hand it an empty share.
  static Future<void> share(
    Uint8List bytes,
    String mime, {
    String? caption,
  }) async {
    final dir = await _shareDir();
    await clearShared(olderThan: const Duration(minutes: 15));
    final name =
        '${Random.secure().nextInt(1 << 32).toRadixString(16)}.${extension(mime)}';
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: mime)],
        text: caption,
      ),
    );
  }

  static Future<Directory> _shareDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'shared'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Deletes plain copies left from earlier shares.
  static Future<void> clearShared({Duration olderThan = Duration.zero}) async {
    try {
      final dir = await _shareDir();
      final cutoff = DateTime.now().subtract(olderThan);
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if ((await entity.lastModified()).isBefore(cutoff)) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }
}
