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
import 'package:usb_serial/usb_serial.dart';

import '../models/contact.dart';
import '../services/local_db.dart';
import '../services/peer_session.dart';
import '../services/radio/radio_link.dart';
import '../services/radio/radio_transport.dart';
import '../utils/settings.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import '../widgets/contact_avatar.dart';

class RadioScreen extends StatefulWidget {
  const RadioScreen({super.key});

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  List<UsbDevice> _usbDevices = const [];
  List<Contact> _contacts = const [];
  Timer? _refresh;
  bool _busy = false;
  bool? _preferRadio;

  RadioTransport? get _radio {
    final session = context.read<SessionController>();
    return session.isReady ? session.radio : null;
  }

  @override
  void initState() {
    super.initState();
    _scan();
    _loadContacts();
    AppSettings.preferRadio().then((value) {
      if (mounted) setState(() => _preferRadio = value);
    });
    // Sessions expire on a timer and USB devices come and go, so the screen
    // re-reads rather than waiting for an event that may never arrive.
    _refresh = Timer.periodic(
      const Duration(seconds: 3),
      (_) => mounted ? setState(() {}) : null,
    );
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    final contacts = await context.read<LocalDb>().contacts();
    if (mounted) setState(() => _contacts = contacts);
  }

  Future<void> _scan() async {
    final devices = await UsbRadioLink.list();
    if (mounted) setState(() => _usbDevices = devices);
  }

  Future<void> _attach(RadioLink link) async {
    final radio = _radio;
    if (radio == null) return;
    setState(() => _busy = true);
    await radio.attach(link);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!radio.isConnected) {
      pixelToast(context, 'could not reach the module', danger: true);
    }
  }

  Future<void> _detach() async {
    setState(() => _busy = true);
    await _radio?.detach();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final radio = _radio;

    if (radio == null) {
      return Scaffold(
        appBar: pixelAppBar(context, title: 'radio'),
        body: const Center(child: PixelStatusLine('opening transport')),
      );
    }

    return Scaffold(
      appBar: pixelAppBar(
        context,
        title: 'radio',
        actions: [
          PixelIconButton(icon: 'refresh', tooltip: 'Rescan', onTap: _scan),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: ValueListenableBuilder<String>(
              valueListenable: radio.status,
              builder: (context, status, _) => PixelCard(
                borderColor: radio.isConnected ? p.accent : p.border,
                child: Row(
                  children: [
                    PixelIcon(
                      radio.isConnected ? 'signal' : 'dot',
                      size: 16,
                      color: radio.isConnected ? p.accent : p.inkDim,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(status, style: text.bodyMedium),
                          if (radio.link?.nodeName != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              '${radio.link!.kind} · '
                              'SF${radio.link!.spreadFactor ?? '?'} · '
                              '${radio.link!.txPower ?? '?'} dBm',
                              style: text.labelSmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (radio.isConnected)
                      PixelButton(
                        label: 'detach',
                        kind: PixelButtonKind.danger,
                        compact: true,
                        expand: false,
                        busy: _busy,
                        onPressed: _detach,
                      ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 8),
          PixelSwitchRow(
            label: 'send over radio first',
            value: _preferRadio,
            onTap: () async {
              final next = !(_preferRadio ?? false);
              setState(() => _preferRadio = next);
              await AppSettings.setPreferRadio(next);
            },
            description: (_preferRadio ?? false)
                ? 'a verified radio link is used even when there is internet'
                : 'radio is used only when nothing faster can reach them',
          ),

          if (!radio.isConnected) ...[
            const PixelSectionLabel('connect over usb'),
            if (_usbDevices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'No serial device attached. Plug the board in with an OTG '
                  'cable and rescan.',
                  style: text.bodySmall,
                ),
              )
            else
              for (final device in _usbDevices)
                _Row(
                  label: device.productName ?? 'USB serial',
                  value: device.manufacturerName ?? 'unknown vendor',
                  onTap: _busy ? null : () => _attach(UsbRadioLink(device)),
                ),

            const PixelSectionLabel('connect over wifi'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Join the board\'s access point (LoRaNode-…) in Android '
                'settings first, then attach here.',
                style: text.bodySmall,
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: PixelButton(
                label: 'attach at 192.168.4.1',
                icon: 'signal',
                busy: _busy,
                onPressed: () => _attach(WifiRadioLink()),
              ),
            ),
          ],

          if (radio.isConnected) ...[
            const PixelSectionLabel('peers on air'),
            _Peers(radio: radio, contacts: _contacts),
          ],

          const PixelSectionLabel('log'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ValueListenableBuilder<List<String>>(
              valueListenable: radio.log,
              builder: (context, lines, _) => PixelCard(
                child: lines.isEmpty
                    ? Text('Nothing heard yet.', style: text.bodySmall)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final line in lines.reversed.take(24))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(line, style: text.bodySmall),
                            ),
                        ],
                      ),
              ),
            ),
          ),

          const PixelSectionLabel('how this works'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Radio is a broadcast medium: every board in range hears every '
              'packet. So nothing readable is ever transmitted, and nothing '
              'is transmitted at all until the far end has answered a '
              'challenge that proves it holds the private key you pinned. '
              'Until a peer appears below, messages to them take another '
              'route or wait in the outbox.',
              style: text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Contacts that have completed the challenge, and those that have not.
class _Peers extends StatelessWidget {
  const _Peers({required this.radio, required this.contacts});

  final RadioTransport radio;
  final List<Contact> contacts;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    if (contacts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text('No contacts to reach yet.', style: text.bodySmall),
      );
    }

    return Column(
      children: [
        for (final contact in contacts)
          Builder(
            builder: (context) {
              final session = radio.sessionFor(contact.uid);
              final name = contact.displayName.isNotEmpty
                  ? contact.displayName
                  : '@${contact.username}';
              return DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.border)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Row(
                    children: [
                      ContactAvatar(contact: contact, size: 34),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, style: text.bodyMedium),
                            const SizedBox(height: 3),
                            Text(
                              session == null
                                  ? (contact.publicKey?.isNotEmpty ?? false)
                                        ? 'not on air'
                                        : 'no pinned key — cannot use radio'
                                  : 'verified'
                                        '${session.rssi == null ? '' : ' · ${session.rssi} dBm'}',
                              style: text.labelSmall?.copyWith(
                                color: session == null ? p.inkDim : p.ok,
                              ),
                            ),
                          ],
                        ),
                      ),
                      PixelIcon(
                        session == null ? 'dot' : 'lock',
                        size: 12,
                        color: session == null ? p.border : p.ok,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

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
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(), style: text.titleSmall),
                    const SizedBox(height: 3),
                    Text(value, style: text.bodySmall),
                  ],
                ),
              ),
              if (onTap != null)
                PixelIcon('chevron_right', size: 12, color: p.inkDim),
            ],
          ),
        ),
      ),
    );
  }
}
