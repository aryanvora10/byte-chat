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

import 'dart:convert';

import 'package:bytechat/models/attachment.dart';
import 'package:bytechat/models/message.dart';
import 'package:bytechat/utils/stickers.dart';
import 'package:bytechat/utils/theme.dart';
import 'package:bytechat/widgets/pixel/pixel_sticker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the sticker pack', () {
    test('every frame is a full 24x24 grid of known roles', () {
      const roles = {'.', 'a', 'b', 'i', 'd', 'r', 'y', 'g', 'w', 'n'};
      for (final sticker in Stickers.all) {
        expect(sticker.frames, isNotEmpty, reason: sticker.name);
        for (final frame in sticker.frames) {
          expect(frame, hasLength(Stickers.grid), reason: sticker.name);
          for (final row in frame) {
            expect(row, hasLength(Stickers.grid), reason: sticker.name);
            expect(row.split('').toSet().difference(roles), isEmpty);
          }
        }
      }
    });

    test('names are unique and safe to send', () {
      final names = Stickers.all.map((s) => s.name).toList();
      expect(names.toSet(), hasLength(names.length));
      for (final name in names) {
        expect(name, matches(RegExp(r'^[a-z0-9]+$')));
      }
    });

    test('the first frame is never blank', () {
      // It is what shows with animations off, and in the drawer.
      for (final sticker in Stickers.all) {
        expect(
          sticker.frames.first.join().replaceAll('.', ''),
          isNotEmpty,
          reason: sticker.name,
        );
      }
    });
  });

  group('stickers on the wire', () {
    Map<String, dynamic> wire(String? sticker) => {
      't': 'msg',
      'id': 'm1',
      'body': '[sticker] love',
      'sentAt': 1786728294201,
      'sticker': ?sticker,
    };

    test('a known sticker arrives as a sticker', () {
      final m = LocalMessage.fromWire(wire('heart'), 'alice');
      expect(m.sticker, 'heart');
    });

    test('an unknown one falls back to its text', () {
      // A newer build's sticker, or something made up: shown as words.
      final m = LocalMessage.fromWire(wire('not-a-sticker'), 'alice');
      expect(m.sticker, isNull);
      expect(m.body, '[sticker] love');
    });

    test('a sticker is sent by name only', () {
      final m = LocalMessage(
        id: 'm1',
        peerUid: 'alice',
        body: '[sticker] love',
        sentAt: DateTime(2026),
        outgoing: true,
        sticker: 'heart',
      );
      final sent = m.toWire();
      expect(sent['sticker'], 'heart');
      // Small enough to go over radio, which is the point of them.
      expect(utf8.encode(jsonEncode(sent)).length, lessThan(160));
    });
  });

  group('attachment descriptions from a peer', () {
    final key = base64Encode(List.filled(32, 9));
    Map<String, dynamic> att({
      String mime = 'image/jpeg',
      int size = 30000,
      String? k,
      String? thumb,
    }) => {'mime': mime, 'size': size, 'key': k ?? key, 'thumb': ?thumb};

    test('a sound one is accepted, and its chunk count follows its size', () {
      final a = Attachment.tryParse(att())!;
      expect(a.chunks, (30000 / Attachment.chunkSize).ceil());
    });

    test('arrives the same whether as a map or as stored JSON', () {
      expect(Attachment.tryParse(jsonEncode(att()))?.size, 30000);
    });

    test('a type that is not a picture is refused', () {
      expect(Attachment.tryParse(att(mime: 'application/pdf')), isNull);
      expect(Attachment.tryParse(att(mime: 'image/svg+xml')), isNull);
    });

    test('a size that would fill the phone is refused', () {
      expect(Attachment.tryParse(att(size: Attachment.maxSize + 1)), isNull);
      expect(Attachment.tryParse(att(size: 0)), isNull);
      expect(Attachment.tryParse(att(size: -5)), isNull);
    });

    test('a key that is not 32 bytes is refused', () {
      expect(Attachment.tryParse(att(k: base64Encode([1, 2, 3]))), isNull);
      expect(Attachment.tryParse(att(k: 'not base64!')), isNull);
    });

    test('an oversized preview is dropped, not the picture', () {
      final a = Attachment.tryParse(att(thumb: 'A' * 10000))!;
      expect(a.thumb, isNull);
    });
  });

  group('drawing', () {
    for (final skin in UiStyles.all) {
      testWidgets('every sticker draws in ${skin.id.name}', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Look(style: skin)),
            home: Wrap(
              children: [
                for (final sticker in Stickers.all)
                  PixelSticker(name: sticker.name, size: 48),
              ],
            ),
          ),
        );
        await tester.pump(Stickers.frameTime * 3);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
