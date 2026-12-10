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

import '../../services/spaces/spaces.dart';
import '../../services/backend/backend.dart';
import '../../utils/theme.dart';
import '../../widgets/pixel/pixel_kit.dart';

/// The first thing a new install asks: whose server to use.
class ModeChoiceScreen extends StatefulWidget {
  const ModeChoiceScreen({super.key});

  @override
  State<ModeChoiceScreen> createState() => _ModeChoiceScreenState();
}

class _ModeChoiceScreenState extends State<ModeChoiceScreen> {
  BackendMode? _busy;

  Future<void> _choose(BackendMode mode) async {
    setState(() => _busy = mode);
    try {
      await context.read<Spaces>().add(mode);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('BYTECHAT', style: text.displayLarge),
                  const SizedBox(height: 8),
                  Text(
                    'Messages go phone to phone, encrypted end to end, '
                    'whichever you choose. This decides who runs the server '
                    'that introduces phones to each other and holds sealed '
                    'mail for people who are away.',
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  _Option(
                    title: 'your own server',
                    icon: 'power',
                    body:
                        'Run ByteChat Server on a computer (or a spare '
                        'phone) and connect through it. Nothing goes through '
                        'Firebase or anyone else — not accounts, not '
                        'notifications. Everyone you talk to joins the same '
                        'server.',
                    action: 'set up',
                    busy: _busy == BackendMode.selfHosted,
                    onTap: _busy == null
                        ? () => _choose(BackendMode.selfHosted)
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _Option(
                    title: 'ByteChat cloud',
                    icon: 'signal',
                    body:
                        'Sign in with an email address. Accounts, presence '
                        'and push notifications run on ByteChat\'s Firebase '
                        'project. Messages still never pass through it.',
                    action: 'continue',
                    ghost: true,
                    busy: _busy == BackendMode.cloud,
                    onTap: _busy == null
                        ? () => _choose(BackendMode.cloud)
                        : null,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'You can change this later in Settings → Connectivity.',
                    style: text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.title,
    required this.icon,
    required this.body,
    required this.action,
    required this.onTap,
    this.ghost = false,
    this.busy = false,
  });

  final String title;
  final String icon;
  final String body;
  final String action;
  final VoidCallback? onTap;
  final bool ghost;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    return PixelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PixelIcon(icon, size: 16, color: p.accent),
              const SizedBox(width: 10),
              Text(title.toUpperCase(), style: text.labelLarge),
            ],
          ),
          const SizedBox(height: 10),
          Text(body, style: text.bodyMedium),
          const SizedBox(height: 16),
          PixelButton(
            label: action,
            busy: busy,
            kind: ghost ? PixelButtonKind.ghost : PixelButtonKind.primary,
            onPressed: onTap,
          ),
        ],
      ),
    );
  }
}
