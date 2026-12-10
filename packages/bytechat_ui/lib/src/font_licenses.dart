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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Puts each bundled font's licence on the app's licence page, as the SIL
/// Open Font License asks: the licence travels with the font.
class FontLicenses {
  FontLicenses._();

  static const Map<String, String> _files = {
    'JetBrains Mono': 'JetBrainsMono-OFL.txt',
    'IBM Plex Mono': 'IBMPlexMono-OFL.txt',
    'Atkinson Hyperlegible Mono': 'AtkinsonHyperlegibleMono-OFL.txt',
    'Space Grotesk': 'SpaceGrotesk-OFL.txt',
    'Martian Mono': 'MartianMono-OFL.txt',
    'Oxanium': 'Oxanium-OFL.txt',
    'Chakra Petch': 'ChakraPetch-OFL.txt',
    'Space Mono': 'SpaceMono-OFL.txt',
    'Commit Mono': 'CommitMono-OFL.txt',
    'Departure Mono': 'DepartureMono-OFL.txt',
    'VT323': 'VT323-OFL.txt',
    'Share Tech Mono': 'ShareTechMono-OFL.txt',
    'Silkscreen': 'Silkscreen-OFL.txt',
    'Pixelify Sans': 'PixelifySans-OFL.txt',
  };

  static void register() {
    LicenseRegistry.addLicense(() async* {
      for (final MapEntry(key: name, value: file) in _files.entries) {
        try {
          final text = await rootBundle.loadString(
            'packages/bytechat_ui/assets/fonts/licenses/$file',
          );
          yield LicenseEntryWithLineBreaks([name], text);
        } catch (_) {
          // Missing from this build; the credits screen still names it.
        }
      }
      yield const LicenseEntryWithLineBreaks(
        ['Hero Patterns (circuit board, topography)'],
        'Hero Patterns by Steve Schoger — heropatterns.com\n\n'
        'Licensed under the Creative Commons Attribution 4.0 International '
        'License (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/',
      );
    });
  }
}
