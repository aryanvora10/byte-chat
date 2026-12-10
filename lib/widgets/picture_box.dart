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
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/message.dart';
import '../services/media/media_store.dart';
import '../utils/theme.dart';
import 'pixel/pixel_kit.dart';

/// A picture inside a message bubble.
///
/// Until the picture is here, its preview stands in — a 32-pixel JPEG drawn
/// with no smoothing, so it reads as deliberate pixel art rather than a
/// blurry mistake — with how much has arrived written over it.
class PictureBox extends StatefulWidget {
  const PictureBox({
    super.key,
    required this.message,
    required this.width,
    this.onOpen,
    this.sticker = false,
  });

  final LocalMessage message;
  final double width;
  final ValueChanged<Uint8List>? onOpen;

  /// Drawn whole on transparency, rather than cropped to fill a frame.
  final bool sticker;

  @override
  State<PictureBox> createState() => _PictureBoxState();
}

class _PictureBoxState extends State<PictureBox> {
  Uint8List? _bytes;
  bool _broken = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PictureBox old) {
    super.didUpdateWidget(old);
    final readyNow = widget.message.mediaReady && !old.message.mediaReady;
    if (widget.message.id != old.message.id || readyNow) {
      _bytes = null;
      _broken = false;
      _load();
    }
  }

  Future<void> _load() async {
    final message = widget.message;
    final attachment = message.attachment;
    if (attachment == null || !message.mediaReady) return;
    final store = await MediaStore.instance;
    final bytes = await store.load(message.id, attachment);
    if (!mounted || widget.message.id != message.id) return;
    setState(() {
      _bytes = bytes;
      _broken = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final message = widget.message;
    final attachment = message.attachment!;

    // Never so tall it fills the screen, never so flat it becomes a strip.
    final aspect = (attachment.aspect ?? 1).clamp(0.55, 1.9);
    final height = widget.width / aspect;
    final fit = widget.sticker ? BoxFit.contain : BoxFit.cover;

    final Widget picture;
    final bytes = _bytes;
    if (bytes != null) {
      picture = GestureDetector(
        onTap: widget.onOpen == null ? null : () => widget.onOpen!(bytes),
        child: Image.memory(
          bytes,
          fit: fit,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        ),
      );
    } else {
      picture = Stack(
        fit: StackFit.expand,
        children: [
          if (!widget.sticker)
            _preview(attachment.thumb) ?? ColoredBox(color: p.surfaceAlt),
          Center(child: _status(context, p, text)),
        ],
      );
    }

    return ClipRect(
      child: SizedBox(
        width: widget.width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            picture,
            if (attachment.isGif && !widget.sticker)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  color: p.background.withValues(alpha: 0.8),
                  child: Text('GIF', style: text.labelSmall),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget? _preview(String? thumb) {
    if (thumb == null) return null;
    try {
      return Image.memory(
        base64Decode(thumb),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.none,
        gaplessPlayback: true,
      );
    } catch (_) {
      return null;
    }
  }

  Widget _status(BuildContext context, PixelPalette p, TextTheme text) {
    final message = widget.message;
    final attachment = message.attachment!;
    final String label;
    if (_broken) {
      label = 'COULD NOT OPEN';
    } else if (message.mediaReady) {
      return const PixelLoader(size: 16);
    } else if (message.mediaProgress == 0) {
      // Pictures only travel over a direct link or Nearby, never radio, so
      // this can sit here a while — and should say why.
      label = 'WAITING FOR A DIRECT LINK';
    } else {
      final percent = (100 * message.mediaProgress / attachment.chunks).floor();
      label = '$percent%';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      color: p.background.withValues(alpha: 0.85),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: text.labelSmall?.copyWith(color: _broken ? p.danger : p.ink),
      ),
    );
  }
}
