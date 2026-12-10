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

import '../../services/spaces/spaces.dart';
import '../../services/backend/backend.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/attachment.dart';
import '../../services/auth_service.dart';
import '../../services/user_service.dart';
import '../../utils/settings.dart';
import '../../utils/theme.dart';
import '../../widgets/contact_avatar.dart';
import '../../widgets/pixel/pixel_art.dart';
import '../../widgets/pixel/pixel_dialogs.dart';
import '../../widgets/pixel/pixel_kit.dart';
import '../profile_screen.dart';
import 'appearance_screen.dart';
import 'credits_screen.dart';
import 'settings_sections.dart';

/// The top of settings: who you are, then one row per area, then the
/// account. Each area is its own screen, so no screen is a wall of
/// switches.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AvatarRef? _avatar;
  String? _mascot;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final avatar = await AppSettings.ownAvatar();
    final mascot = await AppSettings.mascot();
    if (!mounted) return;
    setState(() {
      _avatar = avatar;
      _mascot = mascot;
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(PixelPageRoute(builder: (_) => screen));
    await _refresh();
  }

  Future<void> _signOut() async {
    final ownServer = context.read<Spaces>().mode == BackendMode.selfHosted;
    final confirm = await pixelConfirm(
      context,
      title: ownServer ? 'leave the server' : 'sign out',
      message: ownServer
          ? 'Your account on your server is deleted, with any mail it holds '
                'for you. Contacts and history stay on this phone.'
          : 'Sign out of this device. Contacts and history stay in the local '
                'vault; you will need this account to reach them again.',
      confirmLabel: ownServer ? 'leave' : 'sign out',
      danger: true,
    );
    if (!confirm || !mounted) return;
    await context.read<AuthService>().signOut();
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final uid = context.read<AuthService>().currentUid;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'settings'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (uid != null)
            StreamBuilder(
              stream: context.read<UserService>().userStream(uid),
              builder: (context, snap) {
                final user = snap.data;
                final handle = user?.username ?? '';
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: PixelCard(
                    padding: EdgeInsets.zero,
                    child: InkWell(
                      onTap: () => _open(const ProfileScreen()),
                      borderRadius: context.shape.corners,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            AvatarView(
                              picture: _avatar,
                              fileId: _avatar?.id,
                              size: 56,
                              fallback: PixelIdenticon(
                                seed: uid,
                                mascot: _mascot,
                                size: 56,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    user?.displayName ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.titleMedium,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    handle.isEmpty ? 'no handle' : '@$handle',
                                    style: text.bodySmall?.copyWith(
                                      color: p.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'picture, name, connect code, qr',
                                    style: text.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            PixelIcon(
                              'chevron_right',
                              size: 12,
                              color: p.inkDim,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 8),
          _Area(
            icon: 'lock',
            title: 'privacy & security',
            detail: 'read receipts, safety numbers',
            onTap: () => _open(const PrivacySettingsScreen()),
          ),
          _Area(
            icon: 'bell',
            title: 'notifications',
            detail: 'what a notification shows, muted chats',
            onTap: () => _open(const NotificationSettingsScreen()),
          ),
          _Area(
            icon: 'star',
            title: 'chats',
            detail: 'starred messages',
            onTap: () => _open(const ChatSettingsScreen()),
          ),
          _Area(
            icon: 'eye',
            title: 'appearance',
            detail: 'style, font, background, motion',
            onTap: () => _open(const AppearanceScreen()),
          ),
          _Area(
            icon: 'signal',
            title: 'connectivity',
            detail: 'background delivery, nearby, radio, carriers',
            onTap: () => _open(const ConnectivityScreen()),
          ),
          _Area(
            icon: 'info',
            title: 'about & credits',
            detail: 'fonts, backgrounds, licences',
            onTap: () => _open(const CreditsScreen()),
          ),
          const PixelSectionLabel('account'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: PixelButton(
              label: context.read<Spaces>().mode == BackendMode.selfHosted
                  ? 'leave server'
                  : 'sign out',
              kind: PixelButtonKind.danger,
              onPressed: _signOut,
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              'BYTECHAT V0.1.0',
              style: text.labelSmall,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 4),
          Center(
            child: Text(
              'history and contacts live on this device only',
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class _Area extends StatelessWidget {
  const _Area({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final String icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return Material(
      color: p.background,
      child: InkWell(
        onTap: onTap,
        highlightColor: p.surfaceAlt,
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 15, 20, 15),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              PixelIcon(icon, size: 16, color: p.accent),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title.toUpperCase(), style: text.labelLarge),
                    const SizedBox(height: 3),
                    Text(detail, style: text.bodySmall),
                  ],
                ),
              ),
              PixelIcon('chevron_right', size: 12, color: p.inkDim),
            ],
          ),
        ),
      ),
    );
  }
}
