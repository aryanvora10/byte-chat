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

import '../services/spaces/spaces.dart';
import '../services/backend/backend.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/peer_session.dart';
import '../services/user_service.dart';
import '../utils/helpers.dart';
import '../utils/mascots.dart';
import '../utils/settings.dart';
import '../utils/theme.dart';
import '../widgets/connect_code_card.dart';
import '../widgets/pixel/pixel_art.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';
import '../models/attachment.dart';
import '../widgets/contact_avatar.dart';
import 'photo_edit_screen.dart';
import 'settings/settings_parts.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String? _mascotPreview;
  AvatarRef? _avatar;
  bool _settingAvatar = false;

  @override
  void initState() {
    super.initState();
    AppSettings.mascot().then((value) {
      if (mounted) setState(() => _mascotPreview = value);
    });
    _readAvatar();
  }

  Future<void> _readAvatar() async {
    final avatar = await AppSettings.ownAvatar();
    if (mounted) setState(() => _avatar = avatar);
  }

  /// Choose, take or remove the profile picture.
  Future<void> _avatarMenu() async {
    final choice = await pixelMenu<String>(
      context,
      title: 'profile picture',
      items: [
        const PixelMenuItem(
          value: 'gallery',
          label: 'choose a photo or gif',
          icon: 'image',
        ),
        const PixelMenuItem(
          value: 'camera',
          label: 'take a photo',
          icon: 'camera',
        ),
        if (_avatar != null)
          const PixelMenuItem(
            value: 'remove',
            label: 'remove picture',
            icon: 'trash',
            detail: 'back to your mascot',
            danger: true,
          ),
      ],
    );
    if (choice == null || !mounted) return;
    final session = context.read<SessionController>();
    if (!session.isReady) {
      pixelToast(context, 'still starting up — try again', danger: true);
      return;
    }
    if (choice == 'remove') {
      await session.messages.removeOwnAvatar();
      await _readAvatar();
      if (mounted) pixelToast(context, 'picture removed');
      return;
    }

    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
        requestFullMetadata: false,
      );
    } catch (e) {
      if (mounted) pixelToast(context, 'could not open that: $e', danger: true);
      return;
    }
    if (file == null || !mounted) return;
    final raw = await file.readAsBytes();
    if (!mounted) return;
    final edited = await Navigator.of(context).push<PhotoEditResult>(
      PixelPageRoute(
        builder: (_) => PhotoEditScreen(
          photos: [raw],
          recipient: 'your profile',
          forAvatar: true,
        ),
      ),
    );
    if (edited == null || edited.photos.isEmpty || !mounted) return;

    setState(() => _settingAvatar = true);
    final ok = await session.messages.setOwnAvatar(edited.photos.first.bytes);
    await _readAvatar();
    if (!mounted) return;
    setState(() => _settingAvatar = false);
    pixelToast(
      context,
      ok
          ? 'picture set — contacts see it the next time your phones link'
          : 'that picture cannot be used — over 2 MB, or not an image',
      danger: !ok,
    );
  }

  Future<void> _editName(String current) async {
    final result = await pixelPrompt(
      context,
      title: 'edit name',
      label: 'display name',
      initial: current,
      textCapitalization: TextCapitalization.words,
      validator: (v) =>
          (v == null || v.trim().length < 2) ? 'Name too short' : null,
    );
    if (result == null || result.isEmpty || result == current) return;
    if (!mounted) return;
    await context.read<AuthService>().updateDisplayName(result);
    if (mounted) pixelToast(context, 'name updated');
  }

  Future<void> _editAbout(String current) async {
    final result = await pixelPrompt(
      context,
      title: 'edit about',
      label: 'about',
      initial: current,
      hint: 'one line',
      textCapitalization: TextCapitalization.sentences,
    );
    if (result == null || result == current) return;
    if (!mounted) return;
    await context.read<AuthService>().updateAbout(result);
    if (mounted) pixelToast(context, 'about updated');
  }

  Future<void> _rotatePin() async {
    final confirm = await pixelConfirm(
      context,
      title: 'rotate pin',
      message:
          'The current PIN stops working immediately. Existing conversations '
          'survive, but anyone holding the old code can no longer find you.',
      confirmLabel: 'rotate',
    );
    if (!confirm || !mounted) return;

    final uid = context.read<AuthService>().currentUid!;
    final users = context.read<UserService>();
    try {
      await users.rotatePin(uid);
      if (mounted) pixelToast(context, 'new pin issued');
    } catch (e) {
      if (mounted) {
        pixelToast(context, 'could not rotate pin: $e', danger: true);
      }
    }
  }

  Future<void> _changeUsername(String current) async {
    final result = await pixelPrompt(
      context,
      title: 'change handle',
      label: 'handle',
      initial: current,
      prefixText: '@',
      helper: 'your pin is reissued too',
      validator: (v) => Username.validate(v ?? ''),
    );
    if (result == null || !mounted) return;
    if (Username.normalize(result) == current) return;

    final uid = context.read<AuthService>().currentUid!;
    final users = context.read<UserService>();
    try {
      await users.claimUsername(uid: uid, rawUsername: result);
      if (mounted) pixelToast(context, 'handle updated');
    } on UsernameTakenException catch (e) {
      if (mounted) {
        pixelToast(context, '@${e.username} is claimed', danger: true);
      }
    } catch (e) {
      if (mounted) {
        pixelToast(context, 'could not change handle: $e', danger: true);
      }
    }
  }

  Future<void> _secureAccount() async {
    final credentials = await pixelDialog<({String email, String password})>(
      context,
      title: 'anchor this ghost',
      content: const _AnchorForm(),
      actions: const [],
    );
    if (credentials == null || !mounted) return;

    try {
      await context.read<AuthService>().linkEmailPassword(
        email: credentials.email,
        password: credentials.password,
      );
      if (mounted) pixelToast(context, 'account anchored — sign in with email');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        pixelToast(context, switch (e.code) {
          'email-already-in-use' => 'that email already has an account',
          'credential-already-in-use' => 'those credentials are already used',
          'weak-password' => 'choose a stronger password',
          _ => 'could not anchor account: ${e.message}',
        }, danger: true);
      }
    } catch (e) {
      if (mounted) {
        pixelToast(context, 'could not anchor account: $e', danger: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final auth = context.watch<AuthService>();
    final uid = auth.currentUid;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'profile'),
      body: uid == null
          ? Center(
              child: Text(
                'NOT SIGNED IN',
                style: text.labelLarge,
                textAlign: TextAlign.center,
              ),
            )
          : StreamBuilder(
              stream: context.read<UserService>().userStream(uid),
              builder: (context, snap) {
                final user = snap.data;
                final username = user?.username ?? '';

                return ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    const SizedBox(height: 28),
                    Center(
                      child: GestureDetector(
                        onTap: _settingAvatar ? null : _avatarMenu,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            AvatarView(
                              picture: _avatar,
                              fileId: _avatar?.id,
                              size: 80,
                              fallback: PixelIdenticon(
                                seed: uid,
                                mascot: _mascotPreview,
                                size: 80,
                              ),
                            ),
                            Positioned(
                              right: -6,
                              bottom: -6,
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                color: p.accent,
                                child: _settingAvatar
                                    ? const PixelLoader(size: 12)
                                    : PixelIcon(
                                        'camera',
                                        size: 12,
                                        color: p.onAccent,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Text(
                        username.isEmpty ? 'unclaimed' : '@$username',
                        style: text.displaySmall?.copyWith(color: p.accent),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Center(
                      child: Text(
                        user?.displayName ?? 'user',
                        style: text.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: StreamBuilder<ConnectCode?>(
                        stream: context.read<UserService>().myConnectCode(uid),
                        builder: (context, codeSnap) {
                          final code = codeSnap.data;
                          if (code == null) return const SizedBox.shrink();
                          return ConnectCodeCard(
                            code: code,
                            onRotate: _rotatePin,
                          );
                        },
                      ),
                    ),
                    if (auth.isAnonymous) ...[
                      const SizedBox(height: 22),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: PixelCard(
                          borderColor: p.warn,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  PixelIcon('warn', size: 12, color: p.warn),
                                  const SizedBox(width: 8),
                                  Text(
                                    'GHOST ACCOUNT',
                                    style: text.titleSmall?.copyWith(
                                      color: p.warn,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'There is no way to sign back in. Clear this '
                                'app and the account, its handle and every '
                                'conversation are gone for good.',
                                style: text.bodySmall,
                              ),
                              const SizedBox(height: 14),
                              PixelButton(
                                label: 'attach email + password',
                                kind: PixelButtonKind.ghost,
                                compact: true,
                                onPressed: _secureAccount,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const PixelSectionLabel('identity'),
                    SettingsRow(
                      label: 'handle',
                      value: username.isEmpty ? 'not set' : '@$username',
                      onTap: () => _changeUsername(username),
                    ),
                    SettingsRow(
                      label: 'display name',
                      value: user?.displayName ?? 'user',
                      onTap: () => _editName(user?.displayName ?? 'user'),
                    ),
                    SettingsRow(
                      label: 'about',
                      value: (user?.about.isEmpty ?? true) ? '—' : user!.about,
                      onTap: () => _editAbout(user?.about ?? ''),
                    ),
                    if (context.read<Spaces>().mode != BackendMode.selfHosted)
                      SettingsRow(
                        label: 'email',
                        value: (user?.email.isEmpty ?? true)
                            ? 'none — ghost account'
                            : user!.email,
                        onTap: auth.isAnonymous ? _secureAccount : null,
                      ),
                    const PixelSectionLabel('mascot'),
                    _MascotPicker(
                      uid: uid,
                      onChanged: (name) =>
                          setState(() => _mascotPreview = name),
                    ),
                    const SizedBox(height: 28),
                  ],
                );
              },
            ),
    );
  }
}

class _AnchorForm extends StatefulWidget {
  const _AnchorForm();

  @override
  State<_AnchorForm> createState() => _AnchorFormState();
}

class _AnchorFormState extends State<_AnchorForm> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(
      context,
    ).pop((email: _email.text.trim(), password: _password.text));
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Attach an email and password so you can sign back in on this or '
            'another device. Your handle and history stay as they are.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          PixelField(
            controller: _email,
            label: 'email',
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            validator: (v) =>
                RegExp(r'^[^@]+@[^@]+\.[^@]+').hasMatch(v?.trim() ?? '')
                ? null
                : 'Enter a valid email',
          ),
          const SizedBox(height: 14),
          PixelField(
            controller: _password,
            label: 'password',
            obscure: true,
            validator: (v) =>
                (v?.length ?? 0) >= 6 ? null : 'Minimum 6 characters',
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: PixelButton(
                  label: 'not now',
                  kind: PixelButtonKind.ghost,
                  compact: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PixelButton(
                  label: 'anchor',
                  compact: true,
                  onPressed: _submit,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MascotPicker extends StatefulWidget {
  const _MascotPicker({required this.uid, required this.onChanged});

  final String uid;
  final ValueChanged<String?> onChanged;

  @override
  State<_MascotPicker> createState() => _MascotPickerState();
}

class _MascotPickerState extends State<_MascotPicker> {
  String? _mascot;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    AppSettings.mascot().then((value) {
      if (mounted) {
        setState(() {
          _mascot = value;
          _loaded = true;
        });
      }
    });
  }

  Future<void> _select(String? name) async {
    setState(() => _mascot = name);
    await AppSettings.setMascot(name);
    widget.onChanged(name);
    if (!mounted) return;
    await context.read<AuthService>().publishDeviceIdentity();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    if (!_loaded) return const SizedBox(height: 120);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _MascotChoice(
                selected: _mascot == null,
                onTap: () => _select(null),
                child: PixelIdenticon(seed: widget.uid, size: 34),
              ),
              for (final name in Mascots.all)
                _MascotChoice(
                  selected: _mascot == name,
                  onTap: () => _select(name),
                  child: PixelIcon(
                    Mascots.sprite(name),
                    size: 32,
                    color: _mascot == name ? p.accent : p.ink,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            _mascot == null
                ? 'generated from your account — unique, but not memorable'
                : 'contacts see this too',
            style: text.bodySmall,
          ),
        ),
      ],
    );
  }
}

class _MascotChoice extends StatelessWidget {
  const _MascotChoice({
    required this.child,
    required this.selected,
    required this.onTap,
  });

  final Widget child;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          border: Border.all(
            color: selected ? p.accent : p.border,
            width: selected ? AppTheme.frame : AppTheme.hair,
          ),
        ),
        child: child,
      ),
    );
  }
}
