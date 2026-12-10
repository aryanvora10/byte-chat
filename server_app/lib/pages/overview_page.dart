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

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final server = controller.server;
    final members = server.members;
    final active = members.where((m) => m.active).length;
    final pending = members.length - active;

    return ServerPage(
      title: server.store.config.name,
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: PixelButton(
            label: controller.running ? 'stop' : 'start',
            icon: 'power',
            compact: true,
            expand: false,
            busy: controller.busy,
            kind: controller.running
                ? PixelButtonKind.danger
                : PixelButtonKind.primary,
            onPressed: controller.running ? controller.stop : controller.start,
          ),
        ),
      ],
      children: [
        if (controller.error != null) ...[
          PixelCard(
            borderColor: p.danger,
            child: Text(
              controller.error!,
              style: text.bodyMedium?.copyWith(color: p.danger),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Columns(
          minWidth: 160,
          children: [
            _Stat(
              label: 'status',
              value: controller.running ? 'running' : 'stopped',
              detail: controller.running
                  ? 'up ${ago(server.startedAt).replaceAll(' ago', '')}'
                  : 'phones cannot connect',
              color: controller.running ? p.ok : p.danger,
            ),
            _Stat(
              label: 'members',
              value: '$active',
              detail: pending > 0 ? '$pending waiting for you' : 'all approved',
              color: pending > 0 ? p.warn : null,
            ),
            _Stat(
              label: 'online now',
              value: '${server.onlineUids.length}',
              detail: '${server.connectionCount} connections',
            ),
            _Stat(
              label: 'mail held',
              value: '${server.queuedMail}',
              detail: '${bytes(server.queuedBytes)}, sealed',
            ),
          ],
        ),
        const SizedBox(height: 16),
        Columns(
          minWidth: 420,
          children: [const _PairCard(), const _AddressCard()],
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.detail,
    this.color,
  });

  final String label;
  final String value;
  final String detail;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return PixelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: text.labelSmall),
          const SizedBox(height: 8),
          // In the reading face: pixel heading faces blur small words
          // like these ("STOPPED" read as "STOFFED" in one of them).
          Text(
            value,
            style: text.bodyLarge?.copyWith(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: color ?? p.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(detail, style: text.bodySmall),
        ],
      ),
    );
  }
}

class _PairCard extends StatefulWidget {
  const _PairCard();

  @override
  State<_PairCard> createState() => _PairCardState();
}

class _PairCardState extends State<_PairCard> {
  Invite? _invite;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final server = controller.server;
    final needsInvite = server.store.config.policy == JoinPolicy.invite;
    final code = server.linkCode(invite: _invite?.code).encode();

    return PixelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('PAIR A PHONE', style: text.labelLarge),
          const SizedBox(height: 6),
          Text(
            'In ByteChat on the phone: Settings → Connectivity → Server, or '
            'the first screen of a new install. Scan this, or paste the code.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 16),
          Center(child: PixelQr(data: code, size: 240)),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'KEY ${server.fingerprint}',
              style: text.labelMedium,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          if (_invite != null)
            PixelTag('includes invite ${_invite!.code}', icon: 'user_plus')
          else if (needsInvite)
            Text(
              'This server is invite only: add an invite so this code lets '
              'someone in, or they can type one in on the phone.',
              style: text.bodySmall,
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PixelButton(
                label: 'copy code',
                icon: 'copy',
                compact: true,
                expand: false,
                kind: PixelButtonKind.ghost,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (context.mounted) {
                    pixelToast(context, 'Server code copied');
                  }
                },
              ),
              PixelButton(
                label: _invite == null ? 'add one-time invite' : 'new invite',
                icon: 'user_plus',
                compact: true,
                expand: false,
                kind: PixelButtonKind.ghost,
                onPressed: () => setState(
                  () => _invite = server.createInvite(
                    note: 'from the pairing card',
                    validFor: const Duration(days: 2),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddressCard extends StatelessWidget {
  const _AddressCard();

  static String _kind(String address, ServerController c) {
    if (c.store.config.hostnames.contains(address)) return 'name';
    final parsed = ServerAddress.parse(address);
    if (parsed == null) return '?';
    final ip = InternetAddressCheck.tryParse(parsed.host);
    if (ip == null) return 'name';
    if (ip == c.reachability.externalAddress?.address) return 'internet';
    if (parsed.host.contains(':')) return 'IPv6';
    return 'local';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final addresses = controller.server.addresses;
    final hasOutside =
        controller.store.config.hostnames.isNotEmpty ||
        controller.reachability.externalAddress != null;
    return PixelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('WHERE PHONES FIND IT', style: text.labelLarge),
          const SizedBox(height: 6),
          Text(
            'Phones know this server by its key, not its address, and try '
            'every address below at once. When an address changes, phones '
            'connected now are told, and phones on the same network find it '
            'by asking.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 14),
          if (addresses.isEmpty)
            Text('None yet.', style: text.bodyMedium)
          else
            for (final a in addresses)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(width: 72, child: PixelTag(_kind(a, controller))),
                    const SizedBox(width: 8),
                    Expanded(child: SelectableText(a, style: text.bodyMedium)),
                  ],
                ),
              ),
          const SizedBox(height: 14),
          Text('FROM OUTSIDE', style: text.labelSmall),
          const SizedBox(height: 4),
          Text(
            controller.reachability.status,
            style: text.bodySmall?.copyWith(color: hasOutside ? p.ok : p.warn),
          ),
          if (!hasOutside) ...[
            const SizedBox(height: 6),
            Text(
              'Away from home, phones need a way in: a hostname that always '
              'points here (dynamic DNS, Tailscale, a tunnel) — add it under '
              'Network — or a port forward on the router.',
              style: text.bodySmall,
            ),
          ],
          const SizedBox(height: 12),
          PixelButton(
            label: 'check again',
            icon: 'refresh',
            compact: true,
            expand: false,
            kind: PixelButtonKind.ghost,
            onPressed: controller.running
                ? controller.refreshReachability
                : null,
          ),
        ],
      ),
    );
  }
}

/// IP parsing without dart:io in the widget layer's signature.
class InternetAddressCheck {
  static String? tryParse(String host) {
    final v4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
    if (v4.hasMatch(host) || host.contains(':')) return host;
    return null;
  }
}
