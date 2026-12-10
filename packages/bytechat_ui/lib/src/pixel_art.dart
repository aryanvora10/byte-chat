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

import 'mascots.dart';
import 'theme.dart';
import 'pixel_kit.dart';

int _hash(String s) {
  var h = 0x811c9dc5;
  for (final unit in s.codeUnits) {
    h ^= unit;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h == 0 ? 0x9E3779B9 : h;
}

class _Rng {
  _Rng(this._state);
  int _state;

  int next() {
    var x = _state;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    _state = x & 0xFFFFFFFF;
    return _state;
  }

  bool chance(int percent) => next() % 100 < percent;
}

class PixelIdenticon extends StatelessWidget {
  const PixelIdenticon({
    super.key,
    required this.seed,
    this.size = 44,
    this.online,
    this.dimmed = false,
    this.mascot,
  });

  final String seed;
  final double size;

  final bool? online;

  final bool dimmed;

  final String? mascot;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final pip = (size * 0.28).floorToDouble();

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            color: p.surfaceAlt,
            child: Mascots.isValid(mascot)
                ? Padding(
                    padding: EdgeInsets.all((size * 0.12).roundToDouble()),
                    child: PixelIcon(
                      Mascots.sprite(mascot!),
                      size: (size * 0.76).roundToDouble(),
                      color: dimmed ? p.inkDim : p.accent,
                    ),
                  )
                : CustomPaint(
                    painter: _IdenticonPainter(
                      seed: seed,
                      on: dimmed ? p.inkDim : p.accent,
                      alt: dimmed ? p.border : p.accentAlt,
                    ),
                  ),
          ),
          if (online != null)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: pip,
                height: pip,
                color: p.background,
                padding: const EdgeInsets.all(2),
                child: ColoredBox(
                  color: online! ? p.ok : p.border,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _IdenticonPainter extends CustomPainter {
  const _IdenticonPainter({
    required this.seed,
    required this.on,
    required this.alt,
  });

  final String seed;
  final Color on;
  final Color alt;

  static const int _grid = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = (size.shortestSide / _grid).floorToDouble();
    if (cell <= 0) return;
    final span = cell * _grid;
    final dx = ((size.width - span) / 2).floorToDouble();
    final dy = ((size.height - span) / 2).floorToDouble();

    final rng = _Rng(_hash(seed));
    final paint = Paint()..isAntiAlias = false;

    for (var col = 0; col < _grid ~/ 2; col++) {
      for (var row = 0; row < _grid; row++) {
        if (!rng.chance(48)) {
          rng.next();
          continue;
        }
        paint.color = rng.chance(22) ? alt : on;
        final y = dy + row * cell;
        canvas.drawRect(Rect.fromLTWH(dx + col * cell, y, cell, cell), paint);
        canvas.drawRect(
          Rect.fromLTWH(dx + (_grid - 1 - col) * cell, y, cell, cell),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_IdenticonPainter old) =>
      old.seed != seed || old.on != on || old.alt != alt;
}
