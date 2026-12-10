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

import '../../models/contact.dart';
import '../../services/local_db.dart';
import '../../utils/theme.dart';
import '../../widgets/contact_avatar.dart';
import '../../widgets/pixel/pixel_kit.dart';
import '../../services/spaces/spaces.dart';
import '../carrier_screen.dart';
import '../server/server_settings_screen.dart';
import '../starred_screen.dart';
import 'settings_parts.dart';

class PrivacySettingsScreen extends StatelessWidget {
  const PrivacySettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: pixelAppBar(context, title: 'privacy & security'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const PixelSectionLabel('receipts'),
          const ReadReceiptToggle(),
          const PixelSectionLabel('verifying contacts'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: PixelCard(
              child: Text(
                'Every contact has a safety number — open their info from a '
                'chat to compare it. Quicker in person: scan their QR code, '
                'which checks their key and marks them verified in one go.',
                style: text.bodySmall,
              ),
            ),
          ),
          const PixelSectionLabel('on this phone'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Messages, contacts and pictures are kept in an encrypted '
              'database whose key lives in the phone\'s keystore. Nothing is '
              'stored on a server.',
              style: text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  List<Contact> _muted = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final contacts = await context.read<LocalDb>().contacts();
    if (!mounted) return;
    setState(() => _muted = contacts.where((c) => c.muted).toList());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: pixelAppBar(context, title: 'notifications'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const PixelSectionLabel('what a notification shows'),
          const SenderNameToggle(),
          PixelSectionLabel(
            _muted.isEmpty ? 'muted chats' : 'muted chats · ${_muted.length}',
          ),
          if (_muted.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'None. Hold a chat in the list, or use its menu, to mute it.',
                style: text.bodySmall,
              ),
            )
          else
            for (final contact in _muted)
              Material(
                color: p.background,
                child: InkWell(
                  onTap: () async {
                    await context.read<LocalDb>().setMuted(contact.uid, false);
                    await _load();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        ContactAvatar(contact: contact, size: 34),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            contact.displayName.isNotEmpty
                                ? contact.displayName
                                : '@${contact.username}',
                            style: text.bodyMedium,
                          ),
                        ),
                        Text(
                          'UNMUTE',
                          style: text.labelSmall?.copyWith(color: p.accent),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class ChatSettingsScreen extends StatelessWidget {
  const ChatSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: pixelAppBar(context, title: 'chats'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 8),
          SettingsRow(
            label: 'starred messages',
            value: 'kept for later, from every chat',
            onTap: () => Navigator.of(
              context,
            ).push(PixelPageRoute(builder: (_) => const StarredScreen())),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Text(
              'Search is on the chat list. A chat\'s pictures are in its '
              'menu, and on the contact\'s info.',
              style: text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class ConnectivityScreen extends StatelessWidget {
  const ConnectivityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pixelAppBar(context, title: 'connectivity'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const PixelSectionLabel('space'),
          const _ServerRow(),
          const PixelSectionLabel('when the app is closed'),
          const BackgroundDeliveryToggle(),
          const PixelSectionLabel('without the internet'),
          const NearbyStatusRow(),
          const RadioRow(),
          const PixelSectionLabel('through other people'),
          SettingsRow(
            label: 'carriers',
            value: 'store-and-forward through contacts · opt-in',
            onTap: () => Navigator.of(
              context,
            ).push(PixelPageRoute(builder: (_) => const CarrierScreen())),
          ),
        ],
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  const _ServerRow();

  @override
  Widget build(BuildContext context) {
    final space = context.watch<Spaces>().active;
    return SettingsRow(
      label: 'this space',
      value: space == null
          ? '—'
          : space.isCloud
          ? '${space.title} · Firebase'
          : '${space.title} · your own server, no Firebase',
      onTap: () => Navigator.of(
        context,
      ).push(PixelPageRoute(builder: (_) => const ServerSettingsScreen())),
    );
  }
}
