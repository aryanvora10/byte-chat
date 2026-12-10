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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/media/media_prep.dart';
import '../services/media/photo_edit.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_kit.dart';

/// One photo out of the editor, ready to send.
class EditedPhoto {
  const EditedPhoto({required this.bytes, required this.caption});
  final Uint8List bytes;
  final String caption;
}

class PhotoEditResult {
  const PhotoEditResult({required this.photos, required this.hd});
  final List<EditedPhoto> photos;
  final bool hd;
}

enum _Tool { none, crop, draw, redact }

enum _Grip { topLeft, topRight, bottomLeft, bottomRight, move }

/// Crop, turn, draw on and redact photos before they are sent, and caption
/// them. Several at once, each with its own edits.
///
/// Edits are kept as instructions — a crop rectangle, lines, regions — and
/// only burned into pixels when sending, from a fresh decode at sending
/// size. So the preview stays fast, undo is cheap, and the photo sent is as
/// sharp as the original allows.
class PhotoEditScreen extends StatefulWidget {
  const PhotoEditScreen({
    super.key,
    required this.photos,
    required this.recipient,
    this.forAvatar = false,
  });

  final List<Uint8List> photos;
  final String recipient;

  /// Choosing a profile picture: one photo, cropped square, no caption.
  final bool forAvatar;

  @override
  State<PhotoEditScreen> createState() => _PhotoEditScreenState();
}

class _PhotoEditScreenState extends State<PhotoEditScreen> {
  static const int _previewSide = 1440;
  static const _colours = [
    Color(0xFFFFFFFF),
    Color(0xFF000000),
    Color(0xFFE5484D),
    Color(0xFFF5C542),
    Color(0xFF4CC38A),
    Color(0xFF3E8EF7),
  ];

  late final List<Uint8List> _photos = [...widget.photos];
  late final List<PhotoEdits> _edits = [for (final _ in _photos) PhotoEdits()];
  final Map<Uint8List, ui.Image> _decoded = {};
  final Map<Redaction, ui.Image> _mosaics = {};
  final _caption = TextEditingController();

  int _index = 0;
  late _Tool _tool = widget.forAvatar ? _Tool.crop : _Tool.none;
  Color _colour = _colours[2];
  bool _thick = false;
  RedactStyle _redactStyle = RedactStyle.pixelate;
  late bool _square = widget.forAvatar;
  bool _hd = false;
  bool _busy = false;
  bool _failed = false;

  Redaction? _drafting;
  Offset? _draftStart;
  _Grip? _grip;

  PhotoEdits get _current => _edits[_index];
  Uint8List get _raw => _photos[_index];
  ui.Image? get _image => _decoded[_raw];

  /// Animated pictures are sent as they are. Editing one would flatten it
  /// to a single frame, so the tools are not offered.
  bool get _animated {
    final kind = MediaPrep.sniff(_raw);
    return kind == 'image/gif' || kind == 'image/webp';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final image in _decoded.values) {
      image.dispose();
    }
    for (final image in _mosaics.values) {
      image.dispose();
    }
    _caption.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final raw = _raw;
    if (_decoded.containsKey(raw)) return;
    try {
      final image = await PhotoRender.decode(raw, maxSide: _previewSide);
      if (!mounted) {
        image.dispose();
        return;
      }
      // Only a few at a time: each is several megabytes of pixels.
      while (_decoded.length >= 3) {
        final oldest = _decoded.keys.firstWhere((k) => k != raw);
        _decoded.remove(oldest)?.dispose();
      }
      setState(() {
        _decoded[raw] = image;
        _failed = false;
        if (widget.forAvatar && _current.crop == PhotoEdits.full) {
          // Start from the largest centred square, which is usually right.
          final turned = _turned(image);
          final side = min(turned.width, turned.height);
          final w = side / turned.width;
          final h = side / turned.height;
          _current.crop = Rect.fromLTWH((1 - w) / 2, (1 - h) / 2, w, h);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _select(int index) {
    if (index == _index) return;
    _current.caption = _caption.text;
    setState(() {
      _index = index;
      _tool = _Tool.none;
      _failed = false;
    });
    _caption.text = _current.caption;
    _load();
  }

  void _remove(int index) {
    if (_photos.length <= 1) return;
    _current.caption = _caption.text;
    setState(() {
      _photos.removeAt(index);
      _edits.removeAt(index);
      _index = min(_index, _photos.length - 1);
    });
    _caption.text = _current.caption;
    _load();
  }

  void _rotate() {
    HapticFeedback.selectionClick();
    setState(() => _current.rotateClockwise());
  }

  void _undo() {
    if (_current.marks.isEmpty) return;
    setState(() {
      final last = _current.marks.removeLast();
      if (last is Redaction) _mosaics.remove(last)?.dispose();
    });
  }

  Future<void> _send() async {
    _current.caption = _caption.text;
    setState(() => _busy = true);
    try {
      final side = _hd ? 2560 : 1600;
      final out = <EditedPhoto>[];
      for (var i = 0; i < _photos.length; i++) {
        final edits = _edits[i];
        if (edits.untouched) {
          // Nothing to burn in: the original goes, so nothing is lost to an
          // extra round of encoding.
          out.add(EditedPhoto(bytes: _photos[i], caption: edits.caption));
          continue;
        }
        final full = await PhotoRender.decode(_photos[i], maxSide: side);
        try {
          final bytes = await PhotoRender.render(full, edits, maxSide: side);
          out.add(EditedPhoto(bytes: bytes, caption: edits.caption));
        } finally {
          full.dispose();
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(PhotoEditResult(photos: out, hd: _hd));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('could not prepare: $e')));
      }
    }
  }

  // ---- geometry -------------------------------------------------------

  /// The part of the photo on screen: all of it while cropping, so the crop
  /// can be pulled back out; otherwise just what will be sent.
  Rect get _shown => _tool == _Tool.crop ? PhotoEdits.full : _current.crop;

  Size _turned(ui.Image image) =>
      PhotoRender.rotatedSize(image.width, image.height, _current.quarterTurns);

  Rect _viewRect(Size area, ui.Image image) {
    final turned = _turned(image);
    final shown = _shown;
    final w = shown.width * turned.width;
    final h = shown.height * turned.height;
    final scale = min(area.width / w, area.height / h);
    final size = Size(w * scale, h * scale);
    return Offset(
          (area.width - size.width) / 2,
          (area.height - size.height) / 2,
        ) &
        size;
  }

  Offset _toPhoto(Offset local, Rect view) {
    final shown = _shown;
    return Offset(
      (shown.left + (local.dx - view.left) / view.width * shown.width).clamp(
        0.0,
        1.0,
      ),
      (shown.top + (local.dy - view.top) / view.height * shown.height).clamp(
        0.0,
        1.0,
      ),
    );
  }

  // ---- gestures -------------------------------------------------------

  void _panStart(Offset local, Rect view) {
    final at = _toPhoto(local, view);
    switch (_tool) {
      case _Tool.draw:
        setState(
          () => _current.marks.add(
            Stroke(color: _colour, width: _thick ? 0.03 : 0.012, points: [at]),
          ),
        );
      case _Tool.redact:
        _draftStart = at;
        setState(
          () => _drafting = Redaction(
            rect: Rect.fromPoints(at, at),
            style: _redactStyle,
          ),
        );
      case _Tool.crop:
        _grip = _gripAt(local, view);
        _draftStart = at;
      case _Tool.none:
        break;
    }
  }

  void _panUpdate(Offset local, Rect view) {
    final at = _toPhoto(local, view);
    switch (_tool) {
      case _Tool.draw:
        final stroke = _current.marks.lastOrNull;
        if (stroke is Stroke) setState(() => stroke.points.add(at));
      case _Tool.redact:
        final start = _draftStart;
        if (start != null) {
          setState(() => _drafting?.rect = Rect.fromPoints(start, at));
        }
      case _Tool.crop:
        _dragCrop(at);
      case _Tool.none:
        break;
    }
  }

  Future<void> _panEnd() async {
    if (_tool == _Tool.redact) {
      final draft = _drafting;
      setState(() {
        _drafting = null;
        _draftStart = null;
      });
      // A tap, not a drag: nothing meant.
      if (draft == null ||
          draft.rect.width < 0.02 ||
          draft.rect.height < 0.02) {
        return;
      }
      setState(() => _current.marks.add(draft));
      final image = _image;
      if (draft.style == RedactStyle.pixelate && image != null) {
        final tiny = await PhotoRender.mosaic(
          image,
          _current.quarterTurns,
          draft.rect,
        );
        if (!mounted || !_current.marks.contains(draft)) {
          tiny.dispose();
          return;
        }
        setState(() => _mosaics[draft] = tiny);
      }
    }
    _grip = null;
    _draftStart = null;
  }

  _Grip? _gripAt(Offset local, Rect view) {
    final c = _current.crop;
    Offset corner(double x, double y) =>
        Offset(view.left + x * view.width, view.top + y * view.height);
    const reach = 32.0;
    final corners = {
      _Grip.topLeft: corner(c.left, c.top),
      _Grip.topRight: corner(c.right, c.top),
      _Grip.bottomLeft: corner(c.left, c.bottom),
      _Grip.bottomRight: corner(c.right, c.bottom),
    };
    for (final MapEntry(key: grip, value: point) in corners.entries) {
      if ((point - local).distance <= reach) return grip;
    }
    final inside = Rect.fromLTRB(
      corner(c.left, c.top).dx,
      corner(c.left, c.top).dy,
      corner(c.right, c.bottom).dx,
      corner(c.right, c.bottom).dy,
    );
    return inside.contains(local) ? _Grip.move : null;
  }

  void _dragCrop(Offset at) {
    final grip = _grip;
    final image = _image;
    final start = _draftStart;
    if (grip == null || image == null || start == null) return;
    const minSide = 0.08;
    var c = _current.crop;

    if (grip == _Grip.move) {
      final d = at - start;
      final dx = d.dx.clamp(-c.left, 1 - c.right);
      final dy = d.dy.clamp(-c.top, 1 - c.bottom);
      c = c.shift(Offset(dx, dy));
      _draftStart = at;
    } else {
      var l = c.left, t = c.top, r = c.right, b = c.bottom;
      switch (grip) {
        case _Grip.topLeft:
          l = min(at.dx, r - minSide);
          t = min(at.dy, b - minSide);
        case _Grip.topRight:
          r = max(at.dx, l + minSide);
          t = min(at.dy, b - minSide);
        case _Grip.bottomLeft:
          l = min(at.dx, r - minSide);
          b = max(at.dy, t + minSide);
        case _Grip.bottomRight:
          r = max(at.dx, l + minSide);
          b = max(at.dy, t + minSide);
        case _Grip.move:
          break;
      }
      c = Rect.fromLTRB(l, t, r, b);
      if (_square) c = _squared(c, grip, _turned(image));
    }
    setState(() => _current.crop = c);
  }

  /// Square in pixels, not in 0..1: the photo is rarely square itself.
  Rect _squared(Rect c, _Grip grip, Size turned) {
    final side = min(c.width * turned.width, c.height * turned.height);
    final w = side / turned.width;
    final h = side / turned.height;
    return switch (grip) {
      _Grip.topLeft => Rect.fromLTRB(
        c.right - w,
        c.bottom - h,
        c.right,
        c.bottom,
      ),
      _Grip.topRight => Rect.fromLTRB(
        c.left,
        c.bottom - h,
        c.left + w,
        c.bottom,
      ),
      _Grip.bottomLeft => Rect.fromLTRB(c.right - w, c.top, c.right, c.top + h),
      _ => Rect.fromLTRB(c.left, c.top, c.left + w, c.top + h),
    };
  }

  void _pickTool(_Tool tool) {
    HapticFeedback.selectionClick();
    setState(() {
      _tool = _tool == tool ? _Tool.none : tool;
      if (_tool == _Tool.crop && _square) {
        final image = _image;
        if (image != null) {
          _current.crop = _squared(
            _current.crop,
            _Grip.bottomRight,
            _turned(image),
          );
        }
      }
    });
  }

  // ---- layout ---------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final editable = !_animated;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: pixelAppBar(
        context,
        title: widget.forAvatar
            ? 'profile picture'
            : (_photos.length == 1
                  ? 'edit'
                  : 'edit ${_index + 1}/${_photos.length}'),
        actions: [
          if (!widget.forAvatar)
            GestureDetector(
              onTap: () => setState(() => _hd = !_hd),
              child: Tooltip(
                message: _hd
                    ? 'HD: sharper, larger, slower to send'
                    : 'Standard size',
                child: Container(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 12,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: _hd ? p.accent : p.inkDim),
                    color: _hd ? p.accent : null,
                  ),
                  child: Center(
                    child: Text(
                      'HD',
                      style: text.labelSmall?.copyWith(
                        color: _hd ? p.onAccent : p.inkDim,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          if (editable) ...[
            PixelIconButton(
              icon: 'reply',
              tooltip: 'Undo',
              onTap: _current.marks.isEmpty ? null : _undo,
            ),
            PixelIconButton(icon: 'refresh', tooltip: 'Rotate', onTap: _rotate),
          ],
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: _canvas(p, text)),
            if (editable) _options(p, text),
            if (editable) _tools(p, text),
            if (_photos.length > 1) _strip(p),
            _captionRow(p, text),
          ],
        ),
      ),
    );
  }

  Widget _canvas(PixelPalette p, TextTheme text) {
    final image = _image;
    if (_failed) {
      return Center(
        child: Text(
          'could not open this picture',
          style: text.bodySmall?.copyWith(color: Colors.white),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (image == null) return const Center(child: PixelLoader(size: 16));
    if (_animated) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Image.memory(_raw, gaplessPlayback: true)),
              const SizedBox(height: 10),
              Text(
                'animated — sent as it is; editing would stop it moving',
                textAlign: TextAlign.center,
                style: text.labelSmall?.copyWith(color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final area = Size(constraints.maxWidth, constraints.maxHeight);
        final inset = Size(area.width - 24, area.height - 24);
        final view = _viewRect(inset, image).shift(const Offset(12, 12));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _panStart(d.localPosition, view),
          onPanUpdate: (d) => _panUpdate(d.localPosition, view),
          onPanEnd: (_) => _panEnd(),
          child: CustomPaint(
            size: area,
            painter: _EditPainter(
              image: image,
              edits: _current,
              shown: _shown,
              view: view,
              mosaics: _mosaics,
              drafting: _drafting,
              cropping: _tool == _Tool.crop,
              accent: p.accent,
              revision: Object.hashAll([
                _current.marks.length,
                _current.marks.lastOrNull is Stroke
                    ? (_current.marks.last as Stroke).points.length
                    : 0,
                _current.crop,
                _current.quarterTurns,
                _drafting?.rect,
                _mosaics.length,
                _tool,
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _toolButton(String label, String icon, _Tool tool, PixelPalette p) {
    final on = _tool == tool;
    return Expanded(
      child: GestureDetector(
        onTap: () => _pickTool(tool),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: on ? p.accent : Colors.transparent,
                width: AppTheme.frame,
              ),
            ),
          ),
          child: Column(
            children: [
              PixelIcon(icon, size: 16, color: on ? p.accent : Colors.white70),
              const SizedBox(height: 4),
              Text(
                label.toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: on ? p.accent : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tools(PixelPalette p, TextTheme text) => Row(
    children: [
      _toolButton('crop', 'image', _Tool.crop, p),
      _toolButton('draw', 'send', _Tool.draw, p),
      _toolButton('redact', 'eye_off', _Tool.redact, p),
    ],
  );

  Widget _options(PixelPalette p, TextTheme text) {
    final Widget row = switch (_tool) {
      _Tool.draw => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final colour in _colours)
            GestureDetector(
              onTap: () => setState(() => _colour = colour),
              child: Container(
                width: 28,
                height: 28,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: colour,
                  border: Border.all(
                    color: colour == _colour ? p.accent : Colors.white24,
                    width: colour == _colour ? 3 : 1,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 10),
          _chip(
            _thick ? 'thick' : 'thin',
            () => setState(() => _thick = !_thick),
            p,
            text,
          ),
        ],
      ),
      _Tool.redact => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _chip(
            'pixelate',
            () => setState(() => _redactStyle = RedactStyle.pixelate),
            p,
            text,
            on: _redactStyle == RedactStyle.pixelate,
          ),
          const SizedBox(width: 8),
          _chip(
            'black out',
            () => setState(() => _redactStyle = RedactStyle.blackout),
            p,
            text,
            on: _redactStyle == RedactStyle.blackout,
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              'drag over what to hide',
              style: text.labelSmall?.copyWith(color: Colors.white54),
            ),
          ),
        ],
      ),
      _Tool.crop => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!widget.forAvatar) ...[
            _chip(
              'free',
              () => setState(() => _square = false),
              p,
              text,
              on: !_square,
            ),
            const SizedBox(width: 8),
          ],
          _chip(
            'square',
            () {
              setState(() {
                _square = true;
                final image = _image;
                if (image != null) {
                  _current.crop = _squared(
                    _current.crop,
                    _Grip.bottomRight,
                    _turned(image),
                  );
                }
              });
            },
            p,
            text,
            on: _square,
          ),
          const SizedBox(width: 8),
          _chip(
            'reset',
            () => setState(() => _current.crop = PhotoEdits.full),
            p,
            text,
          ),
        ],
      ),
      _Tool.none => const SizedBox.shrink(),
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 120),
      child: _tool == _Tool.none
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: row,
            ),
    );
  }

  Widget _chip(
    String label,
    VoidCallback onTap,
    PixelPalette p,
    TextTheme text, {
    bool on = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: on ? p.accent : null,
          border: Border.all(color: on ? p.accent : Colors.white38),
        ),
        child: Text(
          label.toUpperCase(),
          style: text.labelSmall?.copyWith(
            color: on ? p.onAccent : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _strip(PixelPalette p) {
    return SizedBox(
      height: 64,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: _photos.length,
        itemBuilder: (context, i) {
          final selected = i == _index;
          return GestureDetector(
            onTap: () => _select(i),
            onLongPress: () => _remove(i),
            child: Container(
              width: 52,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                border: Border.all(
                  color: selected ? p.accent : Colors.white24,
                  width: selected ? AppTheme.frame : 1,
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(_photos[i], fit: BoxFit.cover, cacheWidth: 120),
                  if (selected && _photos.length > 1)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: GestureDetector(
                        onTap: () => _remove(i),
                        child: Container(
                          color: Colors.black54,
                          padding: const EdgeInsets.all(2),
                          child: const PixelIcon(
                            'close',
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _captionRow(PixelPalette p, TextTheme text) {
    return Container(
      color: p.surface,
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          if (widget.forAvatar)
            Expanded(
              child: Text(
                'contacts see it after your phones next link',
                style: text.bodySmall,
              ),
            )
          else
            Expanded(
              child: TextField(
                controller: _caption,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                cursorColor: p.accent,
                style: text.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'add a caption',
                  hintStyle: text.bodyLarge?.copyWith(color: p.inkDim),
                  filled: false,
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          if (_busy)
            const SizedBox(
              width: 48,
              child: Center(child: PixelLoader(size: 12)),
            )
          else
            PixelIconButton(
              icon: widget.forAvatar ? 'check' : 'send',
              color: p.accent,
              tooltip: widget.forAvatar
                  ? 'Use this picture'
                  : 'Send to ${widget.recipient}',
              onTap: _send,
            ),
        ],
      ),
    );
  }
}

class _EditPainter extends CustomPainter {
  _EditPainter({
    required this.image,
    required this.edits,
    required this.shown,
    required this.view,
    required this.mosaics,
    required this.drafting,
    required this.cropping,
    required this.accent,
    required this.revision,
  });

  final ui.Image image;
  final PhotoEdits edits;
  final Rect shown;
  final Rect view;
  final Map<Redaction, ui.Image> mosaics;
  final Redaction? drafting;
  final bool cropping;
  final Color accent;

  /// Everything that can change while the same objects are reused, hashed:
  /// the edits are mutated in place, so identity alone would never repaint.
  final int revision;

  @override
  void paint(Canvas canvas, Size size) {
    final turned = PhotoRender.rotatedSize(
      image.width,
      image.height,
      edits.quarterTurns,
    );
    final scale = view.width / (shown.width * turned.width);

    Offset toView(Offset n) => Offset(
      view.left + (n.dx - shown.left) / shown.width * view.width,
      view.top + (n.dy - shown.top) / shown.height * view.height,
    );
    Rect rectToView(Rect n) =>
        Rect.fromPoints(toView(n.topLeft), toView(n.bottomRight));

    canvas.save();
    canvas.clipRect(view);
    canvas.save();
    canvas.translate(view.left, view.top);
    canvas.scale(scale);
    canvas.translate(-shown.left * turned.width, -shown.top * turned.height);
    PhotoRender.applyRotation(
      canvas,
      edits.quarterTurns,
      image.width,
      image.height,
    );
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();

    for (final mark in [...edits.marks, ?drafting]) {
      if (mark is! Redaction) continue;
      final rect = rectToView(mark.rect);
      final tiny = mosaics[mark];
      if (mark.style == RedactStyle.blackout) {
        canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
      } else if (tiny != null) {
        canvas.drawImageRect(
          tiny,
          Rect.fromLTWH(0, 0, tiny.width.toDouble(), tiny.height.toDouble()),
          rect,
          Paint()..filterQuality = FilterQuality.none,
        );
      } else {
        // Still being worked out, or being dragged: show where it will go.
        canvas.drawRect(rect, Paint()..color = const Color(0xAA000000));
        canvas.drawRect(
          rect,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }

    final shortSide = min(turned.width, turned.height) * scale;
    for (final mark in edits.marks) {
      if (mark is! Stroke || mark.points.isEmpty) continue;
      final paint = Paint()
        ..color = mark.color
        ..strokeWidth = mark.width * shortSide
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final first = toView(mark.points.first);
      if (mark.points.length == 1) {
        canvas.drawCircle(
          first,
          paint.strokeWidth / 2,
          Paint()..color = mark.color,
        );
        continue;
      }
      final path = Path()..moveTo(first.dx, first.dy);
      for (final point in mark.points.skip(1)) {
        final v = toView(point);
        path.lineTo(v.dx, v.dy);
      }
      canvas.drawPath(path, paint);
    }
    canvas.restore();

    if (cropping) {
      final crop = rectToView(edits.crop);
      final shade = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(view)
        ..addRect(crop);
      canvas.drawPath(shade, Paint()..color = const Color(0xAA000000));
      canvas.drawRect(
        crop,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final grip = Paint()..color = accent;
      for (final corner in [
        crop.topLeft,
        crop.topRight,
        crop.bottomLeft,
        crop.bottomRight,
      ]) {
        canvas.drawRect(
          Rect.fromCenter(center: corner, width: 14, height: 14),
          grip,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_EditPainter old) =>
      old.image != image ||
      old.revision != revision ||
      old.view != view ||
      old.shown != shown ||
      old.cropping != cropping;
}
