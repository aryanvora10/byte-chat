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

import 'package:bytechat/utils/connect_link.dart';
import 'package:bytechat/utils/theme.dart';
import 'package:bytechat/widgets/pixel/pixel_qr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final alice = base64Encode(List.filled(32, 1));
  final mallory = base64Encode(List.filled(32, 2));
  final aliceNew = base64Encode(List.filled(32, 3));

  group('the code in the QR', () {
    test('survives the round trip', () {
      final link = ConnectLink(
        username: 'alice_01',
        pin: '048213',
        publicKey: alice,
      );
      final back = ConnectLink.parse(link.encode())!;
      expect(back.username, 'alice_01');
      expect(back.pin, '048213');
      expect(back.publicKey, alice);
    });

    test('is short enough to scan easily', () {
      final link = ConnectLink(
        username: 'a' * 20,
        pin: '000000',
        publicKey: alice,
      );
      // Longest possible handle: still a small, low-density code.
      expect(link.encode().length, lessThan(120));
    });

    test('anything else is not taken for one', () {
      for (final raw in [
        null,
        '',
        'https://example.com/?u=alice&p=123456',
        'WIFI:S:home;T:WPA;P:secret;;',
        'bytechat:connect?v=2&u=alice&p=123456&k=AA',
        'bytechat:other?v=1&u=alice&p=123456',
      ]) {
        expect(ConnectLink.parse(raw), isNull, reason: raw);
      }
    });

    test('a malformed handle, PIN or key is refused', () {
      String with_({String u = 'alice', String p = '123456', String? k}) =>
          'bytechat:connect?v=1&u=$u&p=$p&k=${k ?? base64Url.encode(List.filled(32, 1)).replaceAll('=', '')}';
      expect(ConnectLink.parse(with_()), isNotNull);
      expect(ConnectLink.parse(with_(u: 'no')), isNull);
      expect(ConnectLink.parse(with_(u: 'Bad Name!')), isNull);
      expect(ConnectLink.parse(with_(p: '12345')), isNull);
      expect(ConnectLink.parse(with_(p: '12345a')), isNull);
      expect(ConnectLink.parse(with_(k: 'AAAA')), isNull);
      expect(ConnectLink.parse(with_(k: '!!notbase64!!')), isNull);
    });
  });

  group('what a scanned key may do', () {
    QrTrust decide({String? pinned, String? conflicting, String? published}) =>
        QrTrustRule.decide(
          scanned: alice,
          pinned: pinned,
          conflicting: conflicting,
          published: published,
        );

    test('a new contact whose account publishes the same key: verified', () {
      expect(decide(published: alice), QrTrust.verify);
    });

    test('a new contact whose account publishes a different key: refused', () {
      // The attack this exists for: the server, or someone who has taken
      // over the account, hands out a key of their own.
      expect(decide(published: mallory), QrTrust.mismatch);
    });

    test(
      'a known contact is checked against the key we hold, not the server',
      () {
        expect(decide(pinned: alice, published: mallory), QrTrust.verify);
        expect(decide(pinned: mallory, published: alice), QrTrust.mismatch);
      },
    );

    test(
      'a contact mid key change: their new key, seen in person, settles it',
      () {
        expect(
          QrTrustRule.decide(
            scanned: aliceNew,
            pinned: alice,
            conflicting: aliceNew,
            published: aliceNew,
          ),
          QrTrust.acceptChange,
        );
      },
    );

    test('a key change to something else is not accepted by scanning', () {
      expect(
        QrTrustRule.decide(
          scanned: mallory,
          pinned: alice,
          conflicting: aliceNew,
          published: mallory,
        ),
        QrTrust.mismatch,
      );
    });

    test('an account with no published key yet takes the scanned one', () {
      expect(decide(), QrTrust.verify);
    });

    test('keys are compared as bytes, not as text', () {
      // The same key with and without padding is the same key.
      final unpadded = alice.replaceAll('=', '');
      expect(
        QrTrustRule.decide(
          scanned: alice,
          pinned: null,
          conflicting: null,
          published: base64.normalize(unpadded),
        ),
        QrTrust.verify,
      );
    });
  });

  group('every skin draws a code a camera can read', () {
    double luminance(Color c) => c.computeLuminance();
    double contrast(Color a, Color b) {
      final hi = luminance(a) > luminance(b) ? a : b;
      final lo = identical(hi, a) ? b : a;
      return (luminance(hi) + 0.05) / (luminance(lo) + 0.05);
    }

    for (final skin in UiStyles.all) {
      test(skin.id.name, () {
        final p = skin.palette;
        // Scanners want strong contrast; 7:1 is the bar for small text and
        // a fair one for a phone camera in a dim room.
        expect(contrast(p.ink, p.background), greaterThan(7));
      });

      testWidgets('${skin.id.name} renders', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Look(style: skin)),
            home: Center(
              child: PixelQr(
                data: ConnectLink(
                  username: 'alice',
                  pin: '123456',
                  publicKey: alice,
                ).encode(),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
