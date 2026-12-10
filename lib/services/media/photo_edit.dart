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

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

enum RedactStyle { pixelate, blackout }

/// A line drawn on a photo. Points are 0..1 across the photo as it stands
/// after rotation, so the line stays put whatever size it is shown at.
class Stroke {
  Stroke({required this.color, required this.width, List<Offset>? points})
    : points = points ?? [];

  final Color color;

  /// As a fraction of the photo's shorter side.
  final double width;
  final List<Offset> points;
}

/// A region hidden before sending, in the same 0..1 space as [Stroke].
class Redaction {
  Redaction({required this.rect, required this.style});

  Rect rect;
  final RedactStyle style;
}

/// Everything done to one photo in the editor.
class PhotoEdits {
  int quarterTurns = 0;

  /// The part kept, 0..1 across the rotated photo.
  Rect crop = full;

  /// Lines and redactions, in the order made, so undo takes back the last.
  final List<Object> marks = [];
  String caption = '';

  static const Rect full = Rect.fromLTWH(0, 0, 1, 1);

  bool get untouched => quarterTurns % 4 == 0 && crop == full && marks.isEmpty;

  /// Turns the photo a quarter clockwise, taking every mark and the crop
  /// with it, so nothing drawn ends up somewhere it was not put.
  void rotateClockwise() {
    quarterTurns = (quarterTurns + 1) % 4;
    crop = rotateRectCw(crop);
    for (final mark in marks) {
      if (mark is Stroke) {
        for (var i = 0; i < mark.points.length; i++) {
          mark.points[i] = rotatePointCw(mark.points[i]);
        }
      } else if (mark is Redaction) {
        mark.rect = rotateRectCw(mark.rect);
      }
    }
  }

  static Offset rotatePointCw(Offset p) => Offset(1 - p.dy, p.dx);

  static Rect rotateRectCw(Rect r) =>
      Rect.fromPoints(rotatePointCw(r.topLeft), rotatePointCw(r.bottomRight));
}

/// Turning a photo, cropping it and burning marks into it.
class PhotoRender {
  PhotoRender._();

  /// The photo's size once turned.
  static Size rotatedSize(int width, int height, int quarterTurns) =>
      quarterTurns.isOdd
      ? Size(height.toDouble(), width.toDouble())
      : Size(width.toDouble(), height.toDouble());

  /// Sets [canvas] up so drawing the source image at the origin lands it
  /// turned by [quarterTurns], filling the rotated frame.
  static void applyRotation(Canvas canvas, int quarterTurns, int w, int h) {
    switch (quarterTurns % 4) {
      case 1:
        canvas.translate(h.toDouble(), 0);
        canvas.rotate(pi / 2);
      case 2:
        canvas.translate(w.toDouble(), h.toDouble());
        canvas.rotate(pi);
      case 3:
        canvas.translate(0, w.toDouble());
        canvas.rotate(-pi / 2);
    }
  }

  /// How coarse a pixelation is: blocks across the photo's long side.
  ///
  /// Coarse on purpose. Fine mosaics over text can be undone by guessing the
  /// text and comparing; at a block per forty-eighth of the photo there is
  /// nothing left to compare.
  static const int blocksAcross = 48;

  /// A region of the turned photo, shrunk to one pixel per block. Drawn back
  /// up with no smoothing, it is the pixelation; the preview and the sent
  /// photo use the same one, so what is seen is what is sent.
  static Future<ui.Image> mosaic(
    ui.Image source,
    int quarterTurns,
    Rect region,
  ) async {
    final turned = rotatedSize(source.width, source.height, quarterTurns);
    final block = max(4.0, max(turned.width, turned.height) / blocksAcross);
    final px = Rect.fromLTRB(
      region.left * turned.width,
      region.top * turned.height,
      region.right * turned.width,
      region.bottom * turned.height,
    );
    final w = max(1, (px.width / block).ceil());
    final h = max(1, (px.height / block).ceil());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(w / px.width, h / px.height);
    canvas.translate(-px.left, -px.top);
    applyRotation(canvas, quarterTurns, source.width, source.height);
    canvas.drawImage(
      source,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(w, h);
    } finally {
      picture.dispose();
    }
  }

  /// The finished photo as PNG: turned, cropped, scaled to fit [maxSide],
  /// redactions applied, then lines drawn over them.
  static Future<Uint8List> render(
    ui.Image source,
    PhotoEdits edits, {
    required int maxSide,
  }) async {
    final turned = rotatedSize(source.width, source.height, edits.quarterTurns);
    final crop = Rect.fromLTRB(
      edits.crop.left * turned.width,
      edits.crop.top * turned.height,
      edits.crop.right * turned.width,
      edits.crop.bottom * turned.height,
    );
    final scale = min(1.0, maxSide / max(crop.width, crop.height));
    final outW = max(1, (crop.width * scale).round());
    final outH = max(1, (crop.height * scale).round());

    Rect toOut(Rect normalised) => Rect.fromLTRB(
      (normalised.left * turned.width - crop.left) * scale,
      (normalised.top * turned.height - crop.top) * scale,
      (normalised.right * turned.width - crop.left) * scale,
      (normalised.bottom * turned.height - crop.top) * scale,
    );

    final mosaics = <Redaction, ui.Image>{};
    for (final mark in edits.marks) {
      if (mark is Redaction && mark.style == RedactStyle.pixelate) {
        mosaics[mark] = await mosaic(source, edits.quarterTurns, mark.rect);
      }
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-crop.left, -crop.top);
    applyRotation(canvas, edits.quarterTurns, source.width, source.height);
    canvas.drawImage(
      source,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();

    // Redactions first, lines over them: annotating a hidden region is
    // normal, and lines are never what someone means to hide.
    final shortSide = min(turned.width, turned.height) * scale;
    for (final mark in edits.marks) {
      if (mark is! Redaction) continue;
      final rect = toOut(mark.rect);
      final tiny = mosaics[mark];
      if (tiny == null) {
        canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
      } else {
        canvas.drawImageRect(
          tiny,
          Rect.fromLTWH(0, 0, tiny.width.toDouble(), tiny.height.toDouble()),
          rect,
          Paint()..filterQuality = FilterQuality.none,
        );
      }
    }
    for (final mark in edits.marks) {
      if (mark is! Stroke || mark.points.isEmpty) continue;
      final paint = Paint()
        ..color = mark.color
        ..strokeWidth = mark.width * shortSide
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final points = [
        for (final p in mark.points)
          Offset(
            (p.dx * turned.width - crop.left) * scale,
            (p.dy * turned.height - crop.top) * scale,
          ),
      ];
      if (points.length == 1) {
        canvas.drawCircle(
          points.first,
          paint.strokeWidth / 2,
          Paint()..color = mark.color,
        );
        continue;
      }
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final p in points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(outW, outH);
    picture.dispose();
    for (final tiny in mosaics.values) {
      tiny.dispose();
    }
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// Decodes a photo no larger than [maxSide] on its long side, without
  /// first decoding it at full size — a phone photo at full size is 48 MB
  /// of pixels, and the editor never needs more than the screen shows.
  static Future<ui.Image> decode(
    Uint8List bytes, {
    required int maxSide,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width;
    final h = descriptor.height;
    final scale = min(1.0, maxSide / max(w, h));
    final codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (w * scale).round()),
      targetHeight: max(1, (h * scale).round()),
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }
}
