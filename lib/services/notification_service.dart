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

import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../utils/settings.dart';

class NotificationService {
  NotificationService._();

  static const String channelId = 'bytechat_messages';

  static const Color _accent = Color(0xFF74C25C);

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _ready = false;

  static ValueChanged<String>? onOpenConversation;

  /// The space in use, so a tap on a message notification can come back to
  /// it after another space was opened.
  static String space = '';

  /// Opens another space, from a tap on one of its notifications.
  static ValueChanged<String>? onOpenSpace;

  static Future<void> init() async {
    if (_ready || kIsWeb) return;

    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );

    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) => route(response.payload),
    );

    if (Platform.isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          channelId,
          'Messages',
          description: 'New messages from your contacts.',
          importance: Importance.high,
        ),
      );
    }

    _ready = true;
  }

  /// Routes a notification that launched the app from a cold start.
  ///
  /// `onDidReceiveNotificationResponse` never fires in that case: the tap
  /// happened before this isolate existed. Without this, opening the app from
  /// a notification lands on the conversation list rather than the chat.
  static Future<void> handleLaunch() async {
    if (kIsWeb) return;
    await init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return;
    route(details?.notificationResponse?.payload);
  }

  /// A conversation to open once its space has been switched to.
  static String? _pending;

  /// The conversation a tap asked for in [spaceId], if any; asked once.
  static String? takePending() {
    final peer = _pending;
    _pending = null;
    return peer;
  }

  /// Payloads are `space|peer` for a message, `space:id` for news from a
  /// space not in use, or a bare peer uid from a cloud push.
  static void route(String? payload) {
    if (payload == null || payload.isEmpty) return;
    if (payload.startsWith('space:')) {
      onOpenSpace?.call(payload.substring(6));
      return;
    }
    final bar = payload.indexOf('|');
    if (bar < 0) {
      onOpenConversation?.call(payload);
      return;
    }
    final target = payload.substring(0, bar);
    final peer = payload.substring(bar + 1);
    if (target == space) {
      onOpenConversation?.call(peer);
    } else {
      _pending = peer;
      onOpenSpace?.call(target);
    }
  }

  /// "Something new on [name]", for a space not in use. No sender and no
  /// text: the message is still sealed on the server, to be opened when
  /// the space is.
  static Future<void> showSpaceNews({
    required String spaceId,
    required String name,
    required int count,
  }) async {
    if (kIsWeb) return;
    await init();
    final title = name;
    final body = count > 1 ? '$count new messages' : 'A new message';
    await _plugin.show(
      id: 'space_$spaceId'.hashCode & 0x7fffffff,
      title: title,
      body: body,
      notificationDetails: _details(
        title: title,
        body: body,
        tag: 'bytechat_space_$spaceId',
      ),
      payload: 'space:$spaceId',
    );
  }

  static NotificationDetails _details({
    required String title,
    required String body,
    String? tag,
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        'Messages',
        channelDescription: 'New messages from your contacts.',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        color: _accent,
        ticker: title,
        tag: tag,
        // One ByteChat heading in the shade instead of a scattered pile.
        groupKey: 'bytechat_conversations',
        // No summaryText: Android already prints the app name in the header,
        // and setting it prints "ByteChat" a second time beside it.
        styleInformation: BigTextStyleInformation(
          body,
          contentTitle: title,
          htmlFormatBigText: false,
          htmlFormatContentTitle: false,
        ),
      ),
      iOS: const DarwinNotificationDetails(
        threadIdentifier: 'bytechat',
        interruptionLevel: InterruptionLevel.active,
      ),
    );
  }

  /// What a contact is called on a lock screen.
  ///
  /// Display name first: it is what the person chose to be called, while a
  /// handle is an address. When the sender is hidden nothing identifying is
  /// shown — though note the name still travelled inside the push payload, so
  /// this controls what is *displayed*, not what was sent.
  static Future<String> _titleFor({
    required String displayName,
    required String username,
  }) async {
    if (!await AppSettings.showSenderInNotifications()) return 'ByteChat';
    if (displayName.isNotEmpty) return displayName;
    if (username.isNotEmpty) return '@$username';
    return 'ByteChat';
  }

  /// Whether this conversation is silenced.
  ///
  /// Checked here rather than at each call site so that every path to a
  /// notification — a delivered message, or a push woken in a background
  /// isolate — obeys the same switch.
  static Future<bool> _silenced(String peerUid) async =>
      (await AppSettings.mutedPeers()).contains(peerUid);

  static Future<void> showMessage({
    required String peerUid,
    required String displayName,
    required String username,
    required String body,
  }) async {
    if (kIsWeb) return;
    if (await _silenced(peerUid)) return;
    await init();

    final showSender = await AppSettings.showSenderInNotifications();
    final title = await _titleFor(displayName: displayName, username: username);
    final text = showSender ? body : 'You have a new message';

    await _plugin.show(
      id: peerUid.hashCode & 0x7fffffff,
      title: title,
      body: text,
      notificationDetails: _details(
        title: title,
        body: text,
        tag: 'bytechat_$peerUid',
      ),
      payload: '$space|$peerUid',
    );
  }

  /// Draws a notification for a data-only push.
  ///
  /// The server sends no `notification` block on purpose, so nothing appears
  /// unless this runs — including inside the background isolate, where none
  /// of the app's state exists.
  static Future<void> showFromPush(Map<String, dynamic> data) async {
    if (kIsWeb) return;
    final peerUid = data['peerUid'] as String? ?? '';
    if (peerUid.isEmpty) return;
    if (await _silenced(peerUid)) return;

    final showSender = await AppSettings.showSenderInNotifications();
    final title = await _titleFor(
      displayName: data['senderDisplayName'] as String? ?? '',
      username: data['senderUsername'] as String? ?? '',
    );

    final count = int.tryParse(data['pendingCount'] as String? ?? '') ?? 1;
    final body = !showSender
        ? 'You have new messages'
        : (count > 1 ? '$count messages waiting' : 'A message is waiting');

    await init();
    await _plugin.show(
      id: peerUid.hashCode & 0x7fffffff,
      title: title,
      body: body,
      notificationDetails: _details(
        title: title,
        body: body,
        tag: data['notificationTag'] as String? ?? 'bytechat_$peerUid',
      ),
      payload: peerUid,
    );
  }

  static Future<void> clearConversation(String peerUid) async {
    if (kIsWeb) return;
    await _plugin.cancel(id: peerUid.hashCode & 0x7fffffff);
  }
}
