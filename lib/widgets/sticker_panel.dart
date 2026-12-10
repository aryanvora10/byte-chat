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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/settings.dart';
import '../utils/stickers.dart';
import '../utils/theme.dart';
import 'pixel/pixel_kit.dart';
import 'pixel/pixel_sticker.dart';

/// The sticker drawer that opens under the composer, in place of the keyboard.
class StickerPanel extends StatefulWidget {
  const StickerPanel({super.key, required this.onPick, this.height = 280});

  final ValueChanged<String> onPick;
  final double height;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  List<String> _recent = const [];

  @override
  void initState() {
    super.initState();
    AppSettings.recentStickers().then((names) {
      if (!mounted) return;
      setState(() => _recent = names.where(Stickers.isValid).toList());
    });
  }

  void _pick(String name) {
    HapticFeedback.selectionClick();
    widget.onPick(name);
    setState(() {
      _recent = [name, ..._recent.where((n) => n != name)].take(8).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Container(
      height: widget.height,
      color: p.surface,
      child: CustomScrollView(
        slivers: [
          if (_recent.isNotEmpty) ...[
            const SliverToBoxAdapter(child: PixelSectionLabel('recent')),
            _grid([for (final name in _recent) Stickers.byName(name)!]),
          ],
          const SliverToBoxAdapter(child: PixelSectionLabel('pixel pack')),
          _grid(Stickers.all),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }

  Widget _grid(List<Sticker> stickers) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 84,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _Cell(
            sticker: stickers[index],
            onTap: () => _pick(stickers[index].name),
          ),
          childCount: stickers.length,
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.sticker, required this.onTap});

  final Sticker sticker;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Tooltip(
      message: sticker.label,
      child: InkWell(
        onTap: onTap,
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        // Still in the drawer: a grid of eighteen moving pictures is a lot
        // to look at while choosing one. They move once they are sent.
        child: Center(
          child: PixelSticker(name: sticker.name, size: 64, animate: false),
        ),
      ),
    );
  }
}
