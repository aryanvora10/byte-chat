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
import 'dart:io';

import 'package:bytechat_server/bytechat_server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owns the running server for the app: starts it, stops it, restarts it
/// when its port changes, keeps a phone running it awake, and tells the
/// screens when anything changed.
class ServerController extends ChangeNotifier {
  ServerController(this.store) : reachability = Reachability(), _setUp = false {
    server = ByteServer(store, reachability: reachability);
    _sub = server.changes.listen((_) => notifyListeners());
  }

  final ServerStore store;
  final Reachability reachability;
  late final ByteServer server;
  late final StreamSubscription<void> _sub;

  static const String _setUpKey = 'server_set_up';
  static const String _autoStartKey = 'server_auto_start';

  bool _setUp;
  bool _busy = false;
  String? error;

  /// Whether the first-run questions have been answered.
  bool get isSetUp => _setUp;
  bool get busy => _busy;
  bool get running => server.running;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _setUp = prefs.getBool(_setUpKey) ?? false;
    if (_setUp && (prefs.getBool(_autoStartKey) ?? true)) await start();
    notifyListeners();
  }

  Future<void> finishSetUp({
    required String name,
    required JoinPolicy policy,
    required int port,
  }) async {
    server.updateConfig((c) {
      c
        ..name = name.trim().isEmpty ? 'my server' : name.trim()
        ..policy = policy
        ..port = port;
    });
    await store.flush();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_setUpKey, true);
    _setUp = true;
    await start();
  }

  Future<void> start() async {
    if (running || _busy) return;
    _busy = true;
    error = null;
    notifyListeners();
    try {
      await server.start();
      await _keepAwake(true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoStartKey, true);
    } on SocketException catch (e) {
      error = e.osError?.errorCode == 48 || e.osError?.errorCode == 98
          ? 'Port ${store.config.port} is already in use. Choose another '
                'under Network.'
          : 'Could not start: ${e.message}';
    } catch (e) {
      error = 'Could not start: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    if (!running || _busy) return;
    _busy = true;
    notifyListeners();
    try {
      await server.stop();
      await _keepAwake(false);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoStartKey, false);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// A new port takes effect on a restart; phones learn the new address
  /// from discovery, or from the server once they reach it some other way.
  Future<void> changePort(int port) async {
    server.updateConfig((c) => c.port = port);
    if (running) {
      await stop();
      await start();
    }
  }

  Future<void> refreshReachability() async {
    await reachability.refresh();
    notifyListeners();
  }

  // ---- phones running the server -----------------------------------------

  static bool get _android => !kIsWeb && Platform.isAndroid;

  static void configureKeepAwake() {
    if (!_android) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'bytechat_server',
        channelName: 'Server running',
        channelDescription: 'Shown while this phone is hosting the server.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  /// On Android, a foreground service keeps the process — and so the
  /// server — alive with the screen off. Desktops need nothing.
  Future<void> _keepAwake(bool on) async {
    if (!_android) return;
    try {
      if (on) {
        if (await FlutterForegroundTask.isRunningService) return;
        await FlutterForegroundTask.requestNotificationPermission();
        await FlutterForegroundTask.startService(
          notificationTitle: 'ByteChat Server',
          notificationText: 'Hosting on port ${server.port}',
          callback: startKeepAwake,
        );
      } else {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('Keep-awake failed: $e');
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    unawaited(server.dispose());
    super.dispose();
  }
}

@pragma('vm:entry-point')
void startKeepAwake() {
  FlutterForegroundTask.setTaskHandler(_KeepAwake());
}

class _KeepAwake extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
