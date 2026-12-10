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
import '../utils/helpers.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_dialogs.dart';
import '../widgets/pixel/pixel_kit.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  int _mode = 0;
  bool _loading = false;
  bool _obscure = true;

  bool get _isLogin => _mode == 0;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      final auth = context.read<AuthService>();
      if (_isLogin) {
        await auth.signIn(email: _email.text, password: _password.text);
      } else {
        await auth.signUp(
          email: _email.text,
          password: _password.text,
          displayName: _name.text,
          username: _username.text,
        );
      }
    } catch (e) {
      if (mounted) pixelToast(context, _friendly(e.toString()), danger: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _continueAsGuest() async {
    setState(() => _loading = true);
    try {
      await context.read<AuthService>().signInAnonymously();
    } catch (e) {
      if (mounted) pixelToast(context, _friendly(e.toString()), danger: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _resetPassword() {
    if (_email.text.trim().isEmpty) {
      pixelToast(context, 'enter your email above first', danger: true);
      return;
    }
    context.read<AuthService>().sendPasswordReset(_email.text);
    pixelToast(context, 'password reset email sent');
  }

  String _friendly(String msg) {
    if (msg.contains(']')) return msg.split(']').last.trim();
    return msg;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: PixelIcon('mask', size: 64, color: p.accent)),
                    const SizedBox(height: 22),
                    Center(
                      child: Text(
                        'BYTECHAT',
                        style: text.displayMedium,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        'no directory. no server copies.',
                        style: text.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 32),
                    PixelSegment(
                      options: const ['sign in', 'sign up'],
                      index: _mode,
                      onChanged: (i) => setState(() => _mode = i),
                    ),
                    const SizedBox(height: 22),
                    if (!_isLogin) ...[
                      PixelField(
                        controller: _name,
                        label: 'display name',
                        hint: 'what peers see',
                        textCapitalization: TextCapitalization.words,
                        autocorrect: true,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Enter a display name';
                          }
                          if (v.trim().length < 2) return 'Name too short';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      PixelField(
                        controller: _username,
                        label: 'handle',
                        prefixText: '@',
                        helper: 'lowercase, numbers and _',
                        validator: (v) => Username.validate(v ?? ''),
                      ),
                      const SizedBox(height: 16),
                    ],
                    PixelField(
                      controller: _email,
                      label: 'email',
                      keyboardType: TextInputType.emailAddress,
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Enter your email';
                        }
                        if (!RegExp(
                          r'^[^@]+@[^@]+\.[^@]+',
                        ).hasMatch(v.trim())) {
                          return 'Enter a valid email';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    PixelField(
                      controller: _password,
                      label: 'password',
                      obscure: _obscure,
                      validator: (v) {
                        if (v == null || v.isEmpty) {
                          return 'Enter your password';
                        }
                        if (v.length < 6) return 'Minimum 6 characters';
                        return null;
                      },
                      suffix: PixelIconButton(
                        icon: _obscure ? 'eye' : 'eye_off',
                        color: p.inkDim,
                        onTap: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                    const SizedBox(height: 28),
                    PixelButton(
                      label: _isLogin ? 'authenticate' : 'create account',
                      busy: _loading,
                      onPressed: _loading ? null : _submit,
                    ),
                    const SizedBox(height: 14),
                    if (_isLogin)
                      Center(
                        child: GestureDetector(
                          onTap: _loading ? null : _resetPassword,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              'FORGOT PASSWORD',
                              style: text.labelMedium?.copyWith(
                                color: p.inkDim,
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    PixelButton(
                      label: 'enter as a ghost',
                      kind: PixelButtonKind.ghost,
                      onPressed: _loading ? null : _continueAsGuest,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'A ghost account lives only on this phone.',
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
