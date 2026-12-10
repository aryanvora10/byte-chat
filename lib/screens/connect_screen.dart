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
import 'package:provider/provider.dart';

import '../models/contact.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';
import '../services/local_db.dart';
import '../services/user_service.dart';
import '../utils/connect_link.dart';
import '../utils/helpers.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_art.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import 'chat_screen.dart';
import 'scan_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _username = TextEditingController();
  final _pin = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  UserModel? _match;
  bool _loading = false;
  bool _searched = false;

  /// Set when the match came from a scanned code rather than typing.
  ConnectLink? _scanned;
  QrTrust? _trust;

  @override
  void dispose() {
    _username.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _searched = true;
      _match = null;
      _scanned = null;
      _trust = null;
    });

    try {
      final users = context.read<UserService>();
      final myUid = context.read<AuthService>().currentUid;
      final found = await users.lookupByConnectCode(
        username: _username.text,
        pin: _pin.text,
      );
      if (!mounted) return;
      if (found != null && found.uid == myUid) {
        setState(() => _match = null);
        pixelToast(context, 'that is your own connect code');
        return;
      }
      setState(() => _match = found);
    } catch (e) {
      if (mounted) pixelToast(context, 'lookup failed: $e', danger: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan() async {
    final link = await Navigator.of(
      context,
    ).push<ConnectLink>(PixelPageRoute(builder: (_) => const ScanScreen()));
    if (link == null || !mounted) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _searched = true;
      _match = null;
      _scanned = link;
      _trust = null;
    });
    try {
      final users = context.read<UserService>();
      final db = context.read<LocalDb>();
      final myUid = context.read<AuthService>().currentUid;
      final found = await users.lookupByConnectCode(
        username: link.username,
        pin: link.pin,
      );
      if (!mounted) return;
      if (found == null) {
        // The handle and PIN no longer resolve: they have rotated their PIN
        // since this code was shown.
        setState(() => _match = null);
        return;
      }
      if (found.uid == myUid) {
        setState(() => _scanned = null);
        pixelToast(context, 'that is your own code');
        return;
      }
      final known = await db.contact(found.uid);
      final trust = QrTrustRule.decide(
        scanned: link.publicKey,
        pinned: known?.publicKey,
        conflicting: known?.conflictingKey,
        published: found.publicKey,
      );
      if (!mounted) return;
      setState(() {
        _trust = trust;
        _match = trust == QrTrust.mismatch ? null : found;
      });
    } catch (e) {
      if (mounted) pixelToast(context, 'lookup failed: $e', danger: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openChat(UserModel user) async {
    final db = context.read<LocalDb>();
    final scanned = _scanned;
    final trust = _trust;
    try {
      final known = await db.contact(user.uid);
      if (scanned != null && trust != null && trust != QrTrust.mismatch) {
        // The key came off their screen, in person, and matched: as good a
        // check as reading the safety number aloud.
        if (known == null) {
          await db.upsertContact(
            Contact(
              uid: user.uid,
              username: user.username ?? '',
              displayName: user.displayName,
              addedAt: DateTime.now(),
              publicKey: scanned.publicKey,
              about: user.about,
              mascot: user.mascot,
            ),
          );
        }
        if (trust == QrTrust.acceptChange) await db.acceptKeyChange(user.uid);
        await db.setKeyVerified(user.uid, true);
        final contact = await db.contact(user.uid);
        if (!mounted || contact == null) return;
        pixelToast(context, 'connected · key verified in person');
        Navigator.of(context).pushReplacement(
          PixelPageRoute(builder: (_) => ChatScreen(contact: contact)),
        );
        return;
      }

      final contact = Contact(
        uid: user.uid,
        username: user.username ?? '',
        displayName: user.displayName,
        addedAt: DateTime.now(),
        publicKey: user.publicKey,
        about: user.about,
        mascot: user.mascot,
      );
      await db.upsertContact(contact);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        PixelPageRoute(builder: (_) => ChatScreen(contact: contact)),
      );
    } catch (e) {
      if (mounted) pixelToast(context, 'could not open link: $e', danger: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'add peer'),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'There is no search and no user list. Scan their code, or '
                  'type their handle and its 6-digit PIN.',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 18),
                PixelButton(
                  label: 'scan their code',
                  icon: 'qr',
                  onPressed: _loading ? null : _scan,
                ),
                const SizedBox(height: 6),
                Text(
                  'In person, scanning also verifies their key.',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 22),
                const PixelSectionLabel('or type it'),
                const SizedBox(height: 6),
                PixelField(
                  controller: _username,
                  label: 'handle',
                  prefixText: '@',
                  autofocus: true,
                  validator: (v) => Username.validate(v ?? ''),
                ),
                const SizedBox(height: 16),
                PixelField(
                  controller: _pin,
                  label: 'pin',
                  hint: '000000',
                  keyboardType: TextInputType.number,
                  letterSpacing: 8,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(ConnectPin.length),
                  ],
                  validator: (v) => ConnectPin.isValid(v ?? '')
                      ? null
                      : 'Enter the ${ConnectPin.length}-digit PIN',
                  onSubmitted: (_) => _lookup(),
                ),
                const SizedBox(height: 26),
                PixelButton(
                  label: 'resolve',
                  busy: _loading,
                  onPressed: _loading ? null : _lookup,
                ),
                const SizedBox(height: 26),
                if (!_loading && _searched) _buildResult(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResult() {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final user = _match;

    if (_trust == QrTrust.mismatch) {
      return PixelCard(
        borderColor: p.danger,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PixelIcon('warn', size: 16, color: p.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'KEY DOES NOT MATCH',
                    style: text.titleSmall?.copyWith(color: p.danger),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'The key in this code is not the one this account '
                    'publishes${_scanned == null ? '' : ' for @${_scanned!.username}'}, '
                    'or not the one you already hold for them. Either the '
                    'code is old — they reinstalled since — or someone is '
                    'standing in for them. Nothing was added. Ask them to '
                    'show their code again, from their own phone.',
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (user == null) {
      return PixelCard(
        borderColor: p.danger,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PixelIcon('warn', size: 16, color: p.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NO MATCH',
                    style: text.titleSmall?.copyWith(color: p.danger),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _scanned != null
                        ? 'This code is out of date: they have changed their '
                              'PIN since it was made. Ask them to show it '
                              'again.'
                        : 'Both halves must be exact. A rotated PIN kills '
                              'the old code immediately.',
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return PixelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PixelIdenticon(
                seed: user.uid,
                mascot: user.mascot,
                size: 48,
                online: Presence.isLive(
                  isOnline: user.isOnline,
                  lastSeen: user.lastSeen,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '@${user.username ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyLarge?.copyWith(color: p.accent),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_trust != null) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: PixelTag(
                _trust == QrTrust.acceptChange
                    ? 'new key confirmed in person'
                    : 'key verified in person',
                color: p.ok,
                icon: 'check',
              ),
            ),
          ],
          const SizedBox(height: 18),
          PixelButton(
            label: 'open link',
            icon: 'send',
            onPressed: () => _openChat(user),
          ),
        ],
      ),
    );
  }
}
