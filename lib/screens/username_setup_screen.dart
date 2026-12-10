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

import '../services/auth_service.dart';
import '../services/user_service.dart';
import '../utils/helpers.dart';
import '../utils/theme.dart';
import '../widgets/connect_code_card.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';

class UsernameSetupScreen extends StatefulWidget {
  const UsernameSetupScreen({super.key});

  @override
  State<UsernameSetupScreen> createState() => _UsernameSetupScreenState();
}

class _UsernameSetupScreenState extends State<UsernameSetupScreen> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _claim() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final auth = context.read<AuthService>();
      final uid = auth.currentUid!;
      final users = context.read<UserService>();
      final code = await users.claimUsername(
        uid: uid,
        rawUsername: _controller.text,
      );
      if (auth.isAnonymous) {
        await auth.updateDisplayName(code.username);
      }
      if (!mounted) return;
      await pixelDialog<void>(
        context,
        title: 'node registered',
        dismissible: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConnectCodeCard(code: code, revealed: true),
            const SizedBox(height: 14),
            Text(
              'This is the only way anyone reaches you. It lives in Profile.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          PixelButton(
            label: 'understood',
            compact: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    } on UsernameTakenException catch (e) {
      _showError('@${e.username} is already claimed — pick another');
    } catch (e) {
      _showError('Could not claim handle: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    pixelToast(context, message, danger: true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: pixelAppBar(
        context,
        title: 'claim handle',
        actions: [
          PixelIconButton(
            icon: 'power',
            tooltip: 'Sign out',
            color: context.pal.danger,
            onTap: () => context.read<AuthService>().signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                Center(
                  child: PixelIcon('mask', size: 64, color: context.pal.accent),
                ),
                const SizedBox(height: 22),
                Center(
                  child: Text(
                    'PICK YOUR HANDLE',
                    style: text.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'People reach you with a handle plus a 6-digit PIN, which we '
                  'generate for you.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
                const SizedBox(height: 30),
                PixelField(
                  controller: _controller,
                  label: 'handle',
                  prefixText: '@',
                  helper: 'lowercase letters, numbers and _',
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  validator: (v) => Username.validate(v ?? ''),
                  onSubmitted: (_) => _claim(),
                ),
                const SizedBox(height: 24),
                PixelButton(
                  label: 'claim handle',
                  busy: _saving,
                  onPressed: _saving ? null : _claim,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
