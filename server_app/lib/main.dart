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

import 'package:bytechat_server/bytechat_server.dart';
import 'package:bytechat_ui/bytechat_ui.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'server_controller.dart';
import 'shell.dart';
import 'pages/setup_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FontLicenses.register();
  ServerController.configureKeepAwake();
  final support = await getApplicationSupportDirectory();
  final store = await ServerStore.open('${support.path}/server');
  final controller = ServerController(store);
  runApp(ServerApp(controller: controller));
  await controller.load();
}

class ServerApp extends StatelessWidget {
  const ServerApp({super.key, required this.controller});

  final ServerController controller;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeController()),
        ChangeNotifierProvider.value(value: controller),
      ],
      child: Consumer<ThemeController>(
        builder: (context, themes, _) {
          final theme = AppTheme.build(themes.look);
          currentStyleMotion = themes.look.style.motion;
          return MaterialApp(
            title: 'ByteChat Server',
            debugShowCheckedModeBanner: false,
            theme: theme,
            darkTheme: theme,
            themeMode: themes.look.palette.isLight
                ? ThemeMode.light
                : ThemeMode.dark,
            builder: (context, child) =>
                BackdropLayer(child: child ?? const SizedBox.shrink()),
            home: const _Gate(),
          );
        },
      ),
    );
  }
}

class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ServerController>();
    return controller.isSetUp ? const ServerShell() : const SetupPage();
  }
}
