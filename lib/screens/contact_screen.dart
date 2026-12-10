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
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/message.dart';
import '../services/crypto_service.dart';
import '../services/local_db.dart';
import '../services/peer_session.dart';
import '../utils/helpers.dart';
import '../utils/safety_number.dart';
import '../utils/theme.dart';
import '../widgets/delete_conversation.dart';
import '../widgets/pixel/pixel_art.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import 'media_screen.dart';
import '../widgets/contact_avatar.dart';

class ContactScreen extends StatefulWidget {
  const ContactScreen({super.key, required this.contact});

  final Contact contact;

  @override
  State<ContactScreen> createState() => _ContactScreenState();
}

class _ContactScreenState extends State<ContactScreen> {
  late Contact _contact = widget.contact;
  SafetyNumber? _number;
  bool _loading = true;
  List<LocalMessage> _pictures = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = context.read<LocalDb>();
    final crypto = context.read<CryptoService>();
    final fresh = await db.contact(widget.contact.uid) ?? widget.contact;
    final mine = await crypto.publicKey();
    final pictures = await db.picturesWith(widget.contact.uid);
    final number = await SafetyNumber.between(
      myPublicKey: mine,
      theirPublicKey: fresh.publicKey,
    );
    if (!mounted) return;
    setState(() {
      _contact = fresh;
      _number = number;
      _pictures = pictures;
      _loading = false;
    });
  }

  Future<void> _toggleVerified() async {
    final next = !_contact.keyVerified;
    await context.read<LocalDb>().setKeyVerified(_contact.uid, next);
    if (!mounted) return;
    pixelToast(context, next ? 'marked as verified' : 'verification removed');
    await _load();
  }

  Future<void> _acceptNewKey() async {
    final confirmed = await pixelConfirm(
      context,
      title: 'accept new key',
      message:
          'Only do this if you know why their key changed — a reinstall or a '
          'new phone. If they did not change device, someone may be trying '
          'to read this conversation.',
      confirmLabel: 'accept',
      danger: true,
    );
    if (!confirmed || !mounted) return;

    await context.read<LocalDb>().acceptKeyChange(_contact.uid);
    if (!mounted) return;

    final session = context.read<SessionController>();
    if (session.isReady) {
      await session.messages.flushOutbox(peerUid: _contact.uid);
    }
    if (!mounted) return;
    pixelToast(context, 'new key pinned — verify it again');
    await _load();
  }

  Future<void> _delete() async {
    final outcome = await confirmDeleteConversation(context, _contact);
    if (outcome == DeleteOutcome.none || !mounted) return;

    if (outcome == DeleteOutcome.contactRemoved) {
      // The conversation behind this screen no longer exists, so unwind past
      // it rather than dropping the user back into an empty chat.
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    pixelToast(context, 'messages cleared from this device');
    await _load();
  }

  Future<void> _copy() async {
    final number = _number;
    if (number == null) return;
    await Clipboard.setData(ClipboardData(text: number.digits.join(' ')));
    if (!mounted) return;
    pixelToast(context, 'safety number copied');
  }

  /// Opens the full grid. A picture chosen there to see in the chat closes
  /// this screen too, carrying its id back to the chat.
  Future<void> _openMedia() async {
    final id = await Navigator.of(context).push<String>(
      PixelPageRoute(builder: (_) => MediaScreen(contact: _contact)),
    );
    if (id != null && mounted) {
      Navigator.of(context).pop(id);
    } else if (mounted) {
      await _load();
    }
  }

  /// The latest few pictures, and the way into all of them.
  Widget _media(TextTheme text, PixelPalette p) {
    final latest = _pictures.reversed.take(4).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _openMedia,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Text('MEDIA', style: text.titleSmall),
                  const Spacer(),
                  Text(
                    _pictures.isEmpty ? 'none yet' : '${_pictures.length}',
                    style: text.labelSmall,
                  ),
                  const SizedBox(width: 6),
                  PixelIcon('chevron_right', size: 12, color: p.inkDim),
                ],
              ),
            ),
          ),
          if (latest.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < 4; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: i < latest.length
                          ? MediaTile(message: latest[i], onTap: _openMedia)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final number = _number;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'contact'),
      body: _loading
          ? const Center(child: PixelStatusLine('deriving safety number'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              children: [
                Center(child: ContactAvatar(contact: _contact, size: 80)),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    _contact.displayName.isNotEmpty
                        ? _contact.displayName
                        : 'unknown',
                    style: text.displaySmall,
                    textAlign: TextAlign.center,
                  ),
                ),
                if (_contact.username.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Center(
                    child: Text(
                      '@${_contact.username}',
                      style: text.bodySmall?.copyWith(color: p.accent),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                if (_contact.about.isNotEmpty) ...[
                  PixelCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ABOUT', style: text.titleSmall),
                        const SizedBox(height: 6),
                        Text(_contact.about, style: text.bodyMedium),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                PixelCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('PROFILE LAST SEEN', style: text.titleSmall),
                      const SizedBox(height: 6),
                      Text(
                        _contact.profileUpdatedAt == null
                            ? 'never — they have not connected since you added '
                                  'them, so this is whatever their profile said '
                                  'at the time'
                            : 'updated ${TimeFmt.lastSeen(_contact.profileUpdatedAt)} '
                                  'over a direct link',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 26),
                _media(text, p),
                Text('VERIFICATION', style: text.titleSmall),
                const SizedBox(height: 12),
                if (_contact.hasKeyConflict) ...[
                  PixelCard(
                    borderColor: p.danger,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            PixelIcon('warn', size: 16, color: p.danger),
                            const SizedBox(width: 8),
                            Text(
                              'KEY CHANGED',
                              style: text.titleSmall?.copyWith(color: p.danger),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'This contact is now advertising a different key to '
                          'the one pinned on this device. Nothing is being '
                          'sent to them until you decide — queued messages '
                          'stay here.',
                          style: text.bodySmall,
                        ),
                        const SizedBox(height: 14),
                        PixelButton(
                          label: 'accept new key',
                          kind: PixelButtonKind.danger,
                          compact: true,
                          onPressed: _acceptNewKey,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                if (number == null)
                  PixelCard(
                    child: Text(
                      'No key pinned for this contact yet. Once they come '
                      'online and a first message is exchanged, their key is '
                      'recorded here and can be compared.',
                      style: text.bodySmall,
                    ),
                  )
                else ...[
                  Center(child: PixelIdenticon(seed: number.seed, size: 96)),
                  const SizedBox(height: 22),
                  Center(
                    child: Text(
                      _contact.keyVerified ? 'VERIFIED' : 'NOT VERIFIED',
                      style: text.labelLarge?.copyWith(
                        color: _contact.keyVerified ? p.ok : p.inkDim,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 20),
                  PixelCard(
                    child: Column(
                      children: [
                        for (var row = 0; row < 2; row++) ...[
                          if (row > 0) const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              for (final group
                                  in number.digits.skip(row * 4).take(4))
                                Text(
                                  group,
                                  style: text.bodyLarge?.copyWith(
                                    letterSpacing: 1.5,
                                    color: p.ink,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Compare this block and these numbers with '
                    '@${_contact.username} in person or over a call — not '
                    'through this app. If they match, nobody is sitting in '
                    'the middle. If they do not, stop talking here.',
                    style: text.bodySmall,
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: PixelButton(
                          label: 'copy',
                          icon: 'copy',
                          kind: PixelButtonKind.ghost,
                          compact: true,
                          onPressed: _copy,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PixelButton(
                          label: _contact.keyVerified
                              ? 'unverify'
                              : 'mark verified',
                          icon: _contact.keyVerified ? 'close' : 'check',
                          compact: true,
                          onPressed: _toggleVerified,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 28),
                Text('DELETE', style: text.titleSmall),
                const SizedBox(height: 12),
                PixelButton(
                  label: 'delete conversation',
                  icon: 'warn',
                  kind: PixelButtonKind.danger,
                  onPressed: _delete,
                ),
                const SizedBox(height: 28),
                Text('WHAT THIS COVERS', style: text.titleSmall),
                const SizedBox(height: 8),
                Text(
                  'Message bodies are sealed to the pinned key on every '
                  'transport — direct, nearby and relay. Verifying confirms '
                  'the key belongs to the person you think it does. It does '
                  'not hide that the two of you are talking: the server still '
                  'sees who is waiting on whom, and when.',
                  style: text.bodySmall,
                ),
              ],
            ),
    );
  }
}
