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
import 'package:provider/provider.dart';

import '../server_controller.dart';
import '../shell.dart';

class MembersPage extends StatelessWidget {
  const MembersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final server = controller.server;
    final pending = server.members.where((m) => !m.active).toList();
    final active = server.members.where((m) => m.active).toList();

    return ServerPage(
      title: 'members',
      children: [
        if (pending.isNotEmpty) ...[
          const PixelSectionLabel('asking to join'),
          for (final m in pending) _MemberRow(member: m, pending: true),
        ],
        PixelSectionLabel('members · ${active.length}'),
        if (active.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              'No one yet. Pair a phone from the Overview.',
              style: text.bodyMedium,
            ),
          ),
        for (final m in active) _MemberRow(member: m),
        const SizedBox(height: 16),
        Text(
          'The server knows who is a member and when they were last online. '
          'It cannot read anyone\'s messages, and it does not know who talks '
          'to whom beyond the sealed mail it holds for people who are away.',
          style: text.bodySmall,
        ),
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.member, this.pending = false});

  final Member member;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final controller = context.read<ServerController>();
    final server = controller.server;
    final online = server.onlineUids.contains(member.uid);
    final queued = server.queuedFor(member.uid);
    final wide = MediaQuery.sizeOf(context).width >= 700;

    final details = [
      online ? 'online' : 'seen ${ago(member.lastSeen)}',
      if (queued > 0) '$queued waiting',
      'joined ${ago(member.joinedAt)}',
    ].join(' · ');

    final actions = pending
        ? [
            PixelButton(
              label: 'approve',
              icon: 'check',
              compact: true,
              expand: false,
              onPressed: () => server.approve(member.uid),
            ),
            PixelButton(
              label: 'decline',
              compact: true,
              expand: false,
              kind: PixelButtonKind.ghost,
              onPressed: () => server.remove(member.uid),
            ),
          ]
        : [
            PixelIconButton(
              icon: 'trash',
              tooltip: 'Remove @${member.username}',
              color: p.danger,
              onTap: () async {
                final sure = await pixelConfirm(
                  context,
                  title: 'remove @${member.username}?',
                  message:
                      'They are disconnected, their account is deleted and '
                      'any mail held for them is dropped. They can join '
                      'again only with a new invite.',
                  confirmLabel: 'remove',
                  danger: true,
                );
                if (sure) await server.remove(member.uid);
              },
            ),
          ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          PixelIdenticon(
            seed: member.uid,
            size: 40,
            online: online,
            mascot: member.mascot,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        member.displayName,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('@${member.username}', style: text.bodySmall),
                  ],
                ),
                const SizedBox(height: 2),
                Text(details, style: text.bodySmall),
                if (!wide && actions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, children: actions),
                ],
              ],
            ),
          ),
          if (wide) ...[
            const SizedBox(width: 12),
            Wrap(spacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}
