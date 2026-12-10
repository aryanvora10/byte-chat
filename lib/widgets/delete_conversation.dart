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
import '../services/local_db.dart';
import '../services/notification_service.dart';
import 'pixel/pixel_dialogs.dart';

enum DeleteOutcome { none, messagesCleared, contactRemoved }

/// Offers the two ways to get rid of a conversation.
///
/// Deletion is local and final. There is no server copy to remove and no way
/// to reach the other phone, so the peer keeps everything either way — the
/// dialog says so rather than letting anyone assume otherwise.
Future<DeleteOutcome> confirmDeleteConversation(
  BuildContext context,
  Contact contact,
) async {
  final name = contact.displayName.isNotEmpty
      ? contact.displayName
      : (contact.username.isEmpty ? 'this contact' : '@${contact.username}');

  final choice = await pixelChoice(
    context,
    title: 'delete',
    message:
        'This removes them from this device only. $name keeps their copy of '
        'the conversation, and nothing can be recalled from their phone.',
    options: const [
      (label: 'clear messages', icon: 'close', danger: true),
      (label: 'delete contact and messages', icon: 'warn', danger: true),
    ],
  );
  if (choice == null || !context.mounted) return DeleteOutcome.none;

  final db = context.read<LocalDb>();
  await NotificationService.clearConversation(contact.uid);

  if (choice == 0) {
    await db.clearMessagesWith(contact.uid);
    return DeleteOutcome.messagesCleared;
  }
  await db.deleteContact(contact.uid);
  return DeleteOutcome.contactRemoved;
}
