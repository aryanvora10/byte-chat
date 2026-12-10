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

import 'package:bytechat/utils/theme.dart';
import 'package:bytechat/widgets/pixel/pixel_dialogs.dart';
import 'package:bytechat/widgets/pixel/pixel_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Layout checks for the pieces that have to survive a real screen.
///
/// An overflow is a red-and-yellow stripe on the phone and an exception in
/// the log, and neither `flutter analyze` nor a unit test sees it coming.
void main() {
  Widget host(Widget child, UiStyle skin) => MaterialApp(
    theme: AppTheme.build(Look(style: skin)),
    home: child,
  );

  group('the search bar fits the app bar', () {
    for (final skin in UiStyles.all) {
      testWidgets(skin.id.name, (tester) async {
        // A narrow phone, which is where a toolbar runs out of room first.
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          host(
            Builder(
              builder: (context) => Scaffold(
                appBar: pixelAppBar(
                  context,
                  titleWidget: PixelField(
                    controller: TextEditingController(),
                    label: '',
                    hint: 'search chats and messages',
                  ),
                  actions: const [
                    PixelIconButton(icon: 'search'),
                    PixelIconButton(icon: 'menu'),
                  ],
                ),
                body: const SizedBox.expand(),
              ),
            ),
            skin,
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('a menu with a long label and a detail line lays out', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => pixelMenu<String>(
                  context,
                  title: 'a display name long enough to need truncating',
                  items: const [
                    PixelMenuItem(
                      value: 'a',
                      label: 'mark as unread',
                      icon: 'dot',
                    ),
                    PixelMenuItem(
                      value: 'b',
                      label: 'delete for me',
                      icon: 'trash',
                      detail: 'stays on their phone',
                      danger: true,
                    ),
                  ],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        UiStyles.phosphor,
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('DELETE FOR ME'), findsOneWidget);

    // The sheet hands back the value of whichever row was tapped.
    await tester.tap(find.text('DELETE FOR ME'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
