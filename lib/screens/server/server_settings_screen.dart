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

import 'package:bytechat_server/client.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../../services/server/server_session.dart';
import '../../services/spaces/spaces.dart';
import '../../utils/theme.dart';
import '../../widgets/pixel/pixel_dialogs.dart';
import '../../widgets/pixel/pixel_kit.dart';
import '../settings/settings_parts.dart';

/// Settings → Connectivity → this space: its name, its server, and leaving
/// or removing it. Other spaces are added from the switcher at the top of
/// the chat list.
class ServerSettingsScreen extends StatelessWidget {
  const ServerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final space = context.watch<Spaces>().active;
    if (space == null) return const SizedBox.shrink();
    return Scaffold(
      appBar: pixelAppBar(context, title: 'this space'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SettingsRow(
            label: 'name',
            value: space.title,
            onTap: () async {
              final name = await pixelPrompt(
                context,
                title: 'name this space',
                label: 'name',
                initial: space.label,
                hint: space.isCloud ? 'ByteChat cloud' : 'home, work…',
              );
              if (name != null && context.mounted) {
                await context.read<Spaces>().rename(space.id, name);
              }
            },
          ),
          if (space.isCloud) const _Cloud() else const _SelfHosted(),
          const PixelSectionLabel('remove'),
          SettingsRow(
            label: 'remove this space',
            value: 'deletes its chats and pictures from this phone',
            action: 'remove',
            onTap: () async {
              final sure = await pixelConfirm(
                context,
                title: 'remove ${space.title}?',
                message: space.isCloud
                    ? 'Its chats and pictures are deleted from this phone. '
                          'Your cloud account itself is kept.'
                    : 'You leave the server — your account there is deleted — '
                          'and this space\'s chats and pictures are deleted '
                          'from this phone.',
                confirmLabel: 'remove',
                danger: true,
              );
              if (!sure || !context.mounted) return;
              final spaces = context.read<Spaces>();
              if (space.isCloud) {
                final auth = context.read<AuthService>();
                if (auth is FirebaseAuthService) await auth.goingAway();
              } else {
                await context.read<ServerSession>().leave();
              }
              if (!context.mounted) return;
              Navigator.of(context).popUntil((r) => r.isFirst);
              await spaces.remove(space.id);
            },
          ),
        ],
      ),
    );
  }
}

class _Cloud extends StatelessWidget {
  const _Cloud();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Text(
        'ByteChat cloud: accounts, presence and push notifications run on '
        'ByteChat\'s Firebase project. Messages never pass through it. '
        'Firebase is started only while this space is open.',
        style: text.bodySmall,
      ),
    );
  }
}

class _SelfHosted extends StatelessWidget {
  const _SelfHosted();

  Future<void> _addAddress(BuildContext context, ServerSession session) async {
    final value = await pixelPrompt(
      context,
      title: 'add an address',
      label: 'address',
      hint: 'home.example.org:47800',
      helper:
          'Where the server can be reached: an IP, a hostname or a wss:// '
          'tunnel URL. It is checked against the server\'s key.',
      validator: (v) =>
          ServerAddress.parse(v ?? '') == null ? 'Not an address' : null,
    );
    if (value == null) return;
    session.addAddresses([value.trim()], front: true);
    session.nudge();
  }

  Future<void> _lookHere(BuildContext context, ServerSession session) async {
    final key = session.server?.serverKey;
    if (key == null) return;
    final found = await ServerClient.discoverOnNetwork(serverKey: key);
    if (!context.mounted) return;
    if (found.isEmpty) {
      pixelToast(context, 'not on this network');
      return;
    }
    session.addAddresses([for (final f in found) f.address], front: true);
    session.nudge();
    pixelToast(context, 'found it at ${found.first.address}');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final session = context.watch<ServerSession>();
    final server = session.server;
    final (status, color) = switch (session.state) {
      LinkState.online => ('connected via ${session.via}', p.ok),
      LinkState.connecting => ('connecting…', p.warn),
      LinkState.waiting => ('unreachable — retrying every address', p.warn),
      LinkState.stopped => ('not connected', p.inkDim),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: PixelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (server?.name ?? 'no server').toUpperCase(),
                  style: text.labelLarge,
                ),
                const SizedBox(height: 6),
                if (server != null)
                  Text('KEY ${server.fingerprint}', style: text.labelMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    PixelIcon('dot', size: 12, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status,
                        style: text.bodySmall?.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Nothing in this space goes to Firebase or anyone else. '
                  'Messages are sealed to the person they are for; the '
                  'server only holds them until they are collected.',
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const PixelSectionLabel('where it is'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'The server is known by its key, so its address can change: '
            'every address below is tried at once, the server sends new ones '
            'when it moves, and contacts on the same server pass them on.',
            style: text.bodySmall,
          ),
        ),
        const SizedBox(height: 8),
        for (final a in session.addresses)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                PixelIcon(
                  a == session.via ? 'check' : 'dot',
                  size: 12,
                  color: a == session.via ? p.ok : p.inkDim,
                ),
                const SizedBox(width: 10),
                Expanded(child: SelectableText(a, style: text.bodyMedium)),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PixelButton(
                label: 'reconnect now',
                icon: 'refresh',
                compact: true,
                expand: false,
                kind: PixelButtonKind.ghost,
                onPressed: session.nudge,
              ),
              PixelButton(
                label: 'look on this network',
                icon: 'search',
                compact: true,
                expand: false,
                kind: PixelButtonKind.ghost,
                onPressed: () => _lookHere(context, session),
              ),
              PixelButton(
                label: 'add address',
                icon: 'plus',
                compact: true,
                expand: false,
                kind: PixelButtonKind.ghost,
                onPressed: () => _addAddress(context, session),
              ),
            ],
          ),
        ),
        const PixelSectionLabel('notifications'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(
            'Your server is your notification server. With the setting '
            'below the phone stays connected to every server you have '
            'joined — this one and any others — and messages arrive with '
            'the app closed.',
            style: text.bodySmall,
          ),
        ),
        const BackgroundDeliveryToggle(),
        const PixelSectionLabel('membership'),
        SettingsRow(
          label: 'leave this server',
          value: 'deletes your account on it; chats stay on this phone',
          action: 'leave',
          onTap: () async {
            final sure = await pixelConfirm(
              context,
              title: 'leave ${server?.name ?? 'the server'}?',
              message:
                  'Your account there is deleted, along with any mail it is '
                  'holding for you. This space stays, so you can join again '
                  'or join another server in it.',
              confirmLabel: 'leave',
              danger: true,
            );
            if (!sure || !context.mounted) return;
            Navigator.of(context).popUntil((r) => r.isFirst);
            await session.leave();
          },
        ),
      ],
    );
  }
}
