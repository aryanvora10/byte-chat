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
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../models/attachment.dart';

/// Encrypts a picture as a run of independently verifiable chunks.
///
/// One encryption serves both ends of the journey. The sender keeps the
/// encrypted chunks as its copy on disk and serves them as they are, and
/// the receiver checks each one as it lands and stores it unchanged. So the
/// picture is never written anywhere in the clear, and the only key that
/// opens it lives inside the encrypted database — delete the message and the
/// file on disk is noise, swept away or not.
///
/// AES-256-GCM, a fresh random key per picture. Each chunk's nonce is its
/// index, which a per-picture key keeps from ever repeating, and each chunk
/// is bound to its message, its position and the total count, so chunks
/// cannot be reordered, swapped between pictures, or the tail cut off.
class MediaCipher {
  MediaCipher._();

  static final _aes = AesGcm.with256bits();
  static const int macLength = 16;

  /// Bytes on disk per full chunk.
  static const int stride = Attachment.chunkSize + macLength;

  static String newKey() {
    final random = Random.secure();
    return base64Encode(List.generate(32, (_) => random.nextInt(256)));
  }

  static List<int> _nonce(int index) => [
    0, 0, 0, 0, 0, 0, 0, 0, //
    (index >> 24) & 0xFF,
    (index >> 16) & 0xFF,
    (index >> 8) & 0xFF,
    index & 0xFF,
  ];

  static List<int> _aad(String id, int index, int count) =>
      utf8.encode('bytechat/media/v1|$id|$index|$count');

  static int chunkCount(int size) =>
      (size + Attachment.chunkSize - 1) ~/ Attachment.chunkSize;

  /// Every chunk, each `ciphertext ‖ mac`, ready to write or send.
  static Future<List<Uint8List>> encrypt({
    required String id,
    required String key,
    required Uint8List plain,
  }) async {
    final secret = SecretKey(base64Decode(key));
    final count = chunkCount(plain.length);
    final out = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * Attachment.chunkSize;
      final end = min(start + Attachment.chunkSize, plain.length);
      final box = await _aes.encrypt(
        plain.sublist(start, end),
        secretKey: secret,
        nonce: _nonce(i),
        aad: _aad(id, i, count),
      );
      out.add(Uint8List.fromList([...box.cipherText, ...box.mac.bytes]));
    }
    return out;
  }

  /// One chunk's plaintext, or null if it is not chunk [index] of this
  /// picture exactly as its sender encrypted it.
  static Future<Uint8List?> decryptChunk({
    required String id,
    required String key,
    required int index,
    required int count,
    required List<int> chunk,
  }) async {
    if (chunk.length <= macLength || chunk.length > stride) return null;
    try {
      final clear = await _aes.decrypt(
        SecretBox(
          chunk.sublist(0, chunk.length - macLength),
          nonce: _nonce(index),
          mac: Mac(chunk.sublist(chunk.length - macLength)),
        ),
        secretKey: SecretKey(base64Decode(key)),
        aad: _aad(id, index, count),
      );
      return Uint8List.fromList(clear);
    } catch (_) {
      return null;
    }
  }

  /// The length chunk [index] must have, which a peer cannot be allowed to
  /// choose: a short final chunk is what a truncated picture looks like.
  static int chunkLength(Attachment attachment, int index) {
    final last = attachment.chunks - 1;
    if (index < last) return stride;
    return attachment.size - last * Attachment.chunkSize + macLength;
  }

  /// Decrypts a whole picture held as consecutive chunks.
  static Future<Uint8List?> decryptAll({
    required String id,
    required Attachment attachment,
    required Uint8List stored,
  }) async {
    final out = BytesBuilder(copy: false);
    var at = 0;
    for (var i = 0; i < attachment.chunks; i++) {
      final length = chunkLength(attachment, i);
      if (at + length > stored.length) return null;
      final clear = await decryptChunk(
        id: id,
        key: attachment.key,
        index: i,
        count: attachment.chunks,
        chunk: stored.sublist(at, at + length),
      );
      if (clear == null) return null;
      out.add(clear);
      at += length;
    }
    return out.takeBytes();
  }
}
