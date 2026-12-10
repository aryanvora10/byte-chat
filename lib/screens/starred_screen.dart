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
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/message.dart';
import '../services/local_db.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import '../widgets/transcript_row.dart';
import 'chat_screen.dart';

/// Messages kept for later, across every conversation.
class StarredScreen extends StatefulWidget {
  const StarredScreen({super.key});

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  List<LocalMessage> _messages = const [];
  Map<String, Contact> _byUid = const {};
  StreamSubscription<void>? _dbSub;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _dbSub = context.read<LocalDb>().changes.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    _dbSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final db = context.read<LocalDb>();
    final messages = await db.starredMessages();
    final contacts = await db.contacts();
    if (!mounted) return;
    setState(() {
      _messages = messages;
      _byUid = {for (final contact in contacts) contact.uid: contact};
      _loaded = true;
    });
  }

  void _open(LocalMessage message) {
    final contact = _byUid[message.peerUid];
    if (contact == null) {
      pixelToast(context, 'that conversation is no longer on this device');
      return;
    }
    Navigator.of(context).push(
      PixelPageRoute(
        builder: (_) => ChatScreen(contact: contact, highlightId: message.id),
      ),
    );
  }

  Future<void> _unstar(LocalMessage message) async {
    await context.read<LocalDb>().setStarred(message.id, false);
    if (mounted) pixelToast(context, 'unstarred');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'starred'),
      body: !_loaded
          ? const Center(child: PixelStatusLine('reading local vault'))
          : _messages.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PixelIcon('star', size: 48, color: p.border),
                    const SizedBox(height: 20),
                    Text('NOTHING STARRED', style: text.labelLarge),
                    const SizedBox(height: 10),
                    Text(
                      'Hold a message and star it to keep it here. Stars are '
                      'yours alone — the other end is never told.',
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 32),
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final message = _messages[index];
                return TranscriptRow(
                  message: message,
                  contact: _byUid[message.peerUid],
                  trailingIcon: 'star',
                  onTap: () => _open(message),
                  onLongPress: () => _unstar(message),
                );
              },
            ),
    );
  }
}
