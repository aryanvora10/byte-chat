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
import 'package:qr/qr.dart';

import 'theme.dart';

/// A QR code drawn the way the rest of the app is: square modules snapped to
/// whole screen pixels, in the skin's own ink.
///
/// Always dark modules on a light tile, even on dark skins. Many scanners
/// read only that way round, and a code that fails to scan in somebody's
/// hand is worse than one that does not match the theme.
class PixelQr extends StatelessWidget {
  const PixelQr({super.key, required this.data, this.size = 280});

  final String data;
  final double size;

  /// Modules of blank margin. The QR standard asks for four; scanners
  /// genuinely need it to find the code's edges.
  static const int quietZone = 4;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final inkIsLighter =
        p.ink.computeLuminance() > p.background.computeLuminance();
    final light = inkIsLighter ? p.ink : p.background;
    final dark = inkIsLighter ? p.background : p.ink;

    final image = QrImage(
      QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _QrPainter(
          image: image,
          light: light,
          dark: dark,
          dpr: MediaQuery.devicePixelRatioOf(context),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter({
    required this.image,
    required this.light,
    required this.dark,
    required this.dpr,
  });

  final QrImage image;
  final Color light;
  final Color dark;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final span = image.moduleCount + PixelQr.quietZone * 2;
    final module = ((size.shortestSide * dpr) / span).floorToDouble() / dpr;
    if (module <= 0) return;
    final drawn = module * span;
    final dx = ((size.width - drawn) / 2 * dpr).floorToDouble() / dpr;
    final dy = ((size.height - drawn) / 2 * dpr).floorToDouble() / dpr;

    final paint = Paint()..isAntiAlias = false;
    paint.color = light;
    canvas.drawRect(Rect.fromLTWH(dx, dy, drawn, drawn), paint);

    paint.color = dark;
    final origin = PixelQr.quietZone * module;
    for (var row = 0; row < image.moduleCount; row++) {
      var col = 0;
      while (col < image.moduleCount) {
        if (!image.isDark(row, col)) {
          col++;
          continue;
        }
        var end = col + 1;
        while (end < image.moduleCount && image.isDark(row, end)) {
          end++;
        }
        canvas.drawRect(
          Rect.fromLTWH(
            dx + origin + col * module,
            dy + origin + row * module,
            (end - col) * module,
            module,
          ),
          paint,
        );
        col = end;
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) =>
      old.image != image ||
      old.light != light ||
      old.dark != dark ||
      old.dpr != dpr;
}
