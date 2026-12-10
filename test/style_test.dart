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

import 'package:bytechat/services/theme_controller.dart';
import 'package:bytechat/utils/theme.dart';
import 'package:bytechat_ui/appearance_screen.dart';
import 'package:bytechat_ui/backdrop.dart';
import 'package:bytechat_ui/credits_screen.dart';
import 'package:provider/provider.dart';
import 'package:bytechat/widgets/pixel/pixel_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every style held to the readability bar the redesign was built on.
void main() {
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  for (final style in UiStyles.all) {
    group(style.label, () {
      final p = style.palette;

      test('message text is easy to read, on the page and on cards', () {
        // 7:1 is WCAG's enhanced level; terminal styles should clear it.
        expect(contrast(p.ink, p.background), greaterThanOrEqualTo(7));
        expect(contrast(p.ink, p.surface), greaterThanOrEqualTo(7));
        expect(contrast(p.ink, p.surfaceAlt), greaterThanOrEqualTo(7));
      });

      test('secondary text still clears the minimum', () {
        expect(contrast(p.inkDim, p.background), greaterThanOrEqualTo(4.5));
        expect(contrast(p.inkDim, p.surface), greaterThanOrEqualTo(4.5));
      });

      test('a button label reads on the fill it actually sits on', () {
        // Primary buttons are filled with accentFill, not the raw accent.
        expect(contrast(p.onAccent, p.accentFill), greaterThanOrEqualTo(4.5));
        expect(contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5));
      });

      test('focus and accents stand out from what they sit on', () {
        // WCAG 1.4.11: interface parts need 3:1.
        expect(contrast(p.accent, p.surface), greaterThanOrEqualTo(3));
        expect(contrast(p.danger, p.surface), greaterThanOrEqualTo(3));
      });

      test('a message flashed after a jump stays readable', () {
        for (final base in [p.surface, p.surfaceAlt]) {
          final flash = Color.alphaBlend(
            p.accent.withValues(alpha: 0.16),
            base,
          );
          expect(contrast(p.ink, flash), greaterThanOrEqualTo(4.5));
        }
      });

      test('messages are set in a face made for reading', () {
        expect(style.body.body, isTrue);
      });

      testWidgets('a screen in this style lays out on a narrow phone', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Look(style: style)),
            home: Builder(
              builder: (context) => Scaffold(
                appBar: pixelAppBar(context, title: 'a long screen title'),
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: const [
                    PixelSectionLabel('section'),
                    PixelCard(child: Text('a card with some text in it')),
                    SizedBox(height: 12),
                    PixelButton(label: 'primary action'),
                    SizedBox(height: 12),
                    PixelButton(label: 'ghost', kind: PixelButtonKind.ghost),
                    SizedBox(height: 12),
                    PixelSegment(
                      options: ['one', 'two', 'three'],
                      index: 1,
                      onChanged: _ignore,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
      });
    });
  }

  group('ThemeController', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    Future<ThemeController> restored() async {
      final c = ThemeController();
      // _restore runs from the constructor; let it finish.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    test('fonts, backdrop and motion survive a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final first = await restored();
      await first.selectStyle(StyleId.amber);
      await first.selectBody(AppFont.atkinsonMono);
      await first.selectDisplay(AppFont.pixelify);
      await first.selectBackdrop(Backdrop.stars);
      await first.selectMotion(MotionLevel.reduced);

      final again = await restored();
      expect(again.look.style.id, StyleId.amber);
      expect(again.look.body, AppFont.atkinsonMono);
      expect(again.look.display, AppFont.pixelify);
      expect(again.look.backdrop, Backdrop.stars);
      expect(again.look.motionLevel, MotionLevel.reduced);
    });

    test('a picked heading face drops the style\'s tuned weight', () {
      const look = Look(style: UiStyles.synthwave);
      expect(look.displayWeight, UiStyles.synthwave.displayWeight);
      expect(
        look.copyWith(displayOverride: AppFont.vt323).displayWeight,
        isNull,
      );
    });

    test('a new style starts clean, keeping only the motion choice', () async {
      SharedPreferences.setMockInitialValues({});
      final c = await restored();
      await c.selectDisplay(AppFont.silkscreen);
      await c.selectBody(AppFont.martianMono);
      await c.selectMotion(MotionLevel.off);
      await c.selectStyle(StyleId.paper);
      expect(c.look.displayOverride, isNull);
      expect(c.look.bodyOverride, isNull);
      expect(c.look.motionLevel, MotionLevel.off);
    });

    test('stored values that are not allowed are ignored', () async {
      SharedPreferences.setMockInitialValues({
        'ui_style': 'no-such-style',
        // A reading face is not offered as a heading, nor the reverse.
        'ui_display_font': AppFont.jetbrainsMono.name,
        'ui_body_font': AppFont.vt323.name,
        'ui_backdrop': 'lava',
      });
      final c = await restored();
      expect(c.look.style.id, StyleId.phosphor);
      expect(c.look.displayOverride, isNull);
      expect(c.look.bodyOverride, isNull);
      expect(c.look.backdropOverride, isNull);
    });

    test('a skin chosen in an earlier version carries over', () async {
      SharedPreferences.setMockInitialValues({'skin_id': 'paper'});
      final c = await restored();
      expect(c.look.style.id, UiStyles.fromLegacySkin('paper'));
      final prefs = await SharedPreferences.getInstance();
      await c.selectMotion(MotionLevel.full);
      expect(prefs.getString('skin_id'), isNull);
    });
  });

  testWidgets('a screen that calms the background opens and closes cleanly', (
    tester,
  ) async {
    // Chats call BackdropCalm.enter() in initState and leave() in dispose;
    // the background used to rebuild right then, mid-build and mid-teardown.
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: AppTheme.build(
          const Look(style: UiStyles.matrix, motionLevel: MotionLevel.off),
        ),
        builder: (context, child) => BackdropLayer(child: child!),
        home: const SizedBox(),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const _Calm()),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(BackdropCalm.listenable.value, 1);
    navigator.currentState!.pop();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(BackdropCalm.listenable.value, 0);
  });

  group('shared screens fit a narrow phone', () {
    for (final style in UiStyles.all) {
      for (final scale in [1.0, 1.3]) {
        for (final (name, screen) in [
          ('appearance', const AppearanceScreen()),
          ('credits', const CreditsScreen()),
        ]) {
          testWidgets('$name in ${style.label} at text ×$scale', (
            tester,
          ) async {
            SharedPreferences.setMockInitialValues({});
            tester.view.physicalSize = const Size(320, 640);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              ChangeNotifierProvider(
                create: (_) => ThemeController(),
                child: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(320, 640),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: MaterialApp(
                    theme: AppTheme.build(
                      Look(style: style, motionLevel: MotionLevel.off),
                    ),
                    home: screen,
                  ),
                ),
              ),
            );
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
            // Scroll through all of it, so every card is laid out.
            for (var i = 0; i < 12; i++) {
              await tester.drag(
                find.byType(Scrollable).first,
                const Offset(0, -400),
              );
              await tester.pump(const Duration(milliseconds: 50));
              expect(tester.takeException(), isNull);
            }
          });
        }
      }
    }
  });

  test('every skin someone could have picked before maps to a style', () {
    for (final legacy in [
      'phosphor',
      'ashes',
      'void_',
      'rust',
      'matrix',
      'terminal',
      'orchid',
      'paper',
      'garbage',
    ]) {
      expect(StyleId.values, contains(UiStyles.fromLegacySkin(legacy)));
    }
  });
}

void _ignore(int _) {}

class _Calm extends StatefulWidget {
  const _Calm();

  @override
  State<_Calm> createState() => _CalmState();
}

class _CalmState extends State<_Calm> {
  @override
  void initState() {
    super.initState();
    BackdropCalm.enter();
  }

  @override
  void dispose() {
    BackdropCalm.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}
