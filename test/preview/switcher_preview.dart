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

import 'dart:io';

import 'package:bytechat/services/backend/backend.dart';
import 'package:bytechat/services/spaces/spaces.dart';
import 'package:bytechat/utils/theme.dart';
import 'package:bytechat/widgets/pixel/pixel_kit.dart';
import 'package:bytechat/widgets/space_switcher.dart';
import 'package:bytechat/screens/settings/settings_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The space switcher and top bar, to judge by eye:
///   flutter test --update-goldens test/preview/switcher_preview.dart
Future<void> _fonts() async {
  const root = 'packages/bytechat_ui';
  String? family;
  final files = <String, List<String>>{};
  for (final line in File('$root/pubspec.yaml').readAsLinesSync()) {
    final f = RegExp(r'^\s+- family: (\S+)').firstMatch(line);
    if (f != null) family = 'packages/bytechat_ui/${f[1]}';
    final a = RegExp(r'^\s+- asset: (assets/fonts/\S+)').firstMatch(line);
    if (a != null && family != null) (files[family] ??= []).add(a[1]!);
  }
  for (final e in files.entries) {
    final loader = FontLoader(e.key);
    for (final path in e.value) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(File('$root/$path').readAsBytesSync()),
        ),
      );
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_fonts);
  testWidgets('switcher', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final spaces = (await tester.runAsync(Spaces.load))!;
    await tester.runAsync(() async {
      await spaces.add(BackendMode.cloud);
      final home = await spaces.add(BackendMode.selfHosted, label: 'home');
      await spaces.add(BackendMode.selfHosted, label: 'work');
      await spaces.activate(home.id);
      final work = spaces.all.last;
      spaces.markUnseen(work.id);
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: spaces,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(const Look(style: UiStyles.aqua)),
          home: Builder(
            builder: (context) => Scaffold(
              appBar: pixelAppBar(
                context,
                showBack: false,
                titleWidget: Text(
                  'BYTECHAT',
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                actions: [
                  PixelIconButton(icon: 'search', onTap: () {}),
                  PixelIconButton(icon: 'gear', onTap: () {}),
                  PixelIconButton(icon: 'menu', onTap: () {}),
                ],
              ),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SpaceSwitcher(),
                  const PixelSectionLabel('connectivity'),
                  SettingsRow(
                    label: 'this space',
                    value: 'home · your own server',
                    onTap: () {},
                  ),
                  PixelSwitchRow(
                    label: 'prefer bluetooth',
                    description:
                        'A contact in range is reached over Bluetooth.',
                    value: true,
                    onTap: () {},
                  ),
                  SettingsRow(
                    label: 'carriers',
                    value: 'store-and-forward · opt-in',
                    onTap: () {},
                  ),
                  const SizedBox(height: 40),
                  Center(child: PixelIcon('mask', size: 64)),
                  const SizedBox(height: 16),
                  Builder(
                    builder: (context) {
                      final text = Theme.of(context).textTheme;
                      return Column(
                        children: [
                          Text('NO LINKS YET', style: text.labelLarge),
                          const SizedBox(height: 8),
                          Text(
                            'Trade connect codes with someone to open the first one.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium,
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: PixelButton(
                      label: 'add a peer',
                      icon: 'user_plus',
                      onPressed: () {},
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      'BYTECHAT V0.1.0',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      'history and contacts live on this device only',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      for (final e in tester.allElements.toList()) {
        if (e.widget is Image) {
          await precacheImage((e.widget as Image).image, e);
        }
      }
    });
    await tester.pump();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/switcher.png'),
    );
  });
}
