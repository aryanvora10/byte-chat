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

import '../../services/server/server_session.dart';
import '../../utils/theme.dart';
import '../../widgets/pixel/pixel_kit.dart';

/// Joined a server that asks its owner first.
class ServerPendingScreen extends StatelessWidget {
  const ServerPendingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final session = context.watch<ServerSession>();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PixelIcon('clock', size: 48, color: p.warn),
                const SizedBox(height: 24),
                Text('WAITING FOR APPROVAL', style: text.labelLarge),
                const SizedBox(height: 12),
                Text(
                  'You asked to join ${session.server?.name ?? 'the server'}. '
                  'Its owner approves members in ByteChat Server under '
                  'Members. This screen moves on by itself.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 28),
                PixelButton(
                  label: 'cancel',
                  kind: PixelButtonKind.ghost,
                  expand: false,
                  onPressed: () => session.leave(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
