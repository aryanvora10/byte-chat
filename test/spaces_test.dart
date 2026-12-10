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

import 'package:bytechat/main.dart';
import 'package:bytechat/services/backend/backend.dart';
import 'package:bytechat/services/crypto_service.dart';
import 'package:bytechat/services/local_db.dart';
import 'package:bytechat/services/media/media_store.dart';
import 'package:bytechat/services/peer_session.dart';
import 'package:bytechat/services/server/server_session.dart';
import 'package:bytechat/services/spaces/spaces.dart';
import 'package:bytechat/services/user_service.dart';
import 'package:bytechat/utils/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('spaces', () {
    test('an install from before spaces becomes the first space', () async {
      SharedPreferences.setMockInitialValues({'backend_mode': 'cloud'});
      final spaces = await Spaces.load();
      expect(spaces.all, hasLength(1));
      expect(spaces.active!.id, Space.firstId);
      expect(spaces.active!.isCloud, isTrue);
      // …and keeps the storage it always had.
      expect(spaces.active!.dbFile, LocalDb.defaultFileName);
      expect(spaces.active!.prefsScope, '');
    });

    test('every space has storage of its own', () async {
      final spaces = await Spaces.load();
      final a = await spaces.add(BackendMode.selfHosted, label: 'home');
      final b = await spaces.add(BackendMode.selfHosted, label: 'work');
      final c = await spaces.add(BackendMode.cloud);
      final all = [a, b, c];
      for (final names in [
        all.map((s) => s.dbFile),
        all.map((s) => s.mediaFolder),
        all.map((s) => s.prefsScope),
      ]) {
        expect(names.toSet(), hasLength(3));
      }
      // Server spaces after the first have identities of their own.
      expect(b.keyEntry, isNot(a.keyEntry));
      expect(b.keyEntry, isNot(CryptoService.defaultKeyEntry));
      expect(spaces.active!.id, c.id);
    });

    test(
      'a cloud space added after a server space keeps the account\'s key',
      () async {
        // The bug: the cloud space got a fresh key, so every cloud contact —
        // who had pinned the original — no longer recognised this phone, and
        // radio tags never matched.
        final spaces = await Spaces.load();
        await spaces.add(BackendMode.selfHosted, label: 'home');
        final cloud = await spaces.add(BackendMode.cloud);
        expect(cloud.isFirst, isFalse);
        expect(cloud.keyEntry, CryptoService.defaultKeyEntry);
      },
    );

    test('there is one cloud space at most', () async {
      final spaces = await Spaces.load();
      final cloud = await spaces.add(BackendMode.cloud);
      await spaces.add(BackendMode.selfHosted);
      final again = await spaces.add(BackendMode.cloud);
      expect(again.id, cloud.id);
      expect(spaces.all.where((s) => s.isCloud), hasLength(1));
      expect(spaces.active!.id, cloud.id);
    });

    test('the list and the space in use survive a restart', () async {
      final spaces = await Spaces.load();
      await spaces.add(BackendMode.selfHosted, label: 'home');
      final work = await spaces.add(BackendMode.selfHosted, label: 'work');
      await spaces.rename(work.id, 'office');
      final again = await Spaces.load();
      expect(again.all.map((s) => s.title), ['home', 'office']);
      expect(again.active!.id, work.id);
    });

    test('settings of one space do not leak into another', () async {
      final spaces = await Spaces.load();
      final home = await spaces.add(BackendMode.selfHosted);
      final work = await spaces.add(BackendMode.selfHosted);
      AppSettings.scope = home.prefsScope;
      await AppSettings.setCarryForOthers(true);
      AppSettings.scope = work.prefsScope;
      expect(await AppSettings.carryForOthers(), isFalse);
      AppSettings.scope = home.prefsScope;
      expect(await AppSettings.carryForOthers(), isTrue);
      AppSettings.scope = '';
    });

    test('removing a space forgets its settings, and only its', () async {
      final spaces = await Spaces.load();
      final home = await spaces.add(BackendMode.selfHosted);
      final work = await spaces.add(BackendMode.selfHosted);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('${work.prefsScope}self_hosted_server', '{}');
      await prefs.setString('${home.prefsScope}self_hosted_server', '{}');
      await spaces.remove(work.id);
      expect(prefs.getString('${work.prefsScope}self_hosted_server'), isNull);
      expect(prefs.getString('${home.prefsScope}self_hosted_server'), '{}');
      expect(spaces.all.map((s) => s.id), [home.id]);
    });

    test('a space with news gets a dot until it is opened', () async {
      final spaces = await Spaces.load();
      final home = await spaces.add(BackendMode.selfHosted);
      final work = await spaces.add(BackendMode.selfHosted);
      spaces.markUnseen(home.id);
      spaces.markUnseen(work.id); // in use: no dot
      expect(spaces.unseen(home.id), isTrue);
      expect(spaces.unseen(work.id), isFalse);
      await spaces.activate(home.id);
      expect(spaces.unseen(home.id), isFalse);
    });
  });

  group('the app', () {
    testWidgets('a screen pushed in a space reaches that space\'s services', (
      tester,
    ) async {
      final spaces = await tester.runAsync(Spaces.load);
      await tester.runAsync(() => spaces!.add(BackendMode.selfHosted));
      await tester.pumpWidget(ByteChatApp(spaces: spaces!));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // This is what a chat screen does; it used to throw
      // ProviderNotFoundException because the services sat inside the
      // first route instead of above the navigator.
      late final List<Object> found;
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (context) {
            found = [
              context.read<SessionController>(),
              context.read<UserService>(),
              context.read<LocalDb>(),
              context.read<ServerSession>(),
            ];
            return const SizedBox();
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(found, hasLength(4));
    });

    testWidgets('switching spaces swaps every service and storage', (
      tester,
    ) async {
      final spaces = await tester.runAsync(Spaces.load);
      final first = await tester.runAsync(
        () => spaces!.add(BackendMode.selfHosted),
      );
      await tester.pumpWidget(ByteChatApp(spaces: spaces!));
      await tester.pump(const Duration(milliseconds: 100));
      expect(MediaStore.folder, first!.mediaFolder);
      final firstNavigator = navigatorKey;
      final firstDb = Provider.of<LocalDb>(
        firstNavigator.currentContext!,
        listen: false,
      );

      final second = await tester.runAsync(
        () => spaces.add(BackendMode.selfHosted),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(MediaStore.folder, second!.mediaFolder);
      expect(AppSettings.scope, second.prefsScope);
      expect(navigatorKey, isNot(same(firstNavigator)));
      final secondDb = Provider.of<LocalDb>(
        navigatorKey.currentContext!,
        listen: false,
      );
      expect(secondDb, isNot(same(firstDb)));
      expect(secondDb.fileName, second.dbFile);
      expect(tester.takeException(), isNull);
      AppSettings.scope = '';
      MediaStore.folder = 'media';
    });
  });
}
