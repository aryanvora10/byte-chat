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

/// First run: name the server and decide who may join.
class SetupPage extends StatefulWidget {
  const SetupPage({super.key});

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  final _name = TextEditingController(text: 'home');
  final _port = TextEditingController(text: '${ServerAddress.defaultPort}');
  JoinPolicy _policy = JoinPolicy.invite;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    super.dispose();
  }

  static const _policies = [
    (JoinPolicy.invite, 'invite only', 'People need an invite code from you.'),
    (
      JoinPolicy.approval,
      'ask to join',
      'Anyone with the server code can ask; you approve each one.',
    ),
    (
      JoinPolicy.open,
      'open',
      'Anyone with the server code joins. Only for a server that only '
          'people you trust can reach.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final controller = context.watch<ServerController>();
    final policy = _policies.firstWhere((x) => x.$1 == _policy);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: PixelCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('HOST YOUR OWN SERVER', style: text.displaySmall),
                  const SizedBox(height: 12),
                  Text(
                    'This computer becomes the server your ByteChat phones '
                    'connect through — accounts, mail for people who are '
                    'offline, notifications. Messages stay encrypted end to '
                    'end: the server holds them without being able to read '
                    'them. Nothing goes through Firebase or anyone else.',
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  PixelField(controller: _name, label: 'server name'),
                  const SizedBox(height: 16),
                  PixelField(
                    controller: _port,
                    label: 'port',
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    helper:
                        'TCP for phones, UDP for direct-link help. '
                        '$_defaultHint',
                  ),
                  const SizedBox(height: 20),
                  const PixelSectionLabel('who may join'),
                  PixelSegment(
                    options: [for (final x in _policies) x.$2],
                    index: _policies.indexWhere((x) => x.$1 == _policy),
                    onChanged: (i) => setState(() => _policy = _policies[i].$1),
                  ),
                  const SizedBox(height: 8),
                  Text(policy.$3, style: text.bodySmall),
                  const SizedBox(height: 28),
                  PixelButton(
                    label: 'start server',
                    icon: 'power',
                    busy: controller.busy,
                    onPressed: () {
                      final port =
                          int.tryParse(_port.text) ?? ServerAddress.defaultPort;
                      controller.finishSetUp(
                        name: _name.text,
                        policy: _policy,
                        port: port.clamp(1024, 65535),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const String _defaultHint = 'The default suits most homes.';
}
