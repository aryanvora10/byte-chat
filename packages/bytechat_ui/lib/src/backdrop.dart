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
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';
import 'backdrop_patterns.dart';

/// Screens that want the backdrop still and dimmed while they are open — a
/// conversation, where people are reading.
class BackdropCalm {
  BackdropCalm._();

  static final ValueNotifier<int> _count = ValueNotifier(0);
  static ValueListenable<int> get listenable => _count;

  static void enter() => _soon(() => _count.value++);
  static void leave() => _soon(() => _count.value = max(0, _count.value - 1));

  /// Screens call these from initState and dispose — mid-build and mid-
  /// teardown — when the backdrop must not rebuild ("setState() called
  /// during build" / "when widget tree was locked"). The change waits for
  /// the frame to finish in that case.
  static void _soon(VoidCallback change) {
    final binding = SchedulerBinding.instance;
    final phase = binding.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      change();
      return;
    }
    binding.addPostFrameCallback((_) => change());
    binding.ensureVisualUpdate();
  }
}

/// Draws the chosen backdrop under everything the app shows.
///
/// It is the bottom layer of the app, under the navigator; screens are
/// transparent and every surface that carries text paints its own opaque
/// colour, so contrast is always measured against that surface, never
/// against something moving.
///
/// It animates only when all of these hold: the backdrop has motion, motion
/// is set to full, the system has not asked for less, no conversation is
/// open, and the app is in the foreground. Otherwise it holds one frame.
class BackdropLayer extends StatefulWidget {
  const BackdropLayer({super.key, required this.child});

  final Widget child;

  @override
  State<BackdropLayer> createState() => _BackdropLayerState();
}

class _BackdropLayerState extends State<BackdropLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  late final AppLifecycleListener _lifecycle;
  final ValueNotifier<double> _time = ValueNotifier(_stillFrame);
  bool _foreground = true;
  Duration _lastPaint = Duration.zero;

  /// A moment at which every animated backdrop looks settled and full.
  static const double _stillFrame = 14;

  _RainSim? _rain;
  ui.Image? _grain;
  Color? _grainInk;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        _sync();
      },
    );
    BackdropCalm.listenable.addListener(_sync);
  }

  @override
  void dispose() {
    BackdropCalm.listenable.removeListener(_sync);
    _lifecycle.dispose();
    _ticker.dispose();
    _time.dispose();
    _grain?.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  bool _shouldMove() {
    final look = context.look;
    return look.backdrop.motion &&
        look.motionLevel == MotionLevel.full &&
        !MediaQuery.disableAnimationsOf(context) &&
        BackdropCalm.listenable.value == 0 &&
        _foreground;
  }

  void _sync() {
    if (!mounted) return;
    final move = _shouldMove();
    if (move && !_ticker.isActive) {
      _ticker.start();
    } else if (!move && _ticker.isActive) {
      _ticker.stop();
    }
    setState(() {});
  }

  void _tick(Duration elapsed) {
    // 20 frames a second is plenty for a backdrop, and a third of the work.
    if (elapsed - _lastPaint < const Duration(milliseconds: 50)) return;
    _lastPaint = elapsed;
    _time.value = _stillFrame + elapsed.inMicroseconds / 1e6;
  }

  Future<void> _ensureGrain(Color ink) async {
    if (_grainInk == ink && _grain != null) return;
    _grainInk = ink;
    const side = 96;
    final random = Random(7);
    final pixels = Uint8List(side * side * 4);
    for (var i = 0; i < side * side; i++) {
      pixels[i * 4] = (ink.r * 255).round();
      pixels[i * 4 + 1] = (ink.g * 255).round();
      pixels[i * 4 + 2] = (ink.b * 255).round();
      pixels[i * 4 + 3] = random.nextInt(16);
    }
    ui.decodeImageFromPixels(pixels, side, side, ui.PixelFormat.rgba8888, (
      image,
    ) {
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _grain?.dispose();
        _grain = image;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = context.look;
    final p = look.palette;
    final calm = BackdropCalm.listenable.value > 0;
    if (look.backdrop == Backdrop.grain) _ensureGrain(p.ink);

    final painter = switch (look.backdrop) {
      Backdrop.solid => null,
      Backdrop.scanlines => _ScanlinePainter(p),
      Backdrop.rain => _RainPainter(
        p,
        _time,
        _rain ??= _RainSim(),
        look.display.family,
      ),
      Backdrop.stars => _StarPainter(p, _time),
      Backdrop.grid => _GridPainter(p, _time),
      Backdrop.mesh => _MeshPainter(p, _time),
      Backdrop.grain => _GrainPainter(_grain),
      Backdrop.graph => _GraphPainter(p),
      Backdrop.circuit => PatternPainter(BackdropPatterns.circuit, p),
      Backdrop.topography => PatternPainter(BackdropPatterns.topography, p),
    };

    return ColoredBox(
      color: p.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (painter != null)
            RepaintBoundary(
              child: AnimatedOpacity(
                // Behind a conversation it steps back to a third, so it is
                // a texture rather than something to look at.
                opacity: calm ? 0.35 : 1,
                duration: const Duration(milliseconds: 250),
                child: CustomPaint(painter: painter),
              ),
            ),
          widget.child,
        ],
      ),
    );
  }
}

// ---- painters -------------------------------------------------------------

class _ScanlinePainter extends CustomPainter {
  _ScanlinePainter(this.p);
  final PixelPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = p.accent.withValues(alpha: 0.035);
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), line);
    }
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: p.isLight ? 0.10 : 0.45),
          ],
          stops: const [0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_ScanlinePainter old) => old.p != p;
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.p);
  final PixelPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 14.0;
    final minor = Paint()
      ..color = p.border.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final major = Paint()
      ..color = p.border.withValues(alpha: 0.9)
      ..strokeWidth = 1;
    var i = 0;
    for (var x = 0.0; x < size.width; x += cell, i++) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        i % 5 == 0 ? major : minor,
      );
    }
    i = 0;
    for (var y = 0.0; y < size.height; y += cell, i++) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        i % 5 == 0 ? major : minor,
      );
    }
  }

  @override
  bool shouldRepaint(_GraphPainter old) => old.p != p;
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.tile);
  final ui.Image? tile;

  @override
  void paint(Canvas canvas, Size size) {
    final image = tile;
    if (image == null) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ImageShader(
          image,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.identity().storage,
        ),
    );
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.tile != tile;
}

class _StarPainter extends CustomPainter {
  _StarPainter(this.p, this.time) : super(repaint: time);
  final PixelPalette p;
  final ValueListenable<double> time;

  static final List<(double, double, double, double)> _stars = () {
    final r = Random(11);
    return [
      for (var i = 0; i < 160; i++)
        (r.nextDouble(), r.nextDouble(), r.nextDouble(), r.nextDouble() * 6.3),
    ];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final (x, y, depth, phase) in _stars) {
      // Drift slow enough to read as stillness that is alive, not travel.
      final dy = (y * size.height + t * (2 + depth * 6)) % size.height;
      final twinkle = 0.55 + 0.45 * sin(t * (0.6 + depth) + phase);
      paint
        ..color = (depth > 0.85 ? p.accentAlt : p.ink).withValues(
          alpha: (0.15 + 0.35 * depth) * twinkle,
        )
        ..strokeWidth = 1 + depth * 1.6;
      canvas.drawPoints(ui.PointMode.points, [
        Offset(x * size.width, dy),
      ], paint);
    }
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.p != p;
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.p, this.time) : super(repaint: time);
  final PixelPalette p;
  final ValueListenable<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final horizon = size.height * 0.64;
    final cx = size.width / 2;

    // The sun: a gradient disc, cut by bands that thicken towards the base.
    final sunR = size.width * 0.26;
    final sunC = Offset(cx, horizon - sunR * 0.35);
    final sunRect = Rect.fromCircle(center: sunC, radius: sunR);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width, horizon));
    canvas.drawCircle(
      sunC,
      sunR,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            p.warn.withValues(alpha: 0.35),
            p.accent.withValues(alpha: 0.30),
          ],
        ).createShader(sunRect),
    );
    final band = Paint()..color = p.background;
    for (var i = 0; i < 6; i++) {
      final y = sunC.dy + sunR * (0.05 + i * 0.16);
      canvas.drawRect(
        Rect.fromLTWH(sunRect.left, y, sunRect.width, 1.5 + i * 1.2),
        band,
      );
    }
    canvas.restore();

    final line = Paint()
      ..strokeWidth = 1
      ..color = p.accentAlt.withValues(alpha: 0.35);
    canvas.drawLine(Offset(0, horizon), Offset(size.width, horizon), line);

    // Rails converging on the vanishing point.
    for (var i = -12; i <= 12; i++) {
      final x = cx + i * size.width * 0.12;
      canvas.drawLine(
        Offset(cx + i * 6, horizon),
        Offset(x, size.height),
        line..color = p.accent.withValues(alpha: 0.22),
      );
    }
    // Sleepers rolling towards the viewer.
    const count = 14;
    for (var i = 0; i < count; i++) {
      final d = ((i + t * 0.35) % count) / count;
      final y = horizon + (size.height - horizon) * pow(d, 2.2);
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        line..color = p.accent.withValues(alpha: 0.10 + 0.25 * d),
      );
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.p != p;
}

class _MeshPainter extends CustomPainter {
  _MeshPainter(this.p, this.time) : super(repaint: time);
  final PixelPalette p;
  final ValueListenable<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value * 0.06;
    final r = max(size.width, size.height) * 0.75;
    final blobs = [
      (0.25 + 0.2 * cos(t), 0.30 + 0.15 * sin(t * 1.3), p.accent, 0.20),
      (0.75 + 0.15 * sin(t * 0.8), 0.65 + 0.2 * cos(t), p.accentAlt, 0.14),
      (0.50 + 0.3 * sin(t * 0.6), 0.95, p.surfaceAlt, 0.9),
    ];
    for (final (x, y, colour, alpha) in blobs) {
      final centre = Offset(x * size.width, y * size.height);
      canvas.drawCircle(
        centre,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              colour.withValues(alpha: alpha),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: centre, radius: r)),
      );
    }
  }

  @override
  bool shouldRepaint(_MeshPainter old) => old.p != p;
}

// ---- digital rain ----------------------------------------------------------

/// The columns of falling glyphs, kept between frames.
class _RainSim {
  final Random _r = Random(3);
  final List<_Column> columns = [];
  double _last = 0;
  Size _size = Size.zero;

  static const double cell = 16;

  void step(Size size, double t) {
    if (size != _size) {
      _size = size;
      columns
        ..clear()
        ..addAll([
          for (var i = 0; i < (size.width / cell).ceil(); i++)
            _spawn(size, true),
        ]);
      _last = t;
    }
    final dt = (t - _last).clamp(0.0, 0.2);
    _last = t;
    final rows = size.height / cell;
    for (var i = 0; i < columns.length; i++) {
      final c = columns[i];
      c.head += c.speed * dt;
      if (c.head - c.length > rows) columns[i] = _spawn(size, false);
    }
  }

  _Column _spawn(Size size, bool anywhere) => _Column(
    head: anywhere
        ? _r.nextDouble() * (size.height / cell + 20)
        : -_r.nextDouble() * 20,
    speed: 4 + _r.nextDouble() * 9,
    length: 6 + _r.nextInt(18),
    seed: _r.nextInt(1 << 20),
  );
}

class _Column {
  _Column({
    required this.head,
    required this.speed,
    required this.length,
    required this.seed,
  });
  double head;
  final double speed;
  final int length;
  final int seed;
}

/// Glyphs drawn once into a strip, then stamped from it with drawAtlas: one
/// draw call a frame, where laying out text per glyph per frame would jank.
class _GlyphAtlas {
  _GlyphAtlas._(this.image, this.count);

  final ui.Image image;
  final int count;

  // Mirrored digits, capitals and symbols. The films used half-width
  // katakana, but none of the bundled faces carry it and a phone without a
  // CJK fallback font would rain empty boxes; these exist in every face.
  static const String glyphs = '0123456789ABCDEFHKMNTXZ:.=*+<>|\$#%&';

  static final Map<String, _GlyphAtlas> _byFamily = {};

  static _GlyphAtlas of(String family) => _byFamily.putIfAbsent(family, () {
    const cell = _RainSim.cell;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (var i = 0; i < glyphs.length; i++) {
      final painter = TextPainter(
        text: TextSpan(
          text: glyphs[i],
          style: TextStyle(
            fontFamily: family,
            fontSize: 14,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      // Mirrored, like the original.
      canvas.translate(i * cell + cell, 0);
      canvas.scale(-1, 1);
      painter.paint(
        canvas,
        Offset((cell - painter.width) / 2, (cell - painter.height) / 2),
      );
      canvas.restore();
      painter.dispose();
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (glyphs.length * cell).ceil(),
      cell.ceil(),
    );
    picture.dispose();
    return _GlyphAtlas._(image, glyphs.length);
  });
}

class _RainPainter extends CustomPainter {
  _RainPainter(this.p, this.time, this.sim, this.family) : super(repaint: time);
  final PixelPalette p;
  final ValueListenable<double> time;
  final _RainSim sim;
  final String family;

  @override
  void paint(Canvas canvas, Size size) {
    sim.step(size, time.value);
    final atlas = _GlyphAtlas.of(family);
    const cell = _RainSim.cell;
    final transforms = <RSTransform>[];
    final rects = <Rect>[];
    final colours = <Color>[];
    final rows = (size.height / cell).ceil();
    // Glyphs flicker to a new character a few times a second.
    final flick = (time.value * 4).floor();

    for (var ci = 0; ci < sim.columns.length; ci++) {
      final c = sim.columns[ci];
      final head = c.head.floor();
      for (var k = 0; k < c.length; k++) {
        final row = head - k;
        if (row < 0 || row >= rows) continue;
        final g = (c.seed + row * 31 + (k < 2 ? flick : 0)) % atlas.count;
        transforms.add(
          RSTransform.fromComponents(
            rotation: 0,
            scale: 1,
            anchorX: 0,
            anchorY: 0,
            translateX: ci * cell,
            translateY: row * cell,
          ),
        );
        rects.add(Rect.fromLTWH(g * cell, 0, cell, cell));
        final fade = 1 - k / c.length;
        colours.add(
          k == 0
              ? p.ink.withValues(alpha: 0.55)
              : p.accent.withValues(alpha: 0.32 * fade),
        );
      }
    }
    if (transforms.isEmpty) return;
    canvas.drawAtlas(
      atlas.image,
      transforms,
      rects,
      colours,
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_RainPainter old) => old.p != p || old.family != family;
}

/// One backdrop, held still, for choosing between them.
class BackdropPreview extends StatelessWidget {
  const BackdropPreview({
    super.key,
    required this.backdrop,
    required this.palette,
    required this.family,
  });

  final Backdrop backdrop;
  final PixelPalette palette;
  final String family;

  static final ValueNotifier<double> _still = ValueNotifier(14);

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final CustomPainter? painter = switch (backdrop) {
      Backdrop.solid => null,
      Backdrop.scanlines => _ScanlinePainter(p),
      Backdrop.rain => _RainPainter(p, _still, _RainSim(), family),
      Backdrop.stars => _StarPainter(p, _still),
      Backdrop.grid => _GridPainter(p, _still),
      Backdrop.mesh => _MeshPainter(p, _still),
      Backdrop.grain => _DotGrainPainter(p),
      Backdrop.graph => _GraphPainter(p),
      Backdrop.circuit => PatternPainter(BackdropPatterns.circuit, p),
      Backdrop.topography => PatternPainter(BackdropPatterns.topography, p),
    };
    return ClipRect(
      child: ColoredBox(
        color: p.background,
        child: painter == null
            ? const SizedBox.expand()
            : CustomPaint(painter: painter, child: const SizedBox.expand()),
      ),
    );
  }
}

/// Grain for a thumbnail: the real one is a decoded tile, which a preview
/// should not wait on.
class _DotGrainPainter extends CustomPainter {
  _DotGrainPainter(this.p);
  final PixelPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Random(5);
    final paint = Paint()..color = p.ink.withValues(alpha: 0.06);
    for (var i = 0; i < (size.width * size.height / 18).round(); i++) {
      canvas.drawRect(
        Rect.fromLTWH(
          r.nextDouble() * size.width,
          r.nextDouble() * size.height,
          1,
          1,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DotGrainPainter old) => old.p != p;
}
