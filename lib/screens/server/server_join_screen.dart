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

import 'package:bytechat_server/client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/spaces/spaces.dart';
import '../../services/background_service.dart';
import '../../services/backend/backend.dart';
import '../../services/server/server_session.dart';
import '../../utils/helpers.dart';
import '../../utils/settings.dart';
import '../../utils/theme.dart';
import '../../widgets/pixel/pixel_dialogs.dart';
import '../../widgets/pixel/pixel_kit.dart';
import '../scan_screen.dart';

Object? _readServerCode(String? raw) =>
    raw == null ? null : ServerLinkCode.parse(raw);

/// Finding a self-hosted server, then joining it.
class ServerJoinScreen extends StatefulWidget {
  const ServerJoinScreen({super.key});

  @override
  State<ServerJoinScreen> createState() => _ServerJoinScreenState();
}

class _ServerJoinScreenState extends State<ServerJoinScreen> {
  final _code = TextEditingController();
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _invite = TextEditingController();
  final _form = GlobalKey<FormState>();

  bool _searching = false;
  List<FoundServer>? _found;
  bool _joining = false;
  bool _stayConnected = true;
  String? _error;

  @override
  void dispose() {
    for (final c in [_code, _username, _name, _invite]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _use(ServerLinkCode code) async {
    if (code.invite != null) _invite.text = code.invite!;
    setState(() => _error = null);
    await context.read<ServerSession>().choose(code);
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<Object?>(
      PixelPageRoute(
        builder: (_) => const ScanScreen(
          read: _readServerCode,
          title: 'scan server code',
          prompt: 'point at the code in ByteChat Server',
        ),
      ),
    );
    if (code is ServerLinkCode && mounted) await _use(code);
  }

  Future<void> _paste() async {
    final code = ServerLinkCode.parse(_code.text);
    if (code == null) {
      pixelToast(context, 'that is not a server code', danger: true);
      return;
    }
    await _use(code);
  }

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _found = null;
    });
    try {
      final found = await ServerClient.discoverOnNetwork(
        wait: const Duration(seconds: 2),
      );
      if (mounted) setState(() => _found = found);
    } catch (_) {
      if (mounted) setState(() => _found = const []);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _join() async {
    if (!_form.currentState!.validate()) return;
    final session = context.read<ServerSession>();
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final handle = Username.normalize(_username.text);
      await session.join(
        username: handle,
        displayName: _name.text.trim().isEmpty ? handle : _name.text.trim(),
        invite: _invite.text.trim().isEmpty ? null : _invite.text.trim(),
        mascot: await AppSettings.mascot(),
      );
      if (_stayConnected) {
        await AppSettings.setBackgroundDeliveryEnabled(true);
        await BackgroundService.applyPreference();
      }
    } on ServerError catch (e) {
      setState(
        () => _error = switch (e.code) {
          'taken' => '@${Username.normalize(_username.text)} is taken here.',
          'bad-username' => 'That handle is not allowed.',
          'invite-required' =>
            'This server is invite only. Ask its owner for an invite code.',
          'bad-invite' => 'That invite is used up, expired or mistyped.',
          'offline' || 'timeout' =>
            'The server is not answering. Check it is running, then try '
                'again.',
          _ => 'The server said no (${e.code}).',
        },
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<ServerSession>();
    final chosen = session.server;
    return Scaffold(
      appBar: pixelAppBar(
        context,
        title: chosen == null ? 'your own server' : 'join ${chosen.name}',
        showBack: false,
        actions: [
          if (chosen != null)
            PixelIconButton(
              icon: 'close',
              tooltip: 'Use a different server',
              onTap: () => session.leave(),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: chosen == null ? _findStep(context) : _joinStep(session),
          ),
        ),
      ),
    );
  }

  Widget _findStep(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Open ByteChat Server on the computer that hosts it. Its Overview '
          'shows a code: scan it, or paste it below.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 20),
        PixelButton(label: 'scan server code', icon: 'qr', onPressed: _scan),
        const SizedBox(height: 20),
        PixelField(
          controller: _code,
          label: 'server code',
          hint: 'bcs1.…',
          suffix: PixelIconButton(
            icon: 'copy',
            tooltip: 'Paste',
            onTap: () async {
              final data = await Clipboard.getData('text/plain');
              if (data?.text != null) _code.text = data!.text!;
            },
          ),
        ),
        const SizedBox(height: 10),
        PixelButton(
          label: 'use this code',
          kind: PixelButtonKind.ghost,
          onPressed: _paste,
        ),
        const PixelSectionLabel('on this network'),
        PixelButton(
          label: _searching ? 'looking…' : 'look for servers here',
          icon: 'search',
          kind: PixelButtonKind.ghost,
          busy: _searching,
          onPressed: _searching ? null : _search,
        ),
        if (_found != null) ...[
          const SizedBox(height: 12),
          if (_found!.isEmpty)
            Text(
              'None answered. The server may be on another network, or its '
              '"answer phones on this network" setting is off.',
              style: text.bodySmall,
            ),
          for (final s in _found!)
            InkWell(
              onTap: () => _use(
                ServerLinkCode(
                  serverKey: s.serverKey,
                  name: s.name,
                  addresses: [s.address],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    PixelIcon('power', size: 16, color: p.ok),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.name, style: text.titleMedium),
                          Text(
                            'key ${serverFingerprint(s.serverKey)} · ${s.address}',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    PixelIcon('chevron_right', size: 12, color: p.inkDim),
                  ],
                ),
              ),
            ),
          if (_found!.isNotEmpty)
            Text(
              'Check the key matches the one ByteChat Server shows before '
              'joining: anyone on this network could answer.',
              style: text.bodySmall,
            ),
        ],
        const SizedBox(height: 32),
        Center(
          child: TextButton(
            onPressed: () async {
              // Not joined, so nothing is lost: this space just goes.
              final spaces = context.read<Spaces>();
              final here = spaces.active!;
              if (spaces.all.length == 1) await spaces.add(BackendMode.cloud);
              await spaces.remove(here.id, wipe: !here.isFirst);
            },
            child: Text(
              context.watch<Spaces>().all.length > 1
                  ? 'not now — remove this space'
                  : 'use ByteChat cloud instead',
              style: text.labelMedium?.copyWith(color: p.inkDim),
            ),
          ),
        ),
      ],
    );
  }

  Widget _joinStep(ServerSession session) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final server = session.server!;
    final (status, color) = switch (session.state) {
      LinkState.online => ('connected via ${session.via}', p.ok),
      LinkState.connecting => ('connecting…', p.warn),
      _ => ('not reachable yet — trying every address it has', p.warn),
    };
    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          PixelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(server.name.toUpperCase(), style: text.labelLarge),
                const SizedBox(height: 6),
                Text('KEY ${server.fingerprint}', style: text.labelMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    PixelIcon('dot', size: 12, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status,
                        style: text.bodySmall?.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'The key is how your phone knows it is this server, '
                  'wherever it is. It should match the one on the server\'s '
                  'screen.',
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          PixelField(
            controller: _username,
            label: 'handle',
            prefixText: '@',
            helper: 'How people find you on this server.',
            validator: (v) => Username.validate(v ?? ''),
          ),
          const SizedBox(height: 14),
          PixelField(controller: _name, label: 'display name'),
          const SizedBox(height: 14),
          PixelField(
            controller: _invite,
            label: 'invite code',
            hint: 'if the owner gave you one',
            textCapitalization: TextCapitalization.characters,
          ),
          const SizedBox(height: 8),
          PixelSwitchRow(
            label: 'stay connected for notifications',
            value: _stayConnected,
            description:
                'Your server is your notification server: the phone keeps a '
                'connection to it, so new messages arrive even with the app '
                'closed. Uses a little battery.',
            onTap: () => setState(() => _stayConnected = !_stayConnected),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: text.bodyMedium?.copyWith(color: p.danger)),
          ],
          const SizedBox(height: 20),
          PixelButton(
            label: 'join',
            icon: 'user_plus',
            busy: _joining,
            onPressed: session.online && !_joining ? _join : null,
          ),
        ],
      ),
    );
  }
}
