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
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/message.dart';
import '../services/local_db.dart';
import '../services/media/media_store.dart';
import '../utils/theme.dart';
import '../widgets/contact_picker.dart';
import '../widgets/pixel/pixel_kit.dart';
import 'picture_screen.dart';

/// Every photo and GIF in one conversation, newest first.
///
/// Pops with a message id when the user asks to see a picture in the chat.
class MediaScreen extends StatefulWidget {
  const MediaScreen({super.key, required this.contact});

  final Contact contact;

  @override
  State<MediaScreen> createState() => _MediaScreenState();
}

class _MediaScreenState extends State<MediaScreen> {
  List<LocalMessage> _pictures = const [];
  StreamSubscription<void>? _sub;
  bool _loaded = false;

  String get _name => widget.contact.displayName.isNotEmpty
      ? widget.contact.displayName
      : '@${widget.contact.username}';

  @override
  void initState() {
    super.initState();
    final db = context.read<LocalDb>();
    _sub = db.changes.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final pictures = await context.read<LocalDb>().picturesWith(
      widget.contact.uid,
    );
    if (!mounted) return;
    setState(() {
      _pictures = pictures;
      _loaded = true;
    });
  }

  Future<void> _open(LocalMessage message) async {
    final ready = _pictures.where((m) => m.mediaReady).toList();
    final index = ready.indexWhere((m) => m.id == message.id);
    if (index < 0) return;
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(
        builder: (context) => PictureScreen(
          pictures: ready,
          initial: index,
          peerName: _name,
          onForward: (m) => forwardMessage(context, m),
          onShowInChat: (m) => Navigator.of(context).pop(m.id),
        ),
      ),
    );
    if (id != null && mounted) Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final newest = _pictures.reversed.toList();

    return Scaffold(
      appBar: pixelAppBar(context, title: 'media'),
      body: !_loaded
          ? const Center(child: PixelStatusLine('reading local vault'))
          : newest.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PixelIcon('image', size: 48, color: p.border),
                    const SizedBox(height: 18),
                    Text('NO PICTURES', style: text.labelLarge),
                    const SizedBox(height: 8),
                    Text(
                      'Photos and GIFs you and $_name send each other '
                      'gather here.',
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(4),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 130,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              itemCount: newest.length,
              itemBuilder: (context, i) => MediaTile(
                key: ValueKey(newest[i].id),
                message: newest[i],
                onTap: () => _open(newest[i]),
              ),
            ),
    );
  }
}

/// One square of the media grid.
class MediaTile extends StatefulWidget {
  const MediaTile({super.key, required this.message, required this.onTap});

  final LocalMessage message;
  final VoidCallback onTap;

  @override
  State<MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<MediaTile> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MediaTile old) {
    super.didUpdateWidget(old);
    if (widget.message.mediaReady && !old.message.mediaReady) _load();
  }

  Future<void> _load() async {
    final attachment = widget.message.attachment;
    if (attachment == null || !widget.message.mediaReady) return;
    final bytes = await (await MediaStore.instance).load(
      widget.message.id,
      attachment,
    );
    if (mounted) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final attachment = widget.message.attachment!;
    final bytes = _bytes;
    Widget picture;
    if (bytes != null) {
      // Decoded small: a grid of full-size photos is hundreds of megabytes.
      picture = Image.memory(
        bytes,
        fit: BoxFit.cover,
        cacheWidth: 300,
        gaplessPlayback: true,
      );
    } else if (attachment.thumb != null) {
      picture = Image.memory(
        base64Decode(attachment.thumb!),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.none,
      );
    } else {
      picture = ColoredBox(color: p.surfaceAlt);
    }
    return GestureDetector(
      onTap: widget.message.mediaReady ? widget.onTap : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: p.surfaceAlt),
          picture,
          if (attachment.isGif)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                color: p.background.withValues(alpha: 0.8),
                child: Text(
                  'GIF',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          if (!widget.message.mediaReady)
            ColoredBox(
              color: p.background.withValues(alpha: 0.5),
              child: const Center(child: PixelLoader(size: 12)),
            ),
        ],
      ),
    );
  }
}
