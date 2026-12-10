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

import '../models/contact.dart';
import '../models/message.dart';
import '../utils/helpers.dart';
import '../utils/theme.dart';
import 'pixel/pixel_art.dart';
import 'pixel/pixel_kit.dart';
import 'contact_avatar.dart';

/// One message shown outside its conversation.
///
/// Search results and starred messages are the same shape — a message that
/// has been lifted out of its transcript and needs to say which conversation
/// it came from before it says anything else.
class TranscriptRow extends StatelessWidget {
  const TranscriptRow({
    super.key,
    required this.message,
    required this.contact,
    required this.onTap,
    this.onLongPress,
    this.highlight = '',
    this.trailingIcon,
  });

  final LocalMessage message;

  /// Null when the conversation has been deleted but the message has not.
  final Contact? contact;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Text to pick out of the body, for search results.
  final String highlight;
  final String? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final peer = contact;
    final name = peer == null
        ? 'unknown contact'
        : (peer.displayName.isNotEmpty
              ? peer.displayName
              : (peer.username.isEmpty ? 'unknown' : '@${peer.username}'));

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onLongPress!();
              },
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              peer == null
                  ? PixelIdenticon(seed: message.peerUid, size: 36)
                  : ContactAvatar(contact: peer, size: 36),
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
                            style: text.bodyMedium?.copyWith(color: p.ink),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          TimeFmt.chatTime(message.orderedAt).toUpperCase(),
                          style: text.labelSmall,
                        ),
                        if (trailingIcon != null) ...[
                          const SizedBox(width: 8),
                          PixelIcon(trailingIcon!, size: 12, color: p.accent),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    _Body(
                      message: message,
                      highlight: highlight,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.message,
    required this.highlight,
    required this.style,
  });

  final LocalMessage message;
  final String highlight;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final prefix = message.outgoing ? 'you: ' : '';
    final body = message.body;
    final needle = highlight.trim();

    if (needle.isEmpty) {
      return Text(
        '$prefix$body',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }

    // Windowed around the first hit. A match three hundred characters into a
    // long message is invisible if the snippet always starts at the top.
    final at = body.toLowerCase().indexOf(needle.toLowerCase());
    final shown = at > 24 ? '…${body.substring(at - 20)}' : body;

    final spans = <TextSpan>[];
    final haystack = shown.toLowerCase();
    final lowered = needle.toLowerCase();
    var cursor = 0;
    while (true) {
      final hit = haystack.indexOf(lowered, cursor);
      if (hit < 0) {
        spans.add(TextSpan(text: shown.substring(cursor)));
        break;
      }
      if (hit > cursor) {
        spans.add(TextSpan(text: shown.substring(cursor, hit)));
      }
      spans.add(
        TextSpan(
          text: shown.substring(hit, hit + needle.length),
          style: TextStyle(color: p.onAccent, backgroundColor: p.accent),
        ),
      );
      cursor = hit + needle.length;
    }

    return Text.rich(
      TextSpan(
        children: [
          if (prefix.isNotEmpty) TextSpan(text: prefix),
          ...spans,
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
