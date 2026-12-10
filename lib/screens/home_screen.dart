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
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/message.dart';
import '../services/local_db.dart';
import '../services/nearby_transport.dart';
import '../services/peer_session.dart';
import '../utils/helpers.dart';
import '../utils/theme.dart';
import '../widgets/delete_conversation.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import 'chat_screen.dart';
import 'connect_screen.dart';
import 'nearby_screen.dart';
import '../widgets/space_switcher.dart';
import 'settings/settings_screen.dart';
import 'search_screen.dart';
import 'starred_screen.dart';
import '../widgets/contact_avatar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<({Contact contact, LocalMessage? last, int unread})> _rows = const [];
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
    final contacts = await db.contacts();
    final rows = <({Contact contact, LocalMessage? last, int unread})>[];
    for (final contact in contacts) {
      rows.add((
        contact: contact,
        last: await db.lastMessageWith(contact.uid),
        unread: await db.unreadCountWith(contact.uid),
      ));
    }
    rows.sort(
      (a, b) => ConversationOrder.compare(
        a.contact,
        a.last?.orderedAt ?? a.contact.addedAt,
        b.contact,
        b.last?.orderedAt ?? b.contact.addedAt,
      ),
    );
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _loaded = true;
    });
  }

  void _openChat(Contact contact) {
    Navigator.of(
      context,
    ).push(PixelPageRoute(builder: (_) => ChatScreen(contact: contact)));
  }

  Future<void> _deleteConversation(Contact contact) async {
    final outcome = await confirmDeleteConversation(context, contact);
    if (outcome == DeleteOutcome.none || !mounted) return;
    pixelToast(
      context,
      outcome == DeleteOutcome.contactRemoved
          ? 'contact removed from this device'
          : 'messages cleared from this device',
    );
  }

  /// The long-press menu on a conversation.
  ///
  /// Long press used to delete the conversation outright, with only a
  /// confirmation between a mis-grab and losing a transcript that exists
  /// nowhere else. These are the actions that belong on that gesture, with
  /// deleting as one of them rather than all of it.
  Future<void> _conversationMenu(
    ({Contact contact, LocalMessage? last, int unread}) row,
  ) async {
    final contact = row.contact;
    final db = context.read<LocalDb>();
    final name = contact.displayName.isNotEmpty
        ? contact.displayName
        : '@${contact.username}';
    final hasIncoming = row.last != null;

    final choice = await pixelMenu<String>(
      context,
      title: name,
      items: [
        PixelMenuItem(
          value: 'pin',
          label: contact.isPinned ? 'unpin' : 'pin to top',
          icon: 'pin',
        ),
        PixelMenuItem(
          value: 'mute',
          label: contact.muted ? 'unmute' : 'mute',
          icon: contact.muted ? 'bell' : 'bell_off',
          detail: contact.muted
              ? 'notify me about these again'
              : 'messages still arrive, quietly',
        ),
        if (hasIncoming)
          PixelMenuItem(
            value: 'unread',
            label: row.unread > 0 ? 'mark as read' : 'mark as unread',
            icon: row.unread > 0 ? 'check' : 'dot',
          ),
        PixelMenuItem(
          value: 'delete',
          label: 'delete',
          icon: 'trash',
          danger: true,
        ),
      ],
    );
    if (choice == null || !mounted) return;

    switch (choice) {
      case 'pin':
        await db.setPinned(contact.uid, !contact.isPinned);
      case 'mute':
        await db.setMuted(contact.uid, !contact.muted);
        if (mounted) {
          pixelToast(
            context,
            contact.muted ? 'notifications on' : 'notifications silenced',
          );
        }
      case 'unread':
        if (row.unread > 0) {
          // Through the session where there is one, so the peer gets the
          // read receipt they would have got from opening the chat.
          final session = context.read<SessionController>();
          if (session.isReady) {
            await session.messages.markRead(contact.uid);
          } else {
            await db.markConversationRead(contact.uid);
          }
        } else if (!await db.markConversationUnread(contact.uid) && mounted) {
          pixelToast(context, 'nothing from them to mark');
        }
      case 'delete':
        await _deleteConversation(contact);
    }
  }

  void _openSearch() {
    Navigator.of(
      context,
    ).push(PixelPageRoute(builder: (_) => const SearchScreen()));
  }

  Future<void> _overflow() async {
    final choice = await pixelMenu<String>(
      context,
      items: const [
        PixelMenuItem(
          value: 'starred',
          label: 'starred messages',
          icon: 'star',
        ),
        PixelMenuItem(
          value: 'bluetooth',
          label: 'bluetooth · who is nearby',
          icon: 'bluetooth',
        ),
      ],
    );
    if (choice == null || !mounted) return;
    Navigator.of(context).push(
      PixelPageRoute(
        builder: (_) => switch (choice) {
          'starred' => const StarredScreen(),
          _ => const NearbyScreen(),
        },
      ),
    );
  }

  void _addPeer() {
    Navigator.of(
      context,
    ).push(PixelPageRoute(builder: (_) => const ConnectScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: pixelAppBar(
        context,
        showBack: false,
        titleWidget: Text('BYTECHAT', style: text.displaySmall),
        actions: [
          if (_rows.isNotEmpty)
            PixelIconButton(
              icon: 'search',
              tooltip: 'Search',
              onTap: _openSearch,
            ),
          PixelIconButton(
            icon: 'gear',
            tooltip: 'Settings',
            onTap: () => Navigator.of(
              context,
            ).push(PixelPageRoute(builder: (_) => const SettingsScreen())),
          ),
          PixelIconButton(icon: 'menu', tooltip: 'Menu', onTap: _overflow),
        ],
      ),
      body: Column(
        children: [
          const SpaceSwitcher(),
          Expanded(child: _list()),
        ],
      ),
      floatingActionButton: _rows.isEmpty
          ? null
          : _PixelFab(onTap: _addPeer, color: p.accentFill),
    );
  }

  Widget _list() {
    return !_loaded
        ? const Center(child: PixelStatusLine('reading local vault'))
        : _rows.isEmpty
        ? _EmptyState(onAdd: _addPeer)
        : _InRange(
            builder: (inRange) => ListView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 96),
              itemCount: _rows.length,
              itemBuilder: (context, index) {
                final row = _rows[index];
                return _ContactRow(
                  contact: row.contact,
                  last: row.last,
                  unread: row.unread,
                  inRange: inRange.contains(row.contact.uid),
                  onTap: () => _openChat(row.contact),
                  onLongPress: () => _conversationMenu(row),
                );
              },
            ),
          );
  }
}

/// Rebuilds with the contacts currently in Bluetooth range.
class _InRange extends StatelessWidget {
  const _InRange({required this.builder});

  final Widget Function(Set<String> inRange) builder;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();
    if (!session.isReady) return builder(const {});
    return ValueListenableBuilder<NearbyState>(
      valueListenable: session.nearby.state,
      builder: (context, state, _) => builder(state.linked),
    );
  }
}

class _PixelFab extends StatelessWidget {
  const _PixelFab({required this.onTap, required this.color});

  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 4),
            child: Container(width: 56, height: 56, color: p.border),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4, bottom: 4),
            child: Container(
              width: 56,
              height: 56,
              color: color,
              child: Center(
                child: PixelIcon('plus', size: 16, color: p.onAccent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    required this.contact,
    required this.last,
    required this.unread,
    required this.onTap,
    required this.onLongPress,
    this.inRange = false,
  });

  final Contact contact;

  /// In Bluetooth range right now.
  final bool inRange;
  final LocalMessage? last;
  final int unread;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final message = last;
    final name = contact.displayName.isNotEmpty
        ? contact.displayName
        : (contact.username.isEmpty ? 'unknown' : '@${contact.username}');

    String? marker;
    Color markerColor = p.inkDim;
    if (message != null && message.outgoing) {
      if (message.isPending) {
        marker = 'clock';
        markerColor = p.warn;
      } else if (message.status == MessageStatus.failed) {
        marker = 'warn';
        markerColor = p.danger;
      }
    }

    return InkWell(
      onTap: onTap,
      onLongPress: () {
        HapticFeedback.selectionClick();
        onLongPress();
      },
      highlightColor: p.surfaceAlt,
      splashColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            ContactAvatar(contact: contact, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium?.copyWith(
                            color: unread > 0 ? p.accent : p.ink,
                          ),
                        ),
                      ),
                      if (message != null) ...[
                        const SizedBox(width: 10),
                        Text(
                          TimeFmt.chatTime(message.orderedAt).toUpperCase(),
                          style: text.labelSmall,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (marker != null) ...[
                        PixelIcon(marker, size: 12, color: markerColor),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          message == null
                              ? 'no messages yet'
                              : (message.deleted
                                    ? (message.outgoing
                                          ? 'you deleted a message'
                                          : 'a message was deleted')
                                    : message.body),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: unread > 0 ? p.ink : p.inkDim,
                          ),
                        ),
                      ),
                      if (inRange) ...[
                        const SizedBox(width: 8),
                        Semantics(
                          label: 'in Bluetooth range',
                          child: PixelIcon('bluetooth', size: 12, color: p.ok),
                        ),
                      ],
                      if (contact.muted) ...[
                        const SizedBox(width: 8),
                        PixelIcon('bell_off', size: 12, color: p.inkDim),
                      ],
                      if (contact.isPinned) ...[
                        const SizedBox(width: 8),
                        PixelIcon('pin', size: 12, color: p.inkDim),
                      ],
                      if (unread > 0) ...[
                        const SizedBox(width: 10),
                        _UnreadBadge(count: unread),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final badge = Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      color: p.accent,
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: text.labelSmall?.copyWith(color: p.onAccent),
      ),
    );

    if (prefersNoMotion(context)) return badge;
    return TweenAnimationBuilder<double>(
      key: ValueKey(count),
      tween: Tween(begin: 0.7, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Transform.scale(scale: t, child: child),
      child: badge,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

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
            PixelIcon('mask', size: 64, color: p.border),
            const SizedBox(height: 24),
            Text('NO LINKS YET', style: text.labelLarge),
            const SizedBox(height: 10),
            Text(
              'Trade connect codes with someone to open the first one.',
              textAlign: TextAlign.center,
              style: text.bodySmall,
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: 220,
              child: PixelButton(
                label: 'add a peer',
                icon: 'user_plus',
                onPressed: onAdd,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
