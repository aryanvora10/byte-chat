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

import 'package:bytechat/screens/connecting_screen.dart';
import 'package:bytechat/utils/settings.dart';
import 'package:bytechat/utils/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<List<({String username, String displayName})>> open(
    WidgetTester tester,
  ) async {
    final entered = <({String username, String displayName})>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(const Look(style: UiStyles.phosphor)),
        home: ConnectingScreen(uid: 'u1', onEnterOffline: entered.add),
      ),
    );
    return entered;
  }

  testWidgets('offers to go in offline once the server is slow', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.cacheIdentity(
      'u1',
      username: 'ghost',
      displayName: 'Ghost',
    );
    final entered = await open(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('ENTER OFFLINE'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ENTER OFFLINE'), findsOneWidget);

    await tester.tap(find.text('ENTER OFFLINE'));
    expect(entered.single.username, 'ghost');
    expect(entered.single.displayName, 'Ghost');
  });

  testWidgets('without a saved profile it explains instead of offering', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await open(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ENTER OFFLINE'), findsNothing);
    expect(find.textContaining('needs the internet once'), findsOneWidget);
  });

  test('a saved identity belongs to one account only', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.cacheIdentity('u1', username: 'a', displayName: 'A');
    expect(await AppSettings.cachedIdentity('u2'), isNull);
    expect((await AppSettings.cachedIdentity('u1'))?.username, 'a');
  });
}
