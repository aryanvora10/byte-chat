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

import '../services/crypto_service.dart';
import '../services/user_service.dart';
import '../utils/connect_link.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_kit.dart';
import '../widgets/pixel/pixel_qr.dart';

/// Your connect code as a QR, for someone in the same room to scan.
class MyQrScreen extends StatelessWidget {
  const MyQrScreen({super.key, required this.code});

  final ConnectCode code;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;

    return Scaffold(
      appBar: pixelAppBar(context, title: 'my code'),
      body: SafeArea(
        child: FutureBuilder<String>(
          future: context.read<CryptoService>().publicKey(),
          builder: (context, snap) {
            final key = snap.data;
            if (key == null) {
              return const Center(child: PixelStatusLine('reading your key'));
            }
            final link = ConnectLink(
              username: code.username,
              pin: code.pin,
              publicKey: key,
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
              child: Column(
                children: [
                  PixelQr(
                    data: link.encode(),
                    size: (width - 48).clamp(160.0, 340.0),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '@${code.username}',
                    style: text.displaySmall?.copyWith(color: p.accent),
                  ),
                  const SizedBox(height: 22),
                  PixelCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('SCANNED IN PERSON', style: text.titleSmall),
                        const SizedBox(height: 6),
                        Text(
                          'Connects them to you and verifies your key in one '
                          'go — the key in this code came from your phone, '
                          'not from a server.',
                          style: text.bodySmall,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'TREAT IT LIKE YOUR PIN',
                          style: text.titleSmall?.copyWith(color: p.warn),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Anyone who scans it, or a photo of it, can message '
                          'you. Getting a new PIN in your profile makes every '
                          'old copy of this code useless.',
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
