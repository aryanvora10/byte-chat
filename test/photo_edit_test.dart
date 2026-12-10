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
import 'dart:ui' as ui;

import 'package:bytechat/services/media/photo_edit.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The editor's output, pixel by pixel, on pictures made for the purpose.
void main() {
  const red = Color(0xFFFF0000);
  const blue = Color(0xFF0000FF);

  Future<ui.Image> make(int w, int h, Color Function(int x, int y) at) async {
    final rgba = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final c = at(x, y);
        final i = (y * w + x) * 4;
        rgba[i] = (c.r * 255).round();
        rgba[i + 1] = (c.g * 255).round();
        rgba[i + 2] = (c.b * 255).round();
        rgba[i + 3] = 255;
      }
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: w,
      height: h,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  }

  /// Left half red, right half blue.
  Future<ui.Image> halves() => make(40, 20, (x, _) => x < 20 ? red : blue);

  Future<_Pixels> read(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    return _Pixels(data!.buffer.asUint8List(), image.width, image.height);
  }

  Future<_Pixels> render(
    ui.Image source,
    PhotoEdits edits, {
    int max = 4000,
  }) async => read(await PhotoRender.render(source, edits, maxSide: max));

  testWidgets('untouched, it comes out as it went in', (tester) async {
    await tester.runAsync(() async {
      final out = await render(await halves(), PhotoEdits());
      expect((out.w, out.h), (40, 20));
      expect(out.isRed(5, 10), isTrue);
      expect(out.isBlue(35, 10), isTrue);
    });
  });

  testWidgets('turned clockwise, the left side ends up on top', (tester) async {
    await tester.runAsync(() async {
      final edits = PhotoEdits()..rotateClockwise();
      final out = await render(await halves(), edits);
      expect((out.w, out.h), (20, 40));
      expect(out.isRed(10, 5), isTrue);
      expect(out.isBlue(10, 35), isTrue);
    });
  });

  testWidgets('four turns is no turn at all', (tester) async {
    await tester.runAsync(() async {
      final edits = PhotoEdits();
      for (var i = 0; i < 4; i++) {
        edits.rotateClockwise();
      }
      expect(edits.untouched, isTrue);
      final out = await render(await halves(), edits);
      expect((out.w, out.h), (40, 20));
      expect(out.isRed(5, 10), isTrue);
    });
  });

  testWidgets('a crop keeps exactly the part chosen', (tester) async {
    await tester.runAsync(() async {
      final edits = PhotoEdits()..crop = const Rect.fromLTRB(0.5, 0, 1, 1);
      final out = await render(await halves(), edits);
      expect((out.w, out.h), (20, 20));
      expect(out.isBlue(1, 1), isTrue);
      expect(out.isBlue(18, 18), isTrue);
    });
  });

  testWidgets('a large photo is scaled to fit, keeping its shape', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final out = await render(await halves(), PhotoEdits(), max: 10);
      expect((out.w, out.h), (10, 5));
    });
  });

  testWidgets('a black-out leaves nothing of what was under it', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final edits = PhotoEdits()
        ..marks.add(
          Redaction(
            rect: const Rect.fromLTRB(0, 0, 0.5, 1),
            style: RedactStyle.blackout,
          ),
        );
      final out = await render(await halves(), edits);
      expect(out.isBlack(5, 10), isTrue);
      expect(out.isBlue(35, 10), isTrue);
    });
  });

  testWidgets('pixelation erases fine detail', (tester) async {
    await tester.runAsync(() async {
      // A one-pixel checkerboard: the finest detail a picture can have, and
      // what small text is made of.
      final source = await make(96, 96, (x, y) => (x + y).isEven ? red : blue);
      final edits = PhotoEdits()
        ..marks.add(
          Redaction(rect: PhotoEdits.full, style: RedactStyle.pixelate),
        );
      final out = await render(source, edits);
      // Neighbours that were opposite colours are now the same block.
      for (final (x, y) in [(8, 8), (40, 41), (70, 22)]) {
        expect(out.at(x, y), out.at(x + 1, y), reason: '($x, $y)');
      }
      expect(out.isRed(8, 8) || out.isBlue(8, 8), isFalse);
    });
  });

  testWidgets('pixelation blocks are coarse on a real-sized photo', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // A smooth left-to-right ramp, 480 wide: each block should span about
      // 480 / blocksAcross = 10 pixels, so points 8 apart share a block.
      final source = await make(
        480,
        48,
        (x, _) => Color.fromARGB(255, (x * 255 / 479).round(), 0, 0),
      );
      final edits = PhotoEdits()
        ..marks.add(
          Redaction(rect: PhotoEdits.full, style: RedactStyle.pixelate),
        );
      final out = await render(source, edits);
      expect(out.at(100, 10), out.at(108, 10));
      expect(out.at(300, 30), out.at(307, 30));
    });
  });

  testWidgets('marks turn with the photo', (tester) async {
    await tester.runAsync(() async {
      // Hide the left (red) half, then turn: it must still hide the red.
      final edits = PhotoEdits()
        ..marks.add(
          Redaction(
            rect: const Rect.fromLTRB(0, 0, 0.5, 1),
            style: RedactStyle.blackout,
          ),
        )
        ..rotateClockwise();
      final out = await render(await halves(), edits);
      expect(out.isBlack(10, 5), isTrue);
      expect(out.isBlue(10, 35), isTrue);
    });
  });

  testWidgets('a drawn line lands where it was drawn', (tester) async {
    await tester.runAsync(() async {
      final source = await make(40, 40, (_, _) => blue);
      final edits = PhotoEdits()
        ..marks.add(
          Stroke(
            color: red,
            width: 0.1,
            points: [const Offset(0.1, 0.5), const Offset(0.9, 0.5)],
          ),
        );
      final out = await render(source, edits);
      expect(out.isRed(20, 20), isTrue);
      expect(out.isBlue(20, 5), isTrue);
    });
  });
}

class _Pixels {
  _Pixels(this.rgba, this.w, this.h);
  final Uint8List rgba;
  final int w;
  final int h;

  (int, int, int) at(int x, int y) {
    final i = (y * w + x) * 4;
    return (rgba[i], rgba[i + 1], rgba[i + 2]);
  }

  bool isRed(int x, int y) {
    final (r, g, b) = at(x, y);
    return r > 200 && g < 50 && b < 50;
  }

  bool isBlue(int x, int y) {
    final (r, g, b) = at(x, y);
    return b > 200 && r < 50 && g < 50;
  }

  bool isBlack(int x, int y) {
    final (r, g, b) = at(x, y);
    return r < 30 && g < 30 && b < 30;
  }
}
