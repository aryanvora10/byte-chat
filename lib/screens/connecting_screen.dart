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

import '../utils/settings.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_kit.dart';

/// Waiting for the server to confirm who this is. After a few seconds
/// without an answer, offers to go in on the identity saved last time:
/// everything that does not need the server — reading, Bluetooth, radio,
/// carriers — works without it, and the rest catches up once online.
class ConnectingScreen extends StatefulWidget {
  const ConnectingScreen({
    super.key,
    required this.uid,
    required this.onEnterOffline,
  });

  final String uid;
  final void Function(({String username, String displayName}) identity)
  onEnterOffline;

  static const Duration patience = Duration(seconds: 5);

  @override
  State<ConnectingScreen> createState() => _ConnectingScreenState();
}

class _ConnectingScreenState extends State<ConnectingScreen> {
  Timer? _timer;
  bool _slow = false;
  ({String username, String displayName})? _cached;

  @override
  void initState() {
    super.initState();
    _timer = Timer(ConnectingScreen.patience, () {
      if (mounted) setState(() => _slow = true);
    });
    AppSettings.cachedIdentity(widget.uid).then((identity) {
      if (mounted) setState(() => _cached = identity);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final cached = _cached;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PixelIcon('mask', size: 64, color: p.border),
              const SizedBox(height: 26),
              const PixelStatusLine('reaching the server'),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: !_slow
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 28),
                        child: Column(
                          children: [
                            Text(
                              cached == null
                                  ? 'No answer from the server. This phone '
                                        'has not loaded your profile before, '
                                        'so it needs the internet once.'
                                  : 'No answer from the server. You can go '
                                        'in without it: Bluetooth, radio and '
                                        'carriers still work, and the rest '
                                        'catches up when you are back online.',
                              textAlign: TextAlign.center,
                              style: text.bodyMedium?.copyWith(color: p.inkDim),
                            ),
                            if (cached != null) ...[
                              const SizedBox(height: 20),
                              PixelButton(
                                label: 'enter offline',
                                icon: 'bluetooth',
                                onPressed: () => widget.onEnterOffline(cached),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
