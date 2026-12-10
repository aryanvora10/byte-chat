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

import 'sticker_art.dart';

/// One sticker from the built-in pack.
class Sticker {
  const Sticker({
    required this.name,
    required this.label,
    required this.frames,
  });

  /// What goes over the wire. Nothing else about a sticker ever does.
  final String name;

  /// Shown in the picker, and sent as the message text so that a build
  /// without this sticker — older, or not yet updated — still shows something.
  final String label;

  /// 24x24 grids of palette roles; see tool/gen_stickers.py.
  final List<List<String>> frames;

  bool get animated => frames.length > 1;
}

class Stickers {
  Stickers._();

  static const int grid = 24;

  /// Slow on purpose: two or three frames a second is how pixel art moves,
  /// and anything faster in a list of messages is just noise.
  static const Duration frameTime = Duration(milliseconds: 420);

  static final List<Sticker> all = [
    for (final MapEntry(key: name, value: (label, frames))
        in stickerArt.entries)
      Sticker(name: name, label: label, frames: frames),
  ];

  static final Map<String, Sticker> _byName = {
    for (final sticker in all) sticker.name: sticker,
  };

  static Sticker? byName(String? name) => name == null ? null : _byName[name];

  static bool isValid(String? name) => byName(name) != null;

  /// The text sent alongside a sticker, and shown wherever a sticker cannot
  /// be drawn: notifications, older builds, the chat list.
  static String fallbackText(Sticker sticker) => '[sticker] ${sticker.label}';
}
