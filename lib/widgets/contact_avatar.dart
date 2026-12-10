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

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/attachment.dart';
import '../models/contact.dart';
import '../services/media/media_store.dart';
import 'pixel/pixel_art.dart';

/// A contact's face: their profile picture once it is on this phone, their
/// identicon or mascot until then — and for good, if they never set one.
class ContactAvatar extends StatelessWidget {
  const ContactAvatar({super.key, required this.contact, this.size = 44});

  final Contact contact;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatar = contact.avatar;
    return AvatarView(
      picture: contact.avatarReady ? avatar : null,
      fileId: contact.avatarFileId,
      size: size,
      fallback: PixelIdenticon(
        seed: contact.uid,
        mascot: contact.mascot,
        size: size,
      ),
    );
  }
}

/// Draws a profile picture from the encrypted store, or [fallback].
class AvatarView extends StatefulWidget {
  const AvatarView({
    super.key,
    required this.picture,
    required this.fileId,
    required this.size,
    required this.fallback,
  });

  /// Null while there is no picture, or it has not finished arriving.
  final AvatarRef? picture;
  final String? fileId;
  final double size;
  final Widget fallback;

  @override
  State<AvatarView> createState() => _AvatarViewState();
}

class _AvatarViewState extends State<AvatarView> {
  Uint8List? _bytes;
  String? _loadedId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AvatarView old) {
    super.didUpdateWidget(old);
    if (widget.picture?.id != _loadedId) _load();
  }

  Future<void> _load() async {
    final picture = widget.picture;
    final fileId = widget.fileId;
    _loadedId = picture?.id;
    if (picture == null || fileId == null) {
      if (_bytes != null) setState(() => _bytes = null);
      return;
    }
    final bytes = await (await MediaStore.instance).load(
      fileId,
      picture.picture,
      cipherId: picture.id,
    );
    if (!mounted || widget.picture?.id != picture.id) return;
    setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return widget.fallback;
    return SizedBox.square(
      dimension: widget.size,
      child: Image.memory(
        bytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        // Decoded at the size it is drawn: a list of contacts would
        // otherwise hold every picture at full resolution.
        cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context))
            .round(),
      ),
    );
  }
}
