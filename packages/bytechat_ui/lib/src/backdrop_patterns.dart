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

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_drawing/path_drawing.dart';

import 'theme.dart';
import 'backdrop_pattern_data.dart';

/// A repeating tile from Hero Patterns, by Steve Schoger
/// (heropatterns.com), used under CC BY 4.0 — credited on the credits
/// screen. Kept as vector path data and drawn in the skin's own colours.
class BackdropPattern {
  const BackdropPattern({
    required this.name,
    required this.width,
    required this.height,
    required this.path,
    this.evenOdd = false,
  });

  final String name;
  final double width;
  final double height;
  final String path;
  final bool evenOdd;
}

class BackdropPatterns {
  BackdropPatterns._();

  static const BackdropPattern circuit = heroCircuitBoard;
  static const BackdropPattern topography = heroTopography;
}

/// Tiles a pattern across the screen.
///
/// The tile is drawn once into an image per pattern and colour, then
/// repeated by a shader: the cost of a static background, whatever the
/// pattern's complexity.
class PatternPainter extends CustomPainter {
  PatternPainter(this.pattern, this.p);

  final BackdropPattern pattern;
  final PixelPalette p;

  static final Map<(String, int), ui.Image> _tiles = {};

  ui.Image _tile() {
    final colour = p.accent.withValues(alpha: p.isLight ? 0.10 : 0.075);
    return _tiles.putIfAbsent((pattern.name, colour.toARGB32()), () {
      final path = parseSvgPathData(pattern.path)
        ..fillType = pattern.evenOdd
            ? PathFillType.evenOdd
            : PathFillType.nonZero;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawPath(path, Paint()..color = colour);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(
        pattern.width.ceil(),
        pattern.height.ceil(),
      );
      picture.dispose();
      return image;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ImageShader(
          _tile(),
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.identity().storage,
        ),
    );
  }

  @override
  bool shouldRepaint(PatternPainter old) =>
      old.pattern.name != pattern.name || old.p != p;
}
