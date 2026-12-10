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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../utils/stickers.dart';
import '../../utils/theme.dart';
import 'pixel_kit.dart';

/// Draws a sticker from the built-in pack in the current skin's colours.
///
/// Painted rather than loaded from images, for two reasons. The art is in
/// palette roles, so one drawing serves all eight skins. And each pixel is
/// snapped to a whole number of screen pixels, which a scaled bitmap is not:
/// at 24x24 a blurred or uneven pixel is the difference between a crisp
/// sticker and a smudge.
class PixelSticker extends StatefulWidget {
  const PixelSticker({
    super.key,
    required this.name,
    this.size = 120,
    this.animate = true,
  });

  final String name;
  final double size;
  final bool animate;

  @override
  State<PixelSticker> createState() => _PixelStickerState();
}

class _PixelStickerState extends State<PixelSticker> {
  Timer? _timer;
  int _frame = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(PixelSticker old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name || old.animate != widget.animate) {
      _frame = 0;
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final sticker = Stickers.byName(widget.name);
    if (sticker == null || !sticker.animated) return;
    // Still for anyone who has asked the system for less motion: the first
    // frame of every sticker is drawn to stand on its own.
    if (!widget.animate || prefersNoMotion(context)) return;
    _timer = Timer.periodic(Stickers.frameTime, (_) {
      if (!mounted) return;
      setState(() => _frame = (_frame + 1) % sticker.frames.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sticker = Stickers.byName(widget.name);
    final p = context.pal;
    return SizedBox.square(
      dimension: widget.size,
      child: sticker == null
          ? null
          : CustomPaint(
              painter: _StickerPainter(
                runs: _Runs.of(sticker, _frame % sticker.frames.length),
                colours: _colours(p),
                dpr: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
    );
  }

  static Map<String, Color> _colours(PixelPalette p) {
    final inkIsLighter =
        p.ink.computeLuminance() > p.background.computeLuminance();
    return {
      'a': p.accent,
      'b': p.accentAlt,
      'i': p.ink,
      'd': p.inkDim,
      'r': p.danger,
      'y': p.warn,
      'g': p.ok,
      'w': inkIsLighter ? p.ink : p.background,
      'n': inkIsLighter ? p.background : p.ink,
    };
  }
}

/// A frame as horizontal runs of one colour, so a 24x24 sticker paints in a
/// few dozen rectangles rather than 576. Worked out once per frame and kept.
class _Runs {
  _Runs._(this.runs);

  final List<(int x, int y, int length, String role)> runs;

  static final Map<(String, int), _Runs> _cache = {};

  static _Runs of(Sticker sticker, int frame) =>
      _cache.putIfAbsent((sticker.name, frame), () {
        final rows = sticker.frames[frame];
        final runs = <(int, int, int, String)>[];
        for (var y = 0; y < rows.length; y++) {
          final row = rows[y];
          var x = 0;
          while (x < row.length) {
            final role = row[x];
            var end = x + 1;
            while (end < row.length && row[end] == role) {
              end++;
            }
            if (role != '.') runs.add((x, y, end - x, role));
            x = end;
          }
        }
        return _Runs._(runs);
      });
}

class _StickerPainter extends CustomPainter {
  _StickerPainter({
    required this.runs,
    required this.colours,
    required this.dpr,
  });

  final _Runs runs;
  final Map<String, Color> colours;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    // Whole screen pixels per art pixel, centred in whatever is left over.
    final physical = size.shortestSide * dpr;
    final cell = (physical / Stickers.grid).floorToDouble() / dpr;
    if (cell <= 0) return;
    final span = cell * Stickers.grid;
    final dx = ((size.width - span) / 2 * dpr).floorToDouble() / dpr;
    final dy = ((size.height - span) / 2 * dpr).floorToDouble() / dpr;

    final paint = Paint()..isAntiAlias = false;
    for (final (x, y, length, role) in runs.runs) {
      final colour = colours[role];
      if (colour == null) continue;
      paint.color = colour;
      canvas.drawRect(
        Rect.fromLTWH(dx + x * cell, dy + y * cell, length * cell, cell),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_StickerPainter old) =>
      !identical(old.runs, runs) ||
      old.dpr != dpr ||
      !mapEquals(old.colours, colours);
}
