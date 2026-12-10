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

import '../models/contact.dart';
import '../models/message.dart';
import '../services/local_db.dart';
import '../services/peer_session.dart';
import '../utils/theme.dart';
import 'pixel/pixel_dialogs.dart';
import 'pixel/pixel_kit.dart';
import 'contact_avatar.dart';

/// Asks which contact to send something to. Null if dismissed.
Future<Contact?> pickContact(
  BuildContext context, {
  required String title,
  String? except,
}) async {
  final contacts = (await context.read<LocalDb>().contacts())
      .where((c) => c.uid != except)
      .toList();
  if (!context.mounted) return null;
  return showModalBottomSheet<Contact>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (context) => _ContactSheet(title: title, contacts: contacts),
  );
}

class _ContactSheet extends StatelessWidget {
  const _ContactSheet({required this.title, required this.contacts});

  final String title;
  final List<Contact> contacts;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: context.shape.corners,
          border: Border.all(color: p.accent, width: AppTheme.frame),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.border)),
              ),
              child: Text(
                title.toUpperCase(),
                style: text.titleSmall?.copyWith(color: p.accent),
              ),
            ),
            if (contacts.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text('no one else to send it to', style: text.bodySmall),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: contacts.length,
                  itemBuilder: (context, i) {
                    final c = contacts[i];
                    final name = c.displayName.isNotEmpty
                        ? c.displayName
                        : '@${c.username}';
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(c),
                      highlightColor: p.surfaceAlt,
                      splashColor: Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            ContactAvatar(contact: c, size: 34),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyMedium?.copyWith(color: p.ink),
                              ),
                            ),
                            PixelIcon('send', size: 12, color: p.inkDim),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks who to forward [message] to, sends it, and says how it went.
Future<void> forwardMessage(BuildContext context, LocalMessage message) async {
  final to = await pickContact(
    context,
    title: 'forward to',
    except: message.peerUid,
  );
  if (to == null || !context.mounted) return;
  final session = context.read<SessionController>();
  if (!session.isReady) {
    pixelToast(context, 'still starting up — try again', danger: true);
    return;
  }
  final ok = await session.messages.forward(message, to);
  if (!context.mounted) return;
  final name = to.displayName.isNotEmpty ? to.displayName : '@${to.username}';
  pixelToast(
    context,
    ok ? 'forwarded to $name' : 'that cannot be forwarded yet',
    danger: !ok,
  );
}
