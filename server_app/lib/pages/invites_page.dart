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
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../server_controller.dart';
import '../shell.dart';

class InvitesPage extends StatefulWidget {
  const InvitesPage({super.key});

  @override
  State<InvitesPage> createState() => _InvitesPageState();
}

class _InvitesPageState extends State<InvitesPage> {
  final _note = TextEditingController();
  int _uses = 0;
  int _expiry = 1;

  static const _useOptions = [(1, 'one person'), (5, 'five'), (0, 'unlimited')];
  static const _expiryOptions = [
    (Duration(days: 1), '1 day'),
    (Duration(days: 7), '7 days'),
    (null, 'never'),
  ];

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _show(BuildContext context, Invite invite) {
    final server = context.read<ServerController>().server;
    final code = server.linkCode(invite: invite.code).encode();
    final text = Theme.of(context).textTheme;
    return pixelDialog<void>(
      context,
      title: 'invite ${invite.code}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PixelQr(data: code, size: 240),
          const SizedBox(height: 12),
          Text(
            'Scanning this joins the server in one step. Or give them the '
            'code ${invite.code} to type in.',
            style: text.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        PixelButton(
          label: 'copy server code',
          icon: 'copy',
          compact: true,
          kind: PixelButtonKind.ghost,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) pixelToast(context, 'Copied');
          },
        ),
        PixelButton(
          label: 'done',
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final server = controller.server;
    final now = DateTime.now();

    return ServerPage(
      title: 'invites',
      children: [
        Columns(
          minWidth: 420,
          children: [
            PixelCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('NEW INVITE', style: text.labelLarge),
                  const SizedBox(height: 14),
                  PixelField(
                    controller: _note,
                    label: 'note to yourself',
                    hint: 'who it is for',
                  ),
                  const SizedBox(height: 14),
                  Text('WORKS FOR', style: text.labelSmall),
                  const SizedBox(height: 6),
                  PixelSegment(
                    options: [for (final x in _useOptions) x.$2],
                    index: _uses,
                    onChanged: (i) => setState(() => _uses = i),
                  ),
                  const SizedBox(height: 14),
                  Text('EXPIRES AFTER', style: text.labelSmall),
                  const SizedBox(height: 6),
                  PixelSegment(
                    options: [for (final x in _expiryOptions) x.$2],
                    index: _expiry,
                    onChanged: (i) => setState(() => _expiry = i),
                  ),
                  const SizedBox(height: 18),
                  PixelButton(
                    label: 'create invite',
                    icon: 'user_plus',
                    onPressed: () {
                      final invite = server.createInvite(
                        note: _note.text.trim(),
                        maxUses: _useOptions[_uses].$1,
                        validFor: _expiryOptions[_expiry].$1,
                      );
                      _note.clear();
                      _show(context, invite);
                    },
                  ),
                ],
              ),
            ),
            PixelCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('HOW JOINING WORKS', style: text.labelLarge),
                  const SizedBox(height: 10),
                  Text(switch (server.store.config.policy) {
                    JoinPolicy.invite =>
                      'Invite only. Without a valid invite no one can '
                          'join, even with the server code.',
                    JoinPolicy.approval =>
                      'Ask to join. An invite lets someone straight in; '
                          'without one, they wait for you to approve them '
                          'under Members.',
                    JoinPolicy.open =>
                      'Open. Anyone with the server code joins. Invites '
                          'are only for your own records.',
                  }, style: text.bodyMedium),
                  const SizedBox(height: 10),
                  Text('Change this under Network.', style: text.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const PixelSectionLabel('invites'),
        if (server.invites.isEmpty) Text('None.', style: text.bodyMedium),
        for (final invite in server.invites)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        invite.code,
                        style: text.titleMedium?.copyWith(
                          color: invite.usableAt(now) ? p.ink : p.inkDim,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (invite.note.isNotEmpty) invite.note,
                          invite.maxUses == 0
                              ? 'used ${invite.uses} times'
                              : 'used ${invite.uses} of ${invite.maxUses}',
                          invite.expiresAt == null
                              ? 'no expiry'
                              : invite.expiresAt!.isBefore(now)
                              ? 'expired'
                              : 'expires in ${invite.expiresAt!.difference(now).inHours} h',
                        ].join(' · '),
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
                PixelIconButton(
                  icon: 'qr',
                  tooltip: 'Show',
                  onTap: () => _show(context, invite),
                ),
                const SizedBox(width: 4),
                PixelIconButton(
                  icon: 'trash',
                  tooltip: 'Revoke',
                  color: p.danger,
                  onTap: () => server.revokeInvite(invite.code),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
