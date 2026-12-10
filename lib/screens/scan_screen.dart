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
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../utils/connect_link.dart';
import '../utils/theme.dart';
import '../widgets/pixel/pixel_kit.dart';

/// Points the camera at someone's code. Pops with the [ConnectLink] read.
///
/// The decoding happens on the phone; no frame leaves it.
class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    this.read = ConnectLink.parse,
    this.title = 'scan code',
    this.prompt = 'point at the code on their profile',
  });

  /// Turns a scanned string into what the caller wants, or null if it is
  /// not that kind of code. Contact codes by default.
  final Object? Function(String? raw) read;
  final String title;
  final String prompt;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );

  bool _done = false;
  String? _hint;
  Timer? _hintTimer;

  @override
  void dispose() {
    _hintTimer?.cancel();
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final link = widget.read(barcode.rawValue);
      if (link != null) {
        _done = true;
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(link);
        return;
      }
    }
    // A QR code, but someone else's kind: a URL, a Wi-Fi password. Say so
    // rather than sit there looking as if nothing was seen.
    _hintTimer?.cancel();
    setState(() => _hint = 'that is not a ByteChat code');
    _hintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final side = MediaQuery.sizeOf(context).width * 0.7;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: pixelAppBar(context, title: widget.title),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Camera access is off for ByteChat. Turn it on in '
                            'Android settings to scan, or type the handle and '
                            'PIN instead.'
                      : 'The camera could not start.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                border: Border.all(color: p.accent, width: AppTheme.frame),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Container(
              padding: const EdgeInsets.all(12),
              color: p.background.withValues(alpha: 0.85),
              child: Text(
                _hint ?? widget.prompt,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(
                  color: _hint == null ? p.ink : p.warn,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
