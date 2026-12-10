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

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../utils/settings.dart';

@pragma('vm:entry-point')
void startBackgroundService() {
  FlutterForegroundTask.setTaskHandler(_KeepAliveHandler());
}

class _KeepAliveHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class BackgroundService {
  BackgroundService._();

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static void configure() {
    if (!_supported) return;

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        // Suffixed because Android freezes a channel's importance the first
        // time it is created and ignores every later change. The old
        // 'bytechat_delivery' channel is stuck at LOW on any device that has
        // already run this app; a new id is the only way to be quieter.
        channelId: 'bytechat_delivery_v2',
        channelName: 'Background delivery',
        channelDescription:
            'Shown only while ByteChat is set to keep running in the '
            'background.',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  /// Starts the keep-alive service, but only if the user asked for it.
  ///
  /// Android has no such thing as a silent foreground service: the
  /// notification is the price of the process staying alive, and the platform
  /// will not let it be hidden. So the service is opt-in and off by default,
  /// and the notification exists only for people who chose the trade.
  ///
  /// Without it, messages arrive when the app is next opened — a push says
  /// something is waiting, and opening the app collects it.
  static Future<void> applyPreference() async {
    if (!_supported) return;
    if (await AppSettings.backgroundDeliveryEnabled()) {
      await start();
    } else {
      await stop();
    }
  }

  static Future<void> start() async {
    if (!_supported) return;
    if (await FlutterForegroundTask.isRunningService) return;

    await FlutterForegroundTask.requestNotificationPermission();

    await FlutterForegroundTask.startService(
      notificationTitle: 'ByteChat',
      notificationText: 'Running',
      callback: startBackgroundService,
    );
  }

  static Future<void> stop() async {
    if (!_supported) return;
    await FlutterForegroundTask.stopService();
  }
}
