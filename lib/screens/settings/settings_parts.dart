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

import '../../services/background_service.dart';
import '../../services/peer_session.dart';
import '../../utils/settings.dart';
import '../../utils/theme.dart';
import '../../widgets/pixel/pixel_kit.dart';
import '../../services/nearby_transport.dart';
import '../nearby_screen.dart';
import '../radio_screen.dart';

// The rows and switches the settings screens are built from.

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
    this.action = 'edit',
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final String action;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: InkWell(
        onTap: onTap,
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(), style: text.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium,
                    ),
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 12),
                PixelIcon('chevron_right', size: 12, color: p.inkDim),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ReadReceiptToggle extends StatefulWidget {
  const ReadReceiptToggle({super.key});

  @override
  State<ReadReceiptToggle> createState() => _ReadReceiptToggleState();
}

class _ReadReceiptToggleState extends State<ReadReceiptToggle> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AppSettings.readReceiptsEnabled().then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  Future<void> _toggle() async {
    final next = !(_enabled ?? true);
    setState(() => _enabled = next);
    await AppSettings.setReadReceiptsEnabled(next);
  }

  @override
  Widget build(BuildContext context) {
    return PixelSwitchRow(
      label: 'read receipts',
      value: _enabled,
      onTap: _toggle,
      description: _enabled == null
          ? '…'
          : _enabled!
          ? 'peers are told when you open their messages'
          : 'peers are never told when you read',
    );
  }
}

/// Keeping the app alive in the background, and the notification that costs.
class BackgroundDeliveryToggle extends StatefulWidget {
  const BackgroundDeliveryToggle({super.key});

  @override
  State<BackgroundDeliveryToggle> createState() =>
      _BackgroundDeliveryToggleState();
}

class _BackgroundDeliveryToggleState extends State<BackgroundDeliveryToggle> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AppSettings.backgroundDeliveryEnabled().then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  Future<void> _toggle() async {
    final next = !(_enabled ?? false);
    setState(() => _enabled = next);
    await AppSettings.setBackgroundDeliveryEnabled(next);
    await BackgroundService.applyPreference();
  }

  @override
  Widget build(BuildContext context) {
    return PixelSwitchRow(
      label: 'background delivery',
      value: _enabled,
      onTap: _toggle,
      description: _enabled == null
          ? '…'
          : _enabled!
          ? 'keeps running so messages arrive while away — Android requires a '
                'permanent notification for this'
          : 'messages arrive when you open the app',
    );
  }
}

/// Entry point for the LoRa module, with its live state.
class RadioRow extends StatelessWidget {
  const RadioRow({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final session = context.watch<SessionController>();
    if (!session.isReady) return const SizedBox.shrink();

    final radio = session.radio;
    return ValueListenableBuilder<String>(
      valueListenable: radio.status,
      builder: (context, status, _) {
        final peers = radio.sessions.length;
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: InkWell(
            onTap: () => Navigator.of(
              context,
            ).push(PixelPageRoute(builder: (_) => const RadioScreen())),
            highlightColor: p.surfaceAlt,
            splashColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('RADIO MODULE', style: text.titleSmall),
                        const SizedBox(height: 3),
                        Text(
                          radio.isConnected && peers > 0
                              ? '$status · $peers verified'
                              : status,
                          style: text.bodySmall?.copyWith(
                            color: radio.isConnected ? p.ok : p.inkDim,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  PixelIcon('chevron_right', size: 12, color: p.inkDim),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class SenderNameToggle extends StatefulWidget {
  const SenderNameToggle({super.key});

  @override
  State<SenderNameToggle> createState() => _SenderNameToggleState();
}

class _SenderNameToggleState extends State<SenderNameToggle> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AppSettings.showSenderInNotifications().then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  Future<void> _toggle() async {
    final next = !(_enabled ?? true);
    setState(() => _enabled = next);
    await AppSettings.setShowSenderInNotifications(next);
  }

  @override
  Widget build(BuildContext context) {
    return PixelSwitchRow(
      label: 'sender in notifications',
      value: _enabled,
      onTap: _toggle,
      description: _enabled == null
          ? '…'
          : _enabled!
          ? 'notifications show who wrote to you'
          : 'notifications show only that something arrived',
    );
  }
}

/// A labelled setting with a hard-edged switch.

class NearbyStatusRow extends StatelessWidget {
  const NearbyStatusRow({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();
    if (!session.isReady) return const SizedBox.shrink();

    return ValueListenableBuilder<NearbyState>(
      valueListenable: session.nearby.state,
      builder: (context, state, _) {
        final n = state.linked.length;
        return SettingsRow(
          label: 'bluetooth',
          value: n > 0
              ? '$n contact${n == 1 ? '' : 's'} in range · ${state.status}'
              : state.status,
          onTap: () => Navigator.of(
            context,
          ).push(PixelPageRoute(builder: (_) => const NearbyScreen())),
        );
      },
    );
  }
}
