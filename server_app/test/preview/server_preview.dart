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

import 'package:bytechat_server/bytechat_server.dart';
import 'package:bytechat_server_app/server_controller.dart';
import 'package:bytechat_server_app/shell.dart';
import 'package:bytechat_ui/bytechat_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Renders the server app to pictures, to judge the layout by eye:
///
///   flutter test --update-goldens test/preview/server_preview.dart
Future<void> _loadFonts() async {
  const root = '../packages/bytechat_ui';
  final lines = File('$root/pubspec.yaml').readAsLinesSync();
  String? family;
  final files = <String, List<String>>{};
  for (final line in lines) {
    final f = RegExp(r'^\s+- family: (\S+)').firstMatch(line);
    if (f != null) family = 'packages/bytechat_ui/${f[1]}';
    final a = RegExp(r'^\s+- asset: (assets/fonts/\S+)').firstMatch(line);
    if (a != null && family != null) (files[family] ??= []).add(a[1]!);
  }
  for (final MapEntry(key: name, value: paths) in files.entries) {
    final loader = FontLoader(name);
    for (final path in paths) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(File('$root/$path').readAsBytesSync()),
        ),
      );
    }
    await loader.load();
  }
}

Future<ServerController> _sample() async {
  final store = ServerStore.memory();
  await store.ensureLoaded();
  store.config
    ..name = 'home'
    ..discovery = false
    ..hostnames = ['home.example.org:47800'];
  final now = DateTime.now();
  var n = 0;
  for (final (u, name, status) in [
    ('ghostwire', 'Ghost Wire', MemberStatus.active),
    ('nullptr', 'Null Pointer', MemberStatus.active),
    ('static_', 'Static', MemberStatus.active),
    ('newkid', 'New Kid', MemberStatus.pending),
  ]) {
    final key = 'key$n';
    store.members['k${'$n'.padLeft(27, '0')}'] = Member(
      uid: 'k${'$n'.padLeft(27, '0')}',
      publicKey: key,
      username: u,
      displayName: name,
      pin: '123456',
      status: status,
      joinedAt: now.subtract(Duration(days: 3 + n)),
      lastSeen: now.subtract(Duration(minutes: 7 * (n + 1))),
    );
    n++;
  }
  final controller = ServerController(store);
  await controller.server.setAddresses([
    'home.example.org:47800',
    '192.168.1.24:47800',
    '[2001:db8::24]:47800',
  ]);
  controller.server.createInvite(note: 'for sam', maxUses: 1);
  return controller;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await _loadFonts();
  });

  for (final (name, size, ratio) in [
    ('desktop', const Size(1440, 900), 1.0),
    ('phone', const Size(1170, 2532), 3.0),
  ]) {
    for (final style in [UiStyles.phosphor, UiStyles.desktop95]) {
      testWidgets('server $name ${style.id.name}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = ratio;
        addTearDown(tester.view.reset);
        final controller = await _sample();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => ThemeController()),
              ChangeNotifierProvider.value(value: controller),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.build(
                Look(style: style, motionLevel: MotionLevel.off),
              ),
              builder: (context, child) => BackdropLayer(child: child!),
              home: const ServerShell(),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_${style.id.name}.png'),
        );
      });
    }
  }
}
