// Visual harness: renders the pixel kit in every style and writes PNGs under
// test/preview/goldens, so the UI can be reviewed without a device.
//
// The filename deliberately does not end in `_test.dart`, so `flutter test`
// skips it — these images are for looking at, not a regression suite to keep
// green.

import 'dart:io';

import 'package:bytechat/utils/theme.dart';
import 'package:bytechat/widgets/backdrop.dart';
import 'package:bytechat/widgets/pixel/pixel_art.dart';
import 'package:bytechat/widgets/pixel/pixel_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders every style to a picture, to judge readability by eye:
///
///   flutter test --update-goldens test/preview/style_preview.dart
///
/// writes test/preview/goldens/<style>.png. Backgrounds are frozen on one
/// frame so the pictures are stable.
Future<void> _loadFonts() async {
  // Every family the app declares, read from pubspec so this never drifts.
  const root = 'packages/bytechat_ui';
  final pubspec = File('$root/pubspec.yaml').readAsLinesSync();
  String? family;
  final files = <String, List<String>>{};
  for (final line in pubspec) {
    final f = RegExp(r'^\s+- family: (\S+)').firstMatch(line);
    if (f != null) family = 'packages/bytechat_ui/${f[1]}';
    final a = RegExp(r'^\s+- asset: (assets/fonts/\S+)').firstMatch(line);
    if (a != null && family != null) (files[family] ??= []).add(a[1]!);
  }
  for (final MapEntry(key: name, value: paths) in files.entries) {
    final loader = FontLoader(name);
    for (final path in paths) {
      final bytes = File('$root/$path').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);

  for (final style in UiStyles.all) {
    testWidgets('style ${style.label}', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(
            Look(style: style, motionLevel: MotionLevel.off),
          ),
          builder: (context, child) => BackdropLayer(child: child!),
          home: const _Gallery(),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/${style.id.name}.png'),
      );
    });
  }
}

class _Gallery extends StatelessWidget {
  const _Gallery();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final shape = context.shape;
    final text = Theme.of(context).textTheme;

    Widget bubble(String body, String time, {required bool mine}) {
      final r = Radius.circular(shape.radius);
      final tail = Radius.circular(shape.radius < 3 ? shape.radius : 3);
      return Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
            color: mine ? p.surface : p.surfaceAlt,
            borderRadius: BorderRadius.only(
              topLeft: r,
              topRight: r,
              bottomLeft: mine ? r : tail,
              bottomRight: mine ? tail : r,
            ),
            border: mine ? Border.all(color: p.accent) : null,
          ),
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(body, style: text.bodyLarge),
              const SizedBox(height: 4),
              Text(time, style: text.labelSmall),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: pixelAppBar(
        context,
        title: style(context).label,
        actions: [PixelIconButton(icon: 'user', onTap: () {})],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final row in const [
            ('a1b2c3', '@ghostwire', 'you awake? the relay is up', 3),
            ('99ff00', '@nullptr', 'held on device', 0),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  PixelIdenticon(seed: row.$1, size: 44),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(row.$2, style: text.titleMedium),
                            ),
                            Text('5:01 PM', style: text.labelSmall),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          row.$3,
                          style: text.bodyMedium?.copyWith(
                            color: row.$4 > 0 ? p.ink : p.inkDim,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const PixelSectionLabel('conversation'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Container(height: 1, color: p.border)),
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: shape.corners,
                        border: Border.all(color: p.border),
                      ),
                      child: Text(
                        'YESTERDAY',
                        style: text.labelSmall?.copyWith(color: p.ink),
                      ),
                    ),
                    Expanded(child: Container(height: 1, color: p.border)),
                  ],
                ),
                const SizedBox(height: 8),
                bubble(
                  'are we still on for tonight? bring the radio, the long '
                      'antenna works better from the roof',
                  '3:32 PM',
                  mine: false,
                ),
                bubble('yeah. same place, 9pm — 0O 1lI', '5:01 PM', mine: true),
              ],
            ),
          ),
          const PixelSectionLabel('controls'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PixelButton(label: 'open link', icon: 'send', onPressed: () {}),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: PixelButton(
                        label: 'copy',
                        kind: PixelButtonKind.ghost,
                        compact: true,
                        onPressed: () {},
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PixelButton(
                        label: 'terminate',
                        kind: PixelButtonKind.danger,
                        compact: true,
                        onPressed: () {},
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                PixelSegment(
                  options: const ['sign in', 'sign up'],
                  index: 0,
                  onChanged: (_) {},
                ),
                const SizedBox(height: 14),
                const PixelCard(
                  child: Text(
                    'Carriers hold sealed messages for your contacts. They '
                    'cannot read them or tell who they are for.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  UiStyle style(BuildContext context) => context.look.style;
}
