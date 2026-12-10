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

import '../screens/my_qr_screen.dart';
import '../services/user_service.dart';
import '../utils/theme.dart';
import 'pixel/pixel_dialogs.dart';
import 'pixel/pixel_kit.dart';

class ConnectCodeCard extends StatefulWidget {
  const ConnectCodeCard({
    super.key,
    required this.code,
    this.onRotate,
    this.revealed = false,
  });

  final ConnectCode code;

  final VoidCallback? onRotate;

  final bool revealed;

  @override
  State<ConnectCodeCard> createState() => _ConnectCodeCardState();
}

class _ConnectCodeCardState extends State<ConnectCodeCard> {
  late bool _revealed = widget.revealed;

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(text: '@${widget.code.username} ${widget.code.pin}'),
    );
    if (!mounted) return;
    pixelToast(context, 'connect code copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;

    return PixelCard(
      borderColor: p.accent,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PixelIcon('lock', size: 12, color: p.accent),
              const SizedBox(width: 8),
              Text(
                'CONNECT CODE',
                style: text.titleSmall?.copyWith(color: p.accent),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('@${widget.code.username}', style: text.displaySmall),
          const SizedBox(height: 12),
          Row(
            children: [
              _Pin(pin: widget.code.pin, revealed: _revealed),
              const Spacer(),
              PixelIconButton(
                icon: _revealed ? 'eye_off' : 'eye',
                color: p.inkDim,
                tooltip: _revealed ? 'Hide' : 'Reveal',
                onTap: () => setState(() => _revealed = !_revealed),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Both halves are required — a handle alone resolves to nothing.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 16),
          PixelButton(
            label: 'show as qr code',
            icon: 'qr',
            compact: true,
            onPressed: () => Navigator.of(context).push(
              PixelPageRoute(builder: (_) => MyQrScreen(code: widget.code)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: PixelButton(
                  label: 'copy',
                  icon: 'copy',
                  compact: true,
                  onPressed: _copy,
                ),
              ),
              if (widget.onRotate != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: PixelButton(
                    label: 'new pin',
                    icon: 'refresh',
                    kind: PixelButtonKind.ghost,
                    compact: true,
                    onPressed: widget.onRotate,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({required this.pin, required this.revealed});

  final String pin;
  final bool revealed;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (revealed) {
      return Text(
        pin,
        style: Theme.of(
          context,
        ).textTheme.displayMedium?.copyWith(letterSpacing: 4, color: p.accent),
      );
    }
    return Row(
      children: [
        for (var i = 0; i < pin.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Container(width: 14, height: 18, color: p.border),
        ],
      ],
    );
  }
}
