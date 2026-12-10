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
import '../widgets/pixel/pixel_kit.dart';
import '../widgets/transcript_row.dart';
import 'chat_screen.dart';
import '../widgets/contact_avatar.dart';

/// Finds a conversation, or a message inside one.
///
/// Searches the local database only, which is the only place a transcript
/// exists: there is no server index to ask, by design.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.only});

  /// Restricts the search to one conversation.
  final Contact? only;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;

  List<Contact> _contacts = const [];
  Map<String, Contact> _byUid = const {};
  List<Contact> _matchedContacts = const [];
  List<LocalMessage> _matchedMessages = const [];
  String _query = '';
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    final contacts = await context.read<LocalDb>().contacts();
    if (!mounted) return;
    setState(() {
      _contacts = contacts;
      _byUid = {for (final contact in contacts) contact.uid: contact};
    });
  }

  void _onChanged(String value) {
    // Debounced: every keystroke otherwise runs a LIKE over every message,
    // and the results flicker through half-typed words on the way.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () => _run(value));
    setState(() => _searching = value.trim().isNotEmpty);
  }

  Future<void> _run(String raw) async {
    final query = raw.trim();
    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _query = '';
        _searching = false;
        _matchedContacts = const [];
        _matchedMessages = const [];
      });
      return;
    }

    final db = context.read<LocalDb>();
    final messages = await db.searchMessages(query, peerUid: widget.only?.uid);
    if (!mounted) return;

    final lowered = query.toLowerCase();
    setState(() {
      _query = query;
      _searching = false;
      _matchedContacts = widget.only != null
          ? const []
          : _contacts
                .where(
                  (c) =>
                      c.displayName.toLowerCase().contains(lowered) ||
                      c.username.toLowerCase().contains(lowered),
                )
                .toList();
      _matchedMessages = messages;
    });
  }

  void _openChat(String peerUid, {String? highlight}) {
    // Searching inside one chat hands the message back instead of opening a
    // second copy of the conversation on top of the first.
    if (widget.only != null) {
      Navigator.of(context).pop(highlight);
      return;
    }
    final contact = _byUid[peerUid];
    if (contact == null) return;
    Navigator.of(context).push(
      PixelPageRoute(
        builder: (_) => ChatScreen(contact: contact, highlightId: highlight),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final scope = widget.only;

    return Scaffold(
      appBar: pixelAppBar(
        context,
        titleWidget: PixelField(
          controller: _controller,
          label: '',
          hint: scope == null
              ? 'search chats and messages'
              : 'search this chat',
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
        ),
      ),
      body: _body(context, p, text),
    );
  }

  Widget _body(BuildContext context, PixelPalette p, TextTheme text) {
    if (_searching) {
      return const Center(child: PixelStatusLine('searching'));
    }
    if (_query.isEmpty) {
      return _Hint(
        icon: 'search',
        title: 'SEARCH',
        body: widget.only == null
            ? 'Looks through the conversations held on this phone. Nothing '
                  'leaves the device to do it.'
            : 'Looks through this conversation as it is stored here.',
      );
    }
    if (_matchedContacts.isEmpty && _matchedMessages.isEmpty) {
      return _Hint(
        icon: 'mask',
        title: 'NOTHING FOUND',
        body: 'No chat or message here matches “$_query”.',
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (_matchedContacts.isNotEmpty) ...[
          const PixelSectionLabel('chats'),
          for (final contact in _matchedContacts)
            _ContactResult(
              contact: contact,
              onTap: () => _openChat(contact.uid),
            ),
        ],
        if (_matchedMessages.isNotEmpty) ...[
          PixelSectionLabel(
            _matchedMessages.length == 1
                ? '1 message'
                : '${_matchedMessages.length} messages',
          ),
          for (final message in _matchedMessages)
            TranscriptRow(
              message: message,
              contact: _byUid[message.peerUid],
              highlight: _query,
              onTap: () => _openChat(message.peerUid, highlight: message.id),
            ),
        ],
      ],
    );
  }
}

class _ContactResult extends StatelessWidget {
  const _ContactResult({required this.contact, required this.onTap});

  final Contact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final name = contact.displayName.isNotEmpty
        ? contact.displayName
        : '@${contact.username}';

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: InkWell(
        onTap: onTap,
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              ContactAvatar(contact: contact, size: 36),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: p.ink),
                    ),
                    if (contact.username.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text('@${contact.username}', style: text.bodySmall),
                    ],
                  ],
                ),
              ),
              PixelIcon('chevron_right', size: 12, color: p.inkDim),
            ],
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.title, required this.body});

  final String icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PixelIcon(icon, size: 48, color: p.border),
            const SizedBox(height: 20),
            Text(title, style: text.titleMedium),
            const SizedBox(height: 10),
            Text(body, textAlign: TextAlign.center, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
