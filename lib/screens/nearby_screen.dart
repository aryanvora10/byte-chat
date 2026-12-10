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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../services/local_db.dart';
import '../services/nearby_transport.dart';
import '../services/peer_session.dart';
import '../utils/settings.dart';
import '../utils/theme.dart';
import '../widgets/contact_avatar.dart';
import '../widgets/pixel/pixel_kit.dart';
import 'chat_screen.dart';

/// Who is in Bluetooth range, a search button, and the Bluetooth options.
class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key});

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen> {
  bool? _prefer;
  bool? _auto;
  Map<String, Contact> _contacts = {};
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    AppSettings.preferBluetooth().then((v) {
      if (mounted) setState(() => _prefer = v);
    });
    AppSettings.nearbyAutoLink().then((v) {
      if (mounted) setState(() => _auto = v);
    });
    final db = context.read<LocalDb>();
    _changes = db.changes.listen((_) => _loadContacts());
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    final all = await context.read<LocalDb>().contacts();
    if (mounted) setState(() => _contacts = {for (final c in all) c.uid: c});
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final session = context.watch<SessionController>();

    return Scaffold(
      appBar: pixelAppBar(context, title: 'bluetooth'),
      body: !session.isReady
          ? const Center(child: PixelStatusLine('opening transport'))
          : ValueListenableBuilder<NearbyState>(
              valueListenable: session.nearby.state,
              builder: (context, state, _) {
                final inRange = [
                  for (final uid in state.linked)
                    if (_contacts[uid] != null) _contacts[uid]!,
                ]..sort((a, b) => a.displayName.compareTo(b.displayName));
                return ListView(
                  padding: const EdgeInsets.only(bottom: 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                      child: PixelCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                PixelIcon(
                                  'bluetooth',
                                  size: 16,
                                  color: state.running ? p.ok : p.inkDim,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    state.status,
                                    style: text.titleMedium,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Your phone shows up as an anonymous device '
                              'with a name that changes. Only your contacts '
                              'can recognise it, and only by proving they '
                              'hold their key. Messages between you are '
                              'encrypted end to end and need no internet.',
                              style: text.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                      child: state.blocked
                          ? PixelButton(
                              label: 'allow nearby devices',
                              icon: 'warn',
                              onPressed: () async {
                                await openAppSettings();
                                await session.retryNearby();
                              },
                            )
                          : PixelButton(
                              label: state.searching
                                  ? 'searching…'
                                  : 'search now',
                              icon: 'search',
                              busy: state.searching,
                              onPressed: state.searching
                                  ? null
                                  : () => session.nearby.search(),
                            ),
                    ),
                    const PixelSectionLabel('contacts in range'),
                    if (inRange.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'None right now. A contact shows up here when '
                          'their phone is within Bluetooth range with '
                          'ByteChat open.',
                          style: text.bodyMedium?.copyWith(color: p.inkDim),
                        ),
                      )
                    else
                      for (final contact in inRange)
                        _InRangeRow(
                          contact: contact,
                          onTap: () => Navigator.of(context).push(
                            PixelPageRoute(
                              builder: (_) => ChatScreen(contact: contact),
                            ),
                          ),
                        ),
                    if (state.others > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: Text(
                          '${state.others} other ByteChat '
                          '${state.others == 1 ? 'phone' : 'phones'} in '
                          'range, not your contacts. Nothing about you was '
                          'shared with them.',
                          style: text.bodySmall,
                        ),
                      ),
                    const PixelSectionLabel('options'),
                    PixelSwitchRow(
                      label: 'prefer bluetooth',
                      value: _prefer,
                      description: (_prefer ?? false)
                          ? 'A contact in range is always reached over '
                                'Bluetooth, even with an internet link open. '
                                'Out of range, the usual order applies.'
                          : 'Off: an open internet link is used first, '
                                'Bluetooth when there is none.',
                      onTap: () async {
                        final next = !(_prefer ?? false);
                        setState(() => _prefer = next);
                        await AppSettings.setPreferBluetooth(next);
                      },
                    ),
                    PixelSwitchRow(
                      label: 'find contacts automatically',
                      value: _auto,
                      description: (_auto ?? true)
                          ? 'Phones in range are checked as they appear. '
                                'Uses a little more battery.'
                          : 'Only when you tap search. Contacts who search '
                                'can still find you.',
                      onTap: () async {
                        final next = !(_auto ?? true);
                        setState(() => _auto = next);
                        await AppSettings.setNearbyAutoLink(next);
                      },
                    ),
                    const PixelSectionLabel('hopping'),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        'Contacts who carry for you pick up sealed messages '
                        'over Bluetooth and hand them on when they meet the '
                        'person they are for — no internet anywhere on the '
                        'way. Carriers cannot read what they hold or tell '
                        'whom it is for. Set it up under Connectivity → '
                        'Carriers.',
                        style: text.bodySmall,
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _InRangeRow extends StatelessWidget {
  const _InRangeRow({required this.contact, required this.onTap});

  final Contact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            ContactAvatar(contact: contact, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(contact.displayName, style: text.titleMedium),
                  if (contact.username.isNotEmpty)
                    Text('@${contact.username}', style: text.bodySmall),
                ],
              ),
            ),
            PixelIcon('bluetooth', size: 12, color: p.ok),
            const SizedBox(width: 8),
            PixelIcon('chevron_right', size: 12, color: p.inkDim),
          ],
        ),
      ),
    );
  }
}
