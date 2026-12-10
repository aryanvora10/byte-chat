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

import '../models/message.dart';
import '../services/media/media_store.dart';
import '../services/media/picture_actions.dart';
import '../utils/helpers.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';

/// The pictures of a conversation, one at a time, to swipe through and zoom.
class PictureScreen extends StatefulWidget {
  const PictureScreen({
    super.key,
    required this.pictures,
    required this.initial,
    required this.peerName,
    this.onForward,
    this.onShowInChat,
  });

  final List<LocalMessage> pictures;
  final int initial;
  final String peerName;
  final ValueChanged<LocalMessage>? onForward;

  /// Closes the viewer and scrolls the chat to this picture.
  final ValueChanged<LocalMessage>? onShowInChat;

  @override
  State<PictureScreen> createState() => _PictureScreenState();
}

class _PictureScreenState extends State<PictureScreen> {
  late final PageController _pages = PageController(
    initialPage: widget.initial,
  );
  late int _index = widget.initial;
  final Map<String, Uint8List> _loaded = {};
  bool _zoomed = false;
  bool _chrome = true;

  LocalMessage get _current => widget.pictures[_index];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Uint8List? _bytes() => _loaded[_current.id];

  Future<void> _share() async {
    final bytes = _bytes();
    final attachment = _current.attachment;
    if (bytes == null || attachment == null) return;
    final caption = _current.body == attachment.fallbackText
        ? null
        : _current.body;
    try {
      await PictureActions.share(bytes, attachment.mime, caption: caption);
    } catch (e) {
      if (mounted) pixelToast(context, 'could not share: $e', danger: true);
    }
  }

  Future<void> _save() async {
    final bytes = _bytes();
    if (bytes == null) return;
    final error = await PictureActions.saveToGallery(bytes);
    if (!mounted) return;
    pixelToast(
      context,
      error == null
          ? 'saved to the ByteChat album — that copy is outside the encryption'
          : 'could not save: $error',
      danger: error != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final message = _current;
    final attachment = message.attachment;
    final caption =
        attachment != null && message.body != attachment.fallbackText
        ? message.body
        : null;
    final ready = _bytes() != null;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pages,
            // Swiping between pictures stops while one is zoomed, so a pan
            // around it is not taken for a swipe to the next.
            physics: _zoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: widget.pictures.length,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (context, i) => _Page(
              message: widget.pictures[i],
              onLoaded: (bytes) {
                if (!mounted) return;
                setState(() => _loaded[widget.pictures[i].id] = bytes);
              },
              onZoom: (zoomed) {
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
              },
              onTap: () => setState(() => _chrome = !_chrome),
            ),
          ),
          if (_chrome) ...[
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                color: Colors.black54,
                child: SafeArea(
                  bottom: false,
                  child: Row(
                    children: [
                      PixelIconButton(
                        icon: 'chevron_left',
                        color: Colors.white,
                        tooltip: 'Back',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              message.outgoing ? 'you' : widget.peerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              TimeFmt.fullTime(message.orderedAt),
                              style: text.labelSmall?.copyWith(
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.pictures.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: Text(
                            '${_index + 1}/${widget.pictures.length}',
                            style: text.labelSmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: Colors.black54,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (caption != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                          child: Text(
                            caption,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _Action('share', 'send', ready ? _share : null),
                          _Action('save', 'arrow_down', ready ? _save : null),
                          if (widget.onForward != null)
                            _Action(
                              'forward',
                              'reply',
                              ready ? () => widget.onForward!(message) : null,
                              mirrored: true,
                            ),
                          if (widget.onShowInChat != null)
                            _Action(
                              'in chat',
                              'menu',
                              () => widget.onShowInChat!(message),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (!ready)
            Center(
              child: Text(
                _current.mediaReady ? '' : 'NOT HERE YET',
                style: text.labelSmall?.copyWith(color: p.inkDim),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.label, this.icon, this.onTap, {this.mirrored = false});

  final String label;
  final String icon;
  final VoidCallback? onTap;
  final bool mirrored;

  @override
  Widget build(BuildContext context) {
    final colour = onTap == null ? Colors.white30 : Colors.white;
    final glyph = PixelIcon(icon, size: 16, color: colour);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            mirrored ? Transform.flip(flipX: true, child: glyph) : glyph,
            const SizedBox(height: 4),
            Text(
              label.toUpperCase(),
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colour),
            ),
          ],
        ),
      ),
    );
  }
}

class _Page extends StatefulWidget {
  const _Page({
    required this.message,
    required this.onLoaded,
    required this.onZoom,
    required this.onTap,
  });

  final LocalMessage message;
  final ValueChanged<Uint8List> onLoaded;
  final ValueChanged<bool> onZoom;
  final VoidCallback onTap;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _zoom = TransformationController();
  Uint8List? _bytes;
  Offset? _tapAt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final attachment = widget.message.attachment;
    if (attachment == null || !widget.message.mediaReady) return;
    final bytes = await (await MediaStore.instance).load(
      widget.message.id,
      attachment,
    );
    if (!mounted || bytes == null) return;
    setState(() => _bytes = bytes);
    widget.onLoaded(bytes);
  }

  /// Double tap toggles between whole and two-and-a-half times, centred on
  /// where the finger landed.
  void _doubleTap() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed) {
      _zoom.value = Matrix4.identity();
      widget.onZoom(false);
      return;
    }
    final at = _tapAt ?? Offset.zero;
    const scale = 2.5;
    _zoom.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, -at.dx * (scale - 1))
      ..setEntry(1, 3, -at.dy * (scale - 1));
    widget.onZoom(true);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) {
      return const Center(child: PixelLoader(size: 16));
    }
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (d) => _tapAt = d.localPosition,
      onDoubleTap: _doubleTap,
      child: InteractiveViewer(
        transformationController: _zoom,
        maxScale: 6,
        onInteractionEnd: (_) =>
            widget.onZoom(_zoom.value.getMaxScaleOnAxis() > 1.01),
        child: SizedBox.expand(
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    );
  }
}
