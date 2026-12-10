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

import 'package:bytechat/services/radio/radio_crypto.dart';
import 'package:bytechat/services/radio/radio_transport.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

/// Frame sizes, measured from real encryption rather than estimated.
///
/// Every character is airtime, and airtime is the chance of colliding with
/// something. More importantly, a frame over one chunk must arrive in pieces
/// on a half-duplex link, and the pieces are far less likely to all arrive.
void main() {
  late RadioCrypto crypto;
  late String recipientKey;
  final aad = utf8.encode('B3|00000000|H|0000|1');

  setUpAll(() async {
    final pair = await X25519().newKeyPair();
    crypto = RadioCrypto(() async => pair);
    recipientKey = base64Encode((await pair.extractPublicKey()).bytes);
  });

  const wire = RadioTransport.headerLength + RadioTransport.chunkSize;

  Future<int> sealedFrame(int clearBytes) async {
    final blob = await crypto.seal(
      clear: List.filled(clearBytes, 7),
      recipientPublicKey: recipientKey,
      aad: aad,
    );
    return RadioTransport.frameLengthFor(blob.length);
  }

  Future<int> sessionFrame(List<int> clear) async {
    final blob = await RadioCrypto.encrypt(
      key: SecretKey(List.filled(32, 1)),
      counter: 1,
      clear: clear,
      aad: aad,
    );
    return RadioTransport.frameLengthFor(blob.length);
  }

  test('a hello fits in one frame', () async {
    // A challenge and a one-off public key.
    expect(await sealedFrame(12 + 32), lessThanOrEqualTo(wire));
  });

  test('an answer fits in one frame', () async {
    // Both challenges and the responder's one-off public key.
    expect(await sealedFrame(24 + 32), lessThanOrEqualTo(wire));
  });

  test('a ping is tiny', () async {
    expect(await sessionFrame(const []), lessThan(70));
  });

  test('a short chat message now fits in one frame', () async {
    // Sealing every message to an identity key, as the first version did,
    // carried a 32-byte key in each one and needed two frames. Under the
    // session key it does not.
    final length = await sessionFrame(
      utf8.encode(
        jsonEncode({
          't': 'msg',
          'id': '2f6c1a94-7b3d-4c8e-9a10-5d2e8f4b6c31',
          'body': 'see you at eight',
          'sentAt': 1786728294201,
        }),
      ),
    );
    expect(length, lessThanOrEqualTo(wire), reason: 'measured $length');
  });

  test('no line written to the board can be cut short', () {
    // The firmware reads a serial line into 250 characters and drops the
    // rest, which leaves the JSON unparseable and the frame lost.
    expect(wire + RadioTransport.wrapperLength, lessThan(250));
  });

  test('no packet exceeds what LoRa can carry', () {
    // The board prefixes its own name, NODE-xxx| — nine bytes.
    expect(wire + 9, lessThanOrEqualTo(255));
  });

  test('airtime grows with spreading factor', () {
    final at7 = RadioTransport.airtimeMs(wire, 7);
    expect(at7, greaterThan(250));
    expect(RadioTransport.airtimeMs(wire, 9), greaterThan(at7 * 3));
  });
}
