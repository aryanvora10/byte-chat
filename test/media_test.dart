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
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:bytechat/models/attachment.dart';
import 'package:bytechat/services/media/media_cipher.dart';
import 'package:bytechat/services/media/media_prep.dart';
import 'package:bytechat/services/media/media_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The picture format and the store, end to end between two "phones".
///
/// The sender encrypts once and serves its stored chunks as they are; the
/// receiver checks each one and stores it unchanged. These tests move real
/// chunks between two stores and then try what a hostile peer would.
void main() {
  late Directory root;
  late MediaStore sender;
  late MediaStore receiver;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('bytechat_media');
    sender = MediaStore.at(await Directory('${root.path}/a').create());
    receiver = MediaStore.at(await Directory('${root.path}/b').create());
  });
  tearDown(() => root.delete(recursive: true));

  Uint8List picture(int size, {int seed = 1}) {
    final random = Random(seed);
    return Uint8List.fromList(List.generate(size, (_) => random.nextInt(256)));
  }

  const id = '0f2c1a94-7b3d-4c8e-9a10-5d2e8f4b6c31';
  const other = '9a8b7c6d-1111-2222-3333-444455556666';

  Future<Attachment> keep(MediaStore store, String id, Uint8List plain) async {
    final key = await store.keepOwn(id, plain);
    return Attachment(mime: 'image/jpeg', size: plain.length, key: key);
  }

  Future<void> deliver(
    Attachment att, {
    String from = id,
    String to = id,
  }) async {
    for (var i = 0; i < att.chunks; i++) {
      final chunk = await sender.readChunk(from, att, i);
      expect(await receiver.addChunk(to, att, i, chunk!), isTrue);
    }
  }

  test('a picture crosses intact, chunk by chunk', () async {
    // Not a multiple of the chunk size, so the short last chunk is covered.
    final plain = picture(Attachment.chunkSize * 3 + 1234);
    final att = await keep(sender, id, plain);
    expect(att.chunks, 4);
    await deliver(att);
    expect(await receiver.load(id, att), plain);
  });

  test('nothing on disk is the picture in the clear', () async {
    final plain = picture(5000);
    await keep(sender, id, plain);
    final stored = await File('${root.path}/a/$id').readAsBytes();
    // Any 32-byte run of the original would show up if it were stored raw.
    final probe = plain.sublist(100, 132);
    var found = false;
    for (var i = 0; i + probe.length <= stored.length && !found; i++) {
      found = _same(stored, i, probe);
    }
    expect(found, isFalse);
  });

  test('a chunk out of turn is refused', () async {
    final att = await keep(sender, id, picture(Attachment.chunkSize * 3));
    final second = await sender.readChunk(id, att, 1);
    expect(await receiver.addChunk(id, att, 1, second!), isFalse);
  });

  test('a tampered chunk is refused', () async {
    final att = await keep(sender, id, picture(Attachment.chunkSize * 2));
    final chunk = (await sender.readChunk(id, att, 0))!;
    chunk[10] ^= 0x01;
    expect(await receiver.addChunk(id, att, 0, chunk), isFalse);
  });

  test('a chunk passed off as a different position is refused', () async {
    // Same picture, same key: only the index binding stops this.
    final att = await keep(sender, id, picture(Attachment.chunkSize * 3));
    final first = await sender.readChunk(id, att, 0);
    expect(await receiver.addChunk(id, att, 0, first!), isTrue);
    expect(await receiver.addChunk(id, att, 1, first), isFalse);
  });

  test('a chunk from another picture under the same key is refused', () async {
    // The id is bound into every chunk, so a key reused by a buggy or
    // hostile sender still cannot splice one picture into another.
    final plain = picture(Attachment.chunkSize, seed: 2);
    final key = MediaCipher.newKey();
    final foreign = await MediaCipher.encrypt(
      id: other,
      key: key,
      plain: plain,
    );
    final att = Attachment(mime: 'image/jpeg', size: plain.length, key: key);
    expect(await receiver.addChunk(id, att, 0, foreign.first), isFalse);
  });

  test('a cut-short final chunk is refused', () async {
    final att = await keep(sender, id, picture(Attachment.chunkSize + 500));
    final last = (await sender.readChunk(id, att, 1))!;
    final short = Uint8List.sublistView(last, 0, last.length - 1);
    await receiver.addChunk(id, att, 0, (await sender.readChunk(id, att, 0))!);
    expect(await receiver.addChunk(id, att, 1, short), isFalse);
    expect(await receiver.load(id, att), isNull);
  });

  test(
    'a sender cannot make a chunk a different length than declared',
    () async {
      // Authentic — encrypted under the real key — but 400 bytes where the
      // description promised 500. Only the length check stops this one; the
      // tag is genuine. Accepted, it would leave a file that never decrypts.
      final key = MediaCipher.newKey();
      final att = Attachment(
        mime: 'image/jpeg',
        size: Attachment.chunkSize + 500,
        key: key,
      );
      final honest = await MediaCipher.encrypt(
        id: id,
        key: key,
        plain: picture(Attachment.chunkSize + 400),
      );
      expect(await receiver.addChunk(id, att, 0, honest[0]), isTrue);
      expect(await receiver.addChunk(id, att, 1, honest[1]), isFalse);
    },
  );

  test('the wrong key opens nothing', () async {
    final att = await keep(sender, id, picture(4000));
    final stolen = Attachment(
      mime: att.mime,
      size: att.size,
      key: MediaCipher.newKey(),
    );
    final chunk = await sender.readChunk(id, att, 0);
    expect(await receiver.addChunk(id, stolen, 0, chunk!), isFalse);
  });

  test(
    'a transfer resumes where it was recorded, discarding the excess',
    () async {
      final plain = picture(Attachment.chunkSize * 4);
      final att = await keep(sender, id, plain);
      for (var i = 0; i < 3; i++) {
        await receiver.addChunk(
          id,
          att,
          i,
          (await sender.readChunk(id, att, i))!,
        );
      }
      // The app died after writing chunk 2 but before recording it.
      expect(await receiver.resumeFrom(id, 2), 2);
      for (var i = 2; i < att.chunks; i++) {
        expect(
          await receiver.addChunk(
            id,
            att,
            i,
            (await sender.readChunk(id, att, i))!,
          ),
          isTrue,
        );
      }
      expect(await receiver.load(id, att), plain);
    },
  );

  test('ids that are not ids never become paths', () async {
    final att = Attachment(
      mime: 'image/jpeg',
      size: 10,
      key: MediaCipher.newKey(),
    );
    expect(
      await receiver.addChunk('../../escape', att, 0, Uint8List(26)),
      isFalse,
    );
    expect(await sender.readChunk('../../etc/passwd', att, 0), isNull);
  });

  test('a sweep removes orphans and keeps what is still owned', () async {
    await keep(sender, id, picture(3000));
    await keep(sender, other, picture(3000, seed: 3));
    final old = DateTime.now().subtract(const Duration(hours: 1));
    for (final name in [id, other]) {
      await File('${root.path}/a/$name').setLastModified(old);
    }
    await sender.sweep({id});
    expect(await File('${root.path}/a/$id').exists(), isTrue);
    expect(await File('${root.path}/a/$other').exists(), isFalse);
  });

  test('a sweep spares a picture written moments ago', () async {
    // Encrypted to disk, its message not yet in the database.
    await keep(sender, other, picture(3000));
    await sender.sweep(const {});
    expect(await File('${root.path}/a/$other').exists(), isTrue);
  });

  group('profile pictures', () {
    final key = base64Encode(List.filled(32, 7));
    Map<String, dynamic> ref(String id, {int size = 4000}) => {
      'id': id,
      'mime': 'image/jpeg',
      'size': size,
      'key': key,
    };

    test('a sound description is accepted', () {
      final a = AvatarRef.tryParse(ref('pic-0f2c1a94-7b3d-4c8e'))!;
      expect(a.picture.size, 4000);
    });

    test('an id that could escape its folder is refused', () {
      expect(AvatarRef.tryParse(ref('../../evil')), isNull);
      expect(AvatarRef.tryParse(ref('a/b/c/d/e')), isNull);
      expect(AvatarRef.tryParse(ref('short')), isNull);
    });

    test('a picture too large to fetch from everyone is refused', () {
      expect(
        AvatarRef.tryParse(ref('pic-12345678', size: AvatarRef.maxSize + 1)),
        isNull,
      );
    });

    test('two contacts using the same id do not share a file', () {
      final alice = AvatarRef.localId(
        'aliceUid0123456789abcdefghij',
        'pic-same-id',
      );
      final bob = AvatarRef.localId(
        'bobUid0123456789abcdefghijkl',
        'pic-same-id',
      );
      expect(alice, isNot(bob));
    });

    test(
      'a contact\'s picture is filed under their name, opened under its own',
      () async {
        // The sender seals under the picture's id; the receiver files it under
        // the contact. Both have to hold for it to open.
        const pictureId = 'pic-0f2c1a94-7b3d-4c8e-9a10';
        final plain = picture(Attachment.chunkSize + 300, seed: 9);
        final key = await sender.keepOwn(pictureId, plain);
        final att = Attachment(
          mime: 'image/jpeg',
          size: plain.length,
          key: key,
        );
        final local = AvatarRef.localId(
          'aliceUid0123456789abcdefghij',
          pictureId,
        );
        for (var i = 0; i < att.chunks; i++) {
          final chunk = await sender.readChunk(pictureId, att, i);
          expect(
            await receiver.addChunk(local, att, i, chunk!, cipherId: pictureId),
            isTrue,
          );
        }
        expect(await receiver.load(local, att, cipherId: pictureId), plain);
        // Under the wrong id the seal does not open: a picture cannot be
        // passed off as belonging to someone else's slot. Checked from a
        // fresh store over the same folder, since the first one remembers
        // what it has already verified.
        final cold = MediaStore.at(Directory('${root.path}/b'));
        expect(await cold.load(local, att), isNull);
        expect(await cold.load(local, att, cipherId: pictureId), plain);
      },
    );
  });

  group('telling a keyboard sticker from a GIF', () {
    Uint8List canvas(int w, int h, {required bool clearEdge, int inset = 4}) {
      final rgba = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final inside =
              x >= inset && y >= inset && x < w - inset && y < h - inset;
          final i = (y * w + x) * 4;
          rgba[i] = 200;
          rgba[i + 3] = (clearEdge && !inside) ? 0 : 255;
        }
      }
      return rgba;
    }

    test('a cut-out on a clear background is a sticker', () {
      expect(
        MediaPrep.borderIsClear(canvas(48, 48, clearEdge: true), 48, 48),
        isTrue,
      );
    });

    test('an opaque rectangle is a GIF, not a sticker', () {
      expect(
        MediaPrep.borderIsClear(canvas(48, 48, clearEdge: false), 48, 48),
        isFalse,
      );
    });

    test('a sticker whose art touches the edge in places still counts', () {
      // Clear border, but a third of the top edge painted over.
      final rgba = canvas(48, 48, clearEdge: true);
      for (var x = 0; x < 16; x++) {
        rgba[x * 4 + 3] = 255;
      }
      expect(MediaPrep.borderIsClear(rgba, 48, 48), isTrue);
    });

    test('a sticker never arrives as a JPEG', () {
      // JPEG cannot be transparent: such a "sticker" is a photo with a box.
      final key = base64Encode(List.filled(32, 9));
      Attachment? parse(String mime) => Attachment.tryParse({
        'mime': mime,
        'size': 1000,
        'key': key,
        'sticker': true,
      });
      expect(parse('image/webp')!.sticker, isTrue);
      expect(parse('image/png')!.sticker, isTrue);
      expect(parse('image/gif')!.sticker, isTrue);
      expect(parse('image/jpeg')!.sticker, isFalse);
    });
  });

  group('recognising what a file really is', () {
    Uint8List bytes(List<int> head) =>
        Uint8List.fromList([...head, ...List.filled(16, 0)]);

    test('by its first bytes, not its name', () {
      expect(MediaPrep.sniff(bytes([0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
      expect(MediaPrep.sniff(bytes([0x89, 0x50, 0x4E, 0x47])), 'image/png');
      expect(MediaPrep.sniff(bytes('GIF89a'.codeUnits)), 'image/gif');
      expect(
        MediaPrep.sniff(
          bytes([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits]),
        ),
        'image/webp',
      );
    });

    test('a RIFF file that is not WebP is not a picture', () {
      // WAV audio starts RIFF too.
      expect(
        MediaPrep.sniff(
          bytes([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits]),
        ),
        isNull,
      );
      expect(MediaPrep.sniff(bytes('%PDF-1.7'.codeUnits)), isNull);
    });
  });
}

bool _same(Uint8List haystack, int at, List<int> needle) {
  for (var j = 0; j < needle.length; j++) {
    if (haystack[at + j] != needle[j]) return false;
  }
  return true;
}
