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
import 'package:provider/provider.dart';

import 'theme_controller.dart';
import 'theme.dart';
import 'backdrop.dart';
import 'pixel_kit.dart';
import 'credits_screen.dart';

/// Style, reading font, background and motion.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themes = context.watch<ThemeController>();
    final look = themes.look;
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'appearance'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const PixelSectionLabel('style'),
          for (final style in UiStyles.all)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Theme(
                // Each card is drawn in its own style: what you see is what
                // you get.
                data: AppTheme.build(Look(style: style)),
                child: _StyleCard(
                  style: style,
                  selected: look.style.id == style.id,
                  onTap: () => themes.selectStyle(style.id),
                ),
              ),
            ),
          const PixelSectionLabel('reading font'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'For messages and everything you read.',
              style: text.bodySmall,
            ),
          ),
          _FontRow(
            font: look.style.body,
            label: 'style default · ${look.style.body.label}',
            selected: look.bodyOverride == null,
            onTap: () => themes.selectBody(null),
          ),
          for (final font in AppFont.bodyFonts)
            if (font != look.style.body)
              _FontRow(
                font: font,
                label: font.label,
                selected: look.bodyOverride == font,
                onTap: () => themes.selectBody(font),
              ),
          const PixelSectionLabel('heading font'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'For screen titles only — the place for a louder, more retro '
              'face. Messages keep the reading font.',
              style: text.bodySmall,
            ),
          ),
          _FontRow(
            font: look.style.display,
            weight: look.style.displayWeight,
            heading: true,
            label: 'style default · ${look.style.display.label}',
            selected: look.displayOverride == null,
            onTap: () => themes.selectDisplay(null),
          ),
          for (final font in AppFont.headingFonts)
            if (font != look.style.display)
              _FontRow(
                font: font,
                heading: true,
                label: font.label,
                selected: look.displayOverride == font,
                onTap: () => themes.selectDisplay(font),
              ),
          const PixelSectionLabel('background'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.78,
              children: [
                _BackdropTile(
                  backdrop: look.style.backdrop,
                  label: 'style default',
                  selected: look.backdropOverride == null,
                  onTap: () => themes.selectBackdrop(null),
                ),
                for (final backdrop in Backdrop.values)
                  if (backdrop != look.style.backdrop)
                    _BackdropTile(
                      backdrop: backdrop,
                      label: backdrop.label,
                      selected: look.backdropOverride == backdrop,
                      onTap: () => themes.selectBackdrop(backdrop),
                    ),
              ],
            ),
          ),
          const PixelSectionLabel('motion'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PixelSegment(
              options: [for (final m in MotionLevel.values) m.label],
              index: look.motionLevel.index,
              onChanged: (i) => themes.selectMotion(MotionLevel.values[i]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Text(switch (look.motionLevel) {
              MotionLevel.full =>
                'Backgrounds move, titles type themselves out. Moving '
                    'backgrounds hold still behind an open chat, and when '
                    'the phone asks for less motion.',
              MotionLevel.reduced =>
                'Backgrounds hold still; small transitions stay.',
              MotionLevel.off => 'Nothing moves that does not have to.',
            }, style: text.bodySmall),
          ),
          const SizedBox(height: 20),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(PixelPageRoute(builder: (_) => const CreditsScreen())),
              child: Text(
                'WHERE THE FONTS AND BACKGROUNDS COME FROM',
                style: text.labelSmall?.copyWith(color: p.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final UiStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final shape = context.shape;
    final text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        // As tall as its text needs, never less than this: a fixed height
        // overflowed with the larger heading faces and with big system text.
        constraints: const BoxConstraints(minHeight: 132),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: shape.corners,
          border: Border.all(
            color: selected ? p.accent : p.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 128,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BackdropPreview(
                      backdrop: style.backdrop,
                      palette: p,
                      family: style.display.family,
                    ),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _MiniBubble(text: 'see you at 8?', mine: false),
                          const SizedBox(height: 5),
                          _MiniBubble(text: 'on my way', mine: true),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              style.label.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleLarge?.copyWith(color: p.accent),
                            ),
                          ),
                          if (selected)
                            PixelIcon('check', size: 16, color: p.accent),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        style.mood,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${style.body.label} · ${style.backdrop.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          for (final c in p.swatches)
                            Container(
                              width: 18,
                              height: 10,
                              margin: const EdgeInsets.only(right: 4),
                              decoration: BoxDecoration(
                                color: c,
                                border: Border.all(color: p.border),
                              ),
                            ),
                        ],
                      ),
                    ],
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

class _MiniBubble extends StatelessWidget {
  const _MiniBubble({required this.text, required this.mine});

  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final style = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: p.ink, fontSize: 11, height: 1.2);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: mine ? p.surface : p.surfaceAlt,
          borderRadius: BorderRadius.circular(context.shape.radius.clamp(0, 8)),
          border: mine ? Border.all(color: p.accent) : null,
        ),
        child: Text(text, style: style),
      ),
    );
  }
}

class _FontRow extends StatelessWidget {
  const _FontRow({
    required this.font,
    required this.label,
    required this.selected,
    required this.onTap,
    this.heading = false,
    this.weight,
  });

  final AppFont font;
  final bool heading;
  final double? weight;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Material(
      color: p.background,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label.toUpperCase(),
                      style: text.labelSmall?.copyWith(
                        color: selected ? p.accent : p.inkDim,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (heading)
                      Text(
                        'CONVERSATIONS',
                        style: text.titleLarge?.copyWith(
                          fontFamily: font.family,
                          fontVariations: font.variationsAt(weight),
                          fontSize: 20 * font.scale,
                        ),
                      )
                    else
                      Text(
                        'Meet at the old pier, 8:40. Bring the 0xC0FFEE key.',
                        style: text.bodyMedium?.copyWith(
                          fontFamily: font.family,
                          fontVariations: font.variationsAt(null),
                          fontSize: 15 * font.scale,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 10),
                PixelIcon('check', size: 16, color: p.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BackdropTile extends StatelessWidget {
  const _BackdropTile({
    required this.backdrop,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Backdrop backdrop;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = context.look;
    final p = look.palette;
    final text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: context.shape.corners,
                border: Border.all(
                  color: selected ? p.accent : p.border,
                  width: selected ? 2 : 1,
                ),
              ),
              child: BackdropPreview(
                backdrop: backdrop,
                palette: p,
                family: look.display.family,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: text.labelSmall?.copyWith(
              color: selected ? p.accent : p.inkDim,
            ),
          ),
        ],
      ),
    );
  }
}
