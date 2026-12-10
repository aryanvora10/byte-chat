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

import 'theme.dart';
import 'pixel_kit.dart';

/// Where the fonts and backgrounds come from, and under what terms.
class CreditsScreen extends StatelessWidget {
  const CreditsScreen({super.key});

  static const _backgrounds = [
    (
      name: 'circuit board, topography',
      who: 'Hero Patterns by Steve Schoger',
      terms: 'CC BY 4.0',
      source: 'heropatterns.com',
    ),
    (
      name:
          'scanlines, rain, starfield, horizon grid, gradient drift, grain, '
          'graph paper',
      who: 'drawn in code for ByteChat',
      terms: 'GPL-3.0, with the app',
      source: 'lib/widgets/backdrop.dart',
    ),
    (
      name: 'stickers and icons',
      who: 'drawn for ByteChat',
      terms: 'GPL-3.0, with the app',
      source: 'tool/gen_stickers.py, tool/gen_icons.py',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: pixelAppBar(context, title: 'about & credits'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Text(
              'Everything below ships inside the app. Nothing is fetched '
              'when it runs — a font or wallpaper download is a request to '
              'someone else\'s server every time the app opens.',
              style: text.bodySmall,
            ),
          ),
          const PixelSectionLabel('fonts · sil open font license 1.1'),
          for (final font in AppFont.values)
            _Credit(
              title: font.label,
              lines: [font.author, font.source],
              sample: font,
            ),
          const PixelSectionLabel('backgrounds and art'),
          for (final b in _backgrounds)
            _Credit(title: b.name, lines: [b.who, '${b.terms} · ${b.source}']),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PixelButton(
              label: 'every licence in full',
              kind: PixelButtonKind.ghost,
              onPressed: () => showLicensePage(
                context: context,
                applicationName: 'ByteChat',
                applicationVersion: '0.1.0',
                applicationLegalese:
                    'GPL-3.0 · Copyright (C) 2026 Saurabh Kumar Yadav',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(
              'ByteChat is free software under the GPL-3.0',
              style: text.labelSmall?.copyWith(color: p.inkDim),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class _Credit extends StatelessWidget {
  const _Credit({required this.title, required this.lines, this.sample});

  final String title;
  final List<String> lines;
  final AppFont? sample;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final font = sample;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      decoration: BoxDecoration(
        color: p.background,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: font == null
                ? text.bodyMedium
                : text.bodyLarge?.copyWith(
                    fontFamily: font.family,
                    fontVariations: font.variationsAt(null),
                    fontSize: 16 * font.scale,
                  ),
          ),
          for (final line in lines) Text(line, style: text.bodySmall),
        ],
      ),
    );
  }
}
