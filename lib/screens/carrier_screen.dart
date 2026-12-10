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

import '../services/peer_session.dart';
import '../utils/settings.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_kit.dart';

/// Store-and-forward through contacts' phones. See docs/carriers.md.
class CarrierScreen extends StatefulWidget {
  const CarrierScreen({super.key});

  @override
  State<CarrierScreen> createState() => _CarrierScreenState();
}

class _CarrierScreenState extends State<CarrierScreen> {
  static const _budgets = [5, 20, 50];

  bool? _send;
  bool? _notify;
  bool? _carry;
  int _budget = 20;
  int? _used;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final send = await AppSettings.sendViaCarriers();
    final notify = await AppSettings.carrierReadNotify();
    final carry = await AppSettings.carryForOthers();
    final budget = await AppSettings.carryBudgetMb();
    int? used;
    if (!mounted) return;
    final session = context.read<SessionController>();
    if (session.isReady) used = await session.messages.carriedBytes();
    if (!mounted) return;
    setState(() {
      _send = send;
      _notify = notify;
      _carry = carry;
      _budget = budget;
      _used = used;
    });
  }

  Future<void> _setCarry(bool value) async {
    setState(() => _carry = value);
    await AppSettings.setCarryForOthers(value);
    if (!mounted) return;
    final session = context.read<SessionController>();
    if (session.isReady) await session.messages.carryingChanged();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final used = _used;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'carriers'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
            child: Text(
              'When someone is offline and nothing can reach them, a few of '
              'your contacts can carry a sealed copy and hand it over the '
              'next time they meet them. They cannot read it, or tell who it '
              'is for.',
              style: text.bodySmall,
            ),
          ),
          const PixelSectionLabel('sending'),
          PixelSwitchRow(
            label: 'hand to carriers',
            value: _send,
            onTap: () async {
              final next = !(_send ?? false);
              setState(() => _send = next);
              await AppSettings.setSendViaCarriers(next);
            },
            description: (_send ?? false)
                ? 'messages to someone unreachable go to up to six carriers'
                : 'messages wait on this phone until they can go directly',
          ),
          if (_send ?? false)
            PixelSwitchRow(
              label: 'tell me when read',
              value: _notify,
              onTap: () async {
                final next = !(_notify ?? true);
                setState(() => _notify = next);
                await AppSettings.setCarrierReadNotify(next);
              },
              description: (_notify ?? true)
                  ? 'if their read receipts are on, word comes back the same '
                        'way — later, and through a different carrier'
                  : 'carried messages show as delivered, never as read',
            ),
          const PixelSectionLabel('carrying'),
          PixelSwitchRow(
            label: 'carry for my contacts',
            value: _carry,
            onTap: () => _setCarry(!(_carry ?? false)),
            description: (_carry ?? false)
                ? 'only on links that are already open, after your own '
                      'messages — never waking your phone'
                : 'off — and switching it off deletes anything held',
          ),
          if (_carry ?? false) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text('ROOM FOR OTHERS', style: text.titleSmall),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: PixelSegment(
                options: [for (final mb in _budgets) '$mb mb'],
                index: _budgets.indexOf(_budget).clamp(0, _budgets.length - 1),
                onChanged: (i) async {
                  setState(() => _budget = _budgets[i]);
                  await AppSettings.setCarryBudgetMb(_budgets[i]);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                used == null
                    ? ''
                    : 'holding ${(used / 1024).ceil()} KB now · text only for '
                          'now, pictures next',
                style: text.bodySmall,
              ),
            ),
          ],
          const PixelSectionLabel('what carriers can and cannot see'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: PixelCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Point(
                    'cannot',
                    'what a message says, who it is for, or who wrote it — '
                        'every carried copy is the same few sizes and names '
                        'no one',
                    p.ok,
                  ),
                  _Point(
                    'cannot',
                    'make anyone delete a copy: only the sender and the '
                        'recipient can produce the token that does',
                    p.ok,
                  ),
                  _Point(
                    'can',
                    'see which contact handed them a copy, and when — not '
                        'whether that contact wrote it',
                    p.warn,
                  ),
                  _Point(
                    'can',
                    'see that a phone collected copies, but not which were '
                        'real: it always takes a couple it cannot open',
                    p.warn,
                  ),
                  _Point(
                    'note',
                    'connecting over the internet is arranged through the '
                        'server, which sees who connected to whom. Nearby '
                        'avoids that. Copies expire after 72 hours.',
                    p.inkDim,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.label, this.body, this.colour);

  final String label;
  final String body;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label.toUpperCase(),
              style: text.labelSmall?.copyWith(color: colour),
            ),
          ),
          Expanded(child: Text(body, style: text.bodySmall)),
        ],
      ),
    );
  }
}
