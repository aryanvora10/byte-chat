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

import 'package:flutter/material.dart';

import '../services/media/gif_search.dart';
import '../utils/theme.dart';
import 'pixel/pixel_kit.dart';
import 'sticker_panel.dart';

enum DrawerTab { stickers, gifs }

/// What opens under the composer in place of the keyboard.
class MediaDrawer extends StatelessWidget {
  const MediaDrawer({
    super.key,
    required this.tab,
    required this.onTab,
    required this.onSticker,
    required this.onGif,
  });

  static const double height = 300;

  final DrawerTab tab;
  final ValueChanged<DrawerTab> onTab;
  final ValueChanged<String> onSticker;
  final Future<void> Function(GifResult gif) onGif;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final gifs = GifSearch.available;
    final showing = gifs ? tab : DrawerTab.stickers;
    return Container(
      height: height,
      color: p.surface,
      child: Column(
        children: [
          if (gifs)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: PixelSegment(
                options: const ['stickers', 'gifs'],
                index: showing.index,
                onChanged: (i) => onTab(DrawerTab.values[i]),
              ),
            ),
          Expanded(
            child: showing == DrawerTab.stickers
                ? StickerPanel(onPick: onSticker, height: double.infinity)
                : GifPanel(onPick: onGif),
          ),
        ],
      ),
    );
  }
}

/// GIF search results, chosen with a tap.
class GifPanel extends StatefulWidget {
  const GifPanel({super.key, required this.onPick});

  final Future<void> Function(GifResult gif) onPick;

  @override
  State<GifPanel> createState() => _GifPanelState();
}

class _GifPanelState extends State<GifPanel> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<GifResult> _results = const [];
  bool _loading = true;
  String? _error;
  String? _sendingId;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _run('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String value) {
    // Every keystroke would otherwise be a request to GIPHY.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _run(value));
  }

  Future<void> _run(String text) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await GifSearch.search(text);
      // An older search finishing late must not replace a newer one.
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = 'GIF search is unreachable';
      });
    }
  }

  Future<void> _pick(GifResult gif) async {
    if (_sendingId != null) return;
    setState(() => _sendingId = gif.id);
    try {
      await widget.onPick(gif);
    } finally {
      if (mounted) setState(() => _sendingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: PixelField(
            controller: _query,
            label: '',
            hint: 'search GIPHY',
            textInputAction: TextInputAction.search,
            onChanged: _changed,
          ),
        ),
        Expanded(child: _body(p, text)),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'searches go to GIPHY · the GIF you send goes direct',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(color: p.inkDim),
                ),
              ),
              // Attribution GIPHY's terms require wherever results are shown.
              Text('POWERED BY GIPHY', style: text.labelSmall),
            ],
          ),
        ),
      ],
    );
  }

  Widget _body(PixelPalette p, TextTheme text) {
    if (_loading && _results.isEmpty) {
      return const Center(child: PixelStatusLine('asking GIPHY'));
    }
    if (_error != null && _results.isEmpty) {
      return Center(
        child: Text(
          _error!,
          style: text.bodySmall,
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Text(
          'nothing found',
          style: text.bodySmall,
          textAlign: TextAlign.center,
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 130,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final gif = _results[index];
        final sending = _sendingId == gif.id;
        return GestureDetector(
          onTap: () => _pick(gif),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: p.surfaceAlt),
              Image.network(
                gif.preview,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              if (sending)
                ColoredBox(
                  color: p.background.withValues(alpha: 0.7),
                  child: const Center(child: PixelLoader(size: 16)),
                ),
            ],
          ),
        );
      },
    );
  }
}
