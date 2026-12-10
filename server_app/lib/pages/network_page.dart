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

class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key});

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  late final TextEditingController _port;

  static const _retention = [7, 30, 90];
  static const _quota = [10, 50, 200];

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(
      text: '${context.read<ServerController>().store.config.port}',
    );
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  Future<void> _addHostname(ServerController controller) async {
    final value = await pixelPrompt(
      context,
      title: 'add a hostname',
      label: 'address',
      hint: 'home.example.org:47800  or  wss://chat.example.org',
      helper:
          'A name that always leads here: dynamic DNS, a Tailscale name, '
          'or a tunnel URL.',
      validator: (v) =>
          ServerAddress.parse(v ?? '') == null ? 'Not an address' : null,
    );
    if (value == null) return;
    controller.server.updateConfig((c) {
      if (!c.hostnames.contains(value.trim())) {
        c.hostnames = [...c.hostnames, value.trim()];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final server = controller.server;
    final config = server.store.config;

    return ServerPage(
      title: 'network',
      children: [
        const PixelSectionLabel('who may join'),
        PixelSegment(
          options: const ['invite only', 'ask to join', 'open'],
          index: config.policy.index,
          onChanged: (i) =>
              server.updateConfig((c) => c.policy = JoinPolicy.values[i]),
        ),
        const PixelSectionLabel('port'),
        Row(
          children: [
            Expanded(
              child: PixelField(
                controller: _port,
                label: 'port',
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                helper: 'Changing it restarts the server.',
              ),
            ),
            const SizedBox(width: 12),
            PixelButton(
              label: 'apply',
              compact: true,
              expand: false,
              onPressed: () {
                final port = int.tryParse(_port.text);
                if (port == null || port < 1024 || port > 65535) {
                  pixelToast(context, 'Choose 1024–65535', danger: true);
                  return;
                }
                controller.changePort(port);
              },
            ),
          ],
        ),
        const PixelSectionLabel('reaching it'),
        PixelSwitchRow(
          label: 'ask the router to forward the port',
          value: config.upnp,
          description: controller.reachability.status,
          onTap: () {
            server.updateConfig((c) => c.upnp = !c.upnp);
            controller.refreshReachability();
          },
        ),
        PixelSwitchRow(
          label: 'answer phones on this network',
          value: config.discovery,
          description:
              'Phones on the same Wi-Fi find the server by asking, '
              'whatever its address is. Takes effect on restart.',
          onTap: () => server.updateConfig((c) => c.discovery = !c.discovery),
        ),
        const PixelSectionLabel('hostnames'),
        Text(
          'The surest way to stay reachable while addresses change. Phones '
          'try these first.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final h in config.hostnames)
          Row(
            children: [
              Expanded(child: SelectableText(h, style: text.bodyMedium)),
              PixelIconButton(
                icon: 'trash',
                tooltip: 'Remove',
                onTap: () => server.updateConfig(
                  (c) => c.hostnames = [
                    for (final x in c.hostnames)
                      if (x != h) x,
                  ],
                ),
              ),
            ],
          ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: PixelButton(
            label: 'add hostname',
            icon: 'plus',
            compact: true,
            expand: false,
            kind: PixelButtonKind.ghost,
            onPressed: () => _addHostname(controller),
          ),
        ),
        const PixelSectionLabel('mail for people who are away'),
        Text('KEEP UNCOLLECTED MAIL FOR', style: text.labelSmall),
        const SizedBox(height: 6),
        PixelSegment(
          options: [for (final d in _retention) '$d days'],
          index: _retention.indexOf(config.retentionDays).clamp(0, 2),
          onChanged: (i) =>
              server.updateConfig((c) => c.retentionDays = _retention[i]),
        ),
        const SizedBox(height: 14),
        Text('MOST HELD FOR ONE PERSON', style: text.labelSmall),
        const SizedBox(height: 6),
        PixelSegment(
          options: [for (final m in _quota) '$m MB'],
          index: _quota.indexOf(config.quotaMb).clamp(0, 2),
          onChanged: (i) => server.updateConfig((c) => c.quotaMb = _quota[i]),
        ),
        const PixelSectionLabel('this server'),
        SelectableText('Key ${server.fingerprint}', style: text.bodyMedium),
        const SizedBox(height: 4),
        Text(
          'Phones check this key on every connection. Keep the server\'s '
          'data folder safe: a new key means a new server, and every phone '
          'would have to pair again.',
          style: text.bodySmall,
        ),
      ],
    );
  }
}
