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

import 'theme.dart';

const double _lift = 3;

class PixelIcon extends StatelessWidget {
  const PixelIcon(this.name, {super.key, this.size = 16, this.color});

  final String name;

  final double size;
  final Color? color;

  /// The sprite's own width in pixels.
  int get _base => name == 'mask' ? 32 : 16;

  /// [size], moved to the nearest size at which every sprite pixel covers
  /// a whole number of screen pixels. Drawn at, say, 11 or 14 on a 2.625×
  /// screen, nearest-neighbour scaling made some strokes one screen pixel
  /// wide and their neighbours two — the same icon looked lopsided, and
  /// two icons at one size looked different.
  static double snapped(double size, int base, double ratio) {
    final scale = (size * ratio / base).round().clamp(1, 1 << 10);
    return scale * base / ratio;
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final drawn = snapped(size, _base, ratio);
    return Image.asset(
      'packages/bytechat_ui/assets/icons/$name.png',
      width: drawn,
      height: drawn,
      color: color ?? context.pal.ink,
      filterQuality: FilterQuality.none,
      isAntiAlias: false,
      excludeFromSemantics: true,
      // A sprite missing from the bundle — after a hot restart that added
      // one, say — leaves a gap rather than Flutter's broken-image box.
      errorBuilder: (_, _, _) => SizedBox(width: drawn, height: drawn),
    );
  }
}

enum PixelButtonKind { primary, ghost, danger }

class PixelButton extends StatefulWidget {
  const PixelButton({
    super.key,
    required this.label,
    this.onPressed,
    this.kind = PixelButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final PixelButtonKind kind;

  final String? icon;

  final bool busy;
  final bool expand;
  final bool compact;

  @override
  State<PixelButton> createState() => _PixelButtonState();
}

/// Raised (or, pressed, sunken) edges: light top-left, dark bottom-right.
Border _bevel(PixelPalette p, {bool sunk = false}) {
  final light = BorderSide(color: Colors.white, width: 2);
  final dark = BorderSide(color: p.border, width: 2);
  return sunk
      ? Border(top: dark, left: dark, bottom: light, right: light)
      : Border(top: light, left: light, bottom: dark, right: dark);
}

class _PixelButtonState extends State<PixelButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final shape = context.shape;
    final enabled = widget.onPressed != null && !widget.busy;
    final height = widget.compact ? 40.0 : 50.0;
    // The lifted block — a hard offset shadow — belongs to the brutalist
    // style alone now; elsewhere a primary button is a flat, rounded fill.
    final raised =
        widget.kind == PixelButtonKind.primary &&
        shape.finish == CardFinish.shadow;

    final (Color fill, Color line, Color fg) = switch (widget.kind) {
      PixelButtonKind.primary => (p.accentFill, p.accentFill, p.onAccent),
      PixelButtonKind.ghost => (p.surfaceAlt, p.border, p.ink),
      // Opaque, so no background pattern runs behind the label.
      PixelButtonKind.danger => (p.surface, p.danger, p.danger),
    };

    final body = Container(
      height: height,
      width: widget.expand ? double.infinity : null,
      padding: EdgeInsets.symmetric(horizontal: widget.expand ? 12 : 18),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: enabled ? fill : p.surfaceAlt,
        borderRadius: shape.corners,
        gradient: enabled && shape.finish == CardFinish.gloss
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.lerp(fill, Colors.white, 0.18)!, fill],
              )
            : null,
        border: shape.finish == CardFinish.bevel
            ? _bevel(p, sunk: _down && enabled)
            : Border.all(color: enabled ? line : p.border, width: 1),
      ),
      child: widget.busy
          ? PixelLoader(color: fg, size: 12)
          : Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[
                  PixelIcon(
                    widget.icon!,
                    size: 16,
                    color: enabled ? fg : p.inkDim,
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(
                    widget.label.toUpperCase(),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: enabled ? fg : p.inkDim,
                    ),
                  ),
                ),
              ],
            ),
    );

    if (!raised) {
      return _tappable(enabled, body);
    }

    final sunk = _down && enabled;
    return _tappable(
      enabled,
      Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: _lift, top: _lift),
            child: Container(
              color: enabled ? p.border : Colors.transparent,
              child: Opacity(opacity: 0, child: body),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(
              left: sunk ? _lift : 0,
              top: sunk ? _lift : 0,
              right: sunk ? 0 : _lift,
              bottom: sunk ? 0 : _lift,
            ),
            child: body,
          ),
        ],
      ),
    );
  }

  Widget _tappable(bool enabled, Widget child) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                widget.onPressed!();
              }
            : null,
        child: child,
      ),
    );
  }
}

class PixelIconButton extends StatelessWidget {
  const PixelIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.color,
    this.tooltip,
    this.size = 16,
  });

  final String icon;
  final VoidCallback? onTap;
  final Color? color;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: SizedBox(
        // 44 wide: still a full touch target, but narrow glyphs (the three
        // dots) no longer sit a thumb's width from their neighbours.
        width: 44,
        height: 48,
        child: Center(
          child: PixelIcon(
            icon,
            size: size,
            color: onTap == null
                ? p.inkDim
                : (color ?? IconTheme.of(context).color ?? p.ink),
          ),
        ),
      ),
    );
    return tooltip == null ? child : Tooltip(message: tooltip!, child: child);
  }
}

class PixelSegment extends StatelessWidget {
  const PixelSegment({
    super.key,
    required this.options,
    required this.index,
    required this.onChanged,
  });

  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final still = prefersNoMotion(context);
    final corners = context.shape.corners;
    return Container(
      decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: corners),
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        height: 38,
        child: Stack(
          children: [
            AnimatedAlign(
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              alignment: Alignment(
                options.length < 2 ? 0 : (index / (options.length - 1)) * 2 - 1,
                0,
              ),
              child: FractionallySizedBox(
                widthFactor: 1 / options.length,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.accentFill,
                    borderRadius: corners,
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < options.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onChanged(i);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: still
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                color: i == index ? p.onAccent : p.inkDim,
                              ) ??
                              const TextStyle(),
                          child: Text(options[i].toUpperCase()),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class PixelField extends StatelessWidget {
  const PixelField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.prefixText,
    this.obscure = false,
    this.validator,
    this.keyboardType,
    this.inputFormatters,
    this.autofocus = false,
    this.autocorrect = false,
    this.textCapitalization = TextCapitalization.none,
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.suffix,
    this.letterSpacing,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? helper;
  final String? prefixText;
  final bool obscure;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool autofocus;
  final bool autocorrect;
  final TextCapitalization textCapitalization;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final Widget? suffix;
  final double? letterSpacing;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Unlabelled when the field is its own context — a search bar sitting
        // in the app bar needs the height more than it needs a caption.
        if (label.isNotEmpty) ...[
          Text(label.toUpperCase(), style: text.titleSmall),
          const SizedBox(height: 7),
        ],
        TextFormField(
          controller: controller,
          enabled: enabled,
          obscureText: obscure,
          obscuringCharacter: '•',
          validator: validator,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          autofocus: autofocus,
          autocorrect: autocorrect,
          enableSuggestions: autocorrect,
          textCapitalization: textCapitalization,
          textInputAction: textInputAction,
          onFieldSubmitted: onSubmitted,
          onChanged: onChanged,
          cursorColor: p.accent,
          cursorWidth: 9,
          cursorRadius: Radius.zero,
          style: text.bodyLarge?.copyWith(letterSpacing: letterSpacing),
          decoration: InputDecoration(
            hintText: hint,
            helperText: helper,
            prefixText: prefixText,
            prefixStyle: text.bodyLarge?.copyWith(color: p.accent),
            suffixIcon: suffix,
            suffixIconConstraints: const BoxConstraints(
              minWidth: 48,
              minHeight: 48,
            ),
          ),
        ),
      ],
    );
  }
}

class PixelTag extends StatelessWidget {
  const PixelTag(this.label, {super.key, this.color, this.icon});

  final String label;
  final Color? color;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = color ?? p.inkDim;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          PixelIcon(icon!, size: 12, color: c),
          const SizedBox(width: 4),
        ],
        Text(
          label.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: c),
        ),
      ],
    );
  }
}

class PixelCard extends StatelessWidget {
  const PixelCard({
    super.key,
    required this.child,
    this.color,
    this.borderColor,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final Color? color;
  final Color? borderColor;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final shape = context.shape;
    final fill = color ?? p.surface;
    final line = borderColor ?? p.border;

    final card = Container(
      width: double.infinity,
      padding: shape.finish == CardFinish.strip
          ? padding.copyWith(left: padding.left + 3)
          : padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: shape.corners,
        gradient: shape.finish == CardFinish.gloss
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.center,
                colors: [Color.lerp(fill, Colors.white, 0.06)!, fill],
              )
            : null,
        border: switch (shape.finish) {
          CardFinish.bevel => _bevel(p),
          CardFinish.shadow => Border.all(color: line, width: shape.border),
          // A strip down the left, as on a cassette label, in the accent —
          // or in the warning colour the caller asked the border to be.
          // (The strip itself is painted over the top, below: Flutter will
          // not round a border whose sides differ in colour.)
          CardFinish.strip => Border.all(color: p.border),
          _ =>
            borderColor == null && shape.finish == CardFinish.plain
                ? Border.all(color: p.border.withValues(alpha: 0.6))
                : Border.all(color: line),
        },
        boxShadow: shape.finish == CardFinish.shadow
            ? [BoxShadow(color: p.ink, offset: const Offset(4, 4))]
            : null,
      ),
      foregroundDecoration: shape.finish == CardFinish.strip
          ? BoxDecoration(
              border: Border(
                left: BorderSide(color: borderColor ?? p.accent, width: 3),
              ),
            )
          : null,
      child: child,
    );
    return shape.finish == CardFinish.strip
        ? ClipRRect(borderRadius: shape.corners, child: card)
        : card;
  }
}

class PixelSectionLabel extends StatelessWidget {
  const PixelSectionLabel(this.label, {super.key, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(color: color),
      ),
    );
  }
}

class PixelLoader extends StatefulWidget {
  const PixelLoader({super.key, this.color, this.size = 16});

  final Color? color;
  final double size;

  @override
  State<PixelLoader> createState() => _PixelLoaderState();
}

class _PixelLoaderState extends State<PixelLoader>
    with SingleTickerProviderStateMixin {
  static const List<String> _frames = ['▖', '▘', '▝', '▗'];

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 640),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.pal.accent;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final i = (_c.value * _frames.length).floor() % _frames.length;
        return Text(
          _frames[i],
          style: TextStyle(
            fontFamily: context.look.display.family,
            fontSize: widget.size * 1.3 * context.look.display.scale,
            height: 1,
            color: color,
          ),
        );
      },
    );
  }
}

class PixelStatusLine extends StatelessWidget {
  const PixelStatusLine(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const PixelLoader(size: 12),
        const SizedBox(width: 8),
        Text(
          label.toUpperCase(),
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ],
    );
  }
}

class PixelLoadingView extends StatelessWidget {
  const PixelLoadingView({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PixelIcon('mask', size: 64, color: context.pal.border),
            const SizedBox(height: 26),
            PixelStatusLine(label),
          ],
        ),
      ),
    );
  }
}

/// Whether to skip an animation: the system asked for less, or the owner
/// turned motion off.
bool prefersNoMotion(BuildContext context) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
    context.look.motionLevel == MotionLevel.off;

class PixelEntrance extends StatelessWidget {
  const PixelEntrance({
    super.key,
    required this.child,
    this.from = 10,
    this.duration = const Duration(milliseconds: 180),
  });

  final Widget child;
  final double from;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    if (prefersNoMotion(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (from * (1 - t)).roundToDouble()),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// The motion of the style in use, for routes, which are built before any
/// context of their own exists. Kept current by the app root.
StyleMotion currentStyleMotion = const StyleMotion();

/// A shared-axis step forward: a short slide and a fade, timed by the style.
class PixelPageRoute<T> extends PageRouteBuilder<T> {
  PixelPageRoute({required WidgetBuilder builder, super.settings})
    : super(
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: currentStyleMotion.page,
        reverseTransitionDuration: currentStyleMotion.page * 0.75,
        transitionsBuilder: (context, animation, _, child) {
          if (prefersNoMotion(context)) return child;
          final curved = CurvedAnimation(
            parent: animation,
            curve: currentStyleMotion.curve,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: AnimatedBuilder(
              animation: curved,
              builder: (context, child) => Transform.translate(
                offset: Offset((24 * (1 - curved.value)).roundToDouble(), 0),
                child: child,
              ),
              child: child,
            ),
          );
        },
      );
}

PreferredSizeWidget pixelAppBar(
  BuildContext context, {
  String? title,
  Widget? titleWidget,
  List<Widget> actions = const [],
  bool showBack = true,
}) {
  final canPop = showBack && Navigator.of(context).canPop();
  return AppBar(
    automaticallyImplyLeading: false,
    leadingWidth: canPop ? 44 : 0,
    leading: canPop
        ? PixelIconButton(
            icon: 'chevron_left',
            tooltip: 'Back',
            onTap: () => Navigator.of(context).maybePop(),
          )
        : null,
    titleSpacing: canPop ? 4 : 20,
    title: titleWidget ?? AnimatedTitle((title ?? '').toUpperCase()),
    actions: [...actions, const SizedBox(width: 8)],
  );
}

/// A labelled on/off row, as used on the settings screens.
class PixelSwitchRow extends StatelessWidget {
  const PixelSwitchRow({
    super.key,
    required this.label,
    required this.description,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String description;

  /// Null while the stored value is still being read.
  final bool? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final on = value ?? false;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: InkWell(
        onTap: value == null ? null : onTap,
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(), style: text.titleSmall),
                    const SizedBox(height: 3),
                    Text(description, style: text.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 40,
                height: 22,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  border: Border.all(color: on ? p.accent : p.border, width: 1),
                ),
                child: AnimatedAlign(
                  duration: prefersNoMotion(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 14,
                    height: 16,
                    color: on ? p.accent : p.border,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A screen title that types itself out, or resolves out of random glyphs,
/// once per visit — whichever the style calls for, and neither when motion
/// is reduced. Capped at 400ms whatever the length, and read out whole by
/// screen readers from the first frame.
class AnimatedTitle extends StatefulWidget {
  const AnimatedTitle(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  State<AnimatedTitle> createState() => _AnimatedTitleState();
}

class _AnimatedTitleState extends State<AnimatedTitle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (widget.text.length * 30).clamp(120, 400)),
  );
  bool _started = false;

  static const _glyphs = r'#$%&*+=<>?@[]{}/\|01';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final motion = context.look.style.motion;
    final animate =
        (motion.typeTitles || motion.scrambleTitles) &&
        context.look.motionLevel == MotionLevel.full &&
        !prefersNoMotion(context);
    if (animate) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String _frame(double t) {
    final text = widget.text;
    if (t >= 1) return text;
    final shown = (text.length * Curves.easeOut.transform(t)).floor();
    if (!context.look.style.motion.scrambleTitles) {
      return text.substring(0, shown);
    }
    final seed = (t * 40).floor();
    final buffer = StringBuffer(text.substring(0, shown));
    for (var i = shown; i < text.length; i++) {
      buffer.write(
        text[i] == ' ' ? ' ' : _glyphs[(i * 7 + seed) % _glyphs.length],
      );
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Text(
          _frame(_c.value),
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: widget.style,
        ),
      ),
    );
  }
}
